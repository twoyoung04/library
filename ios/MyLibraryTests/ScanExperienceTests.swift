import XCTest
@testable import MyLibrary

final class AccountEndpointTests: XCTestCase {
    func testAccountURLsHaveExactlyOneTrailingSlash() throws {
        for base in ["https://wuminglib.site", "https://wuminglib.site/"] {
            let client = APIClient(server: base)
            for path in ["api/mobile/account/capabilities/", "api/mobile/account/email/login/", "api/mobile/account/apple/unbind/"] {
                XCTAssertEqual(try client.endpointURL(path).absoluteString, "https://wuminglib.site/" + path)
            }
        }
        let client = APIClient(server: "https://example.org/library/")
        let url = try client.endpointURL("api/mobile/books/", query: [URLQueryItem(name: "q", value: "书 & shelf")])
        XCTAssertTrue(url.absoluteString.hasPrefix("https://example.org/library/api/mobile/books/?"))
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, "书 & shelf")
    }
}

private final class LoginURLProtocol: URLProtocol {
    static var handler: ((LoginURLProtocol) -> Void)?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.handler?(self) }
    override func stopLoading() {}

    func respond(_ json: String) {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
private final class LoginTransport {
    private(set) var paths: [String] = []
    private(set) var snapshot: LoginURLProtocol?
    var onSnapshot: (() -> Void)?
    let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LoginURLProtocol.self]
        session = URLSession(configuration: config)
        LoginURLProtocol.handler = { [weak self] request in
            Task { @MainActor in self?.handle(request) }
        }
    }

    private func handle(_ request: LoginURLProtocol) {
        let path = URLComponents(url: request.request.url!, resolvingAgainstBaseURL: false)!.path
        paths.append(path)
        if path.hasSuffix("/login/") {
            request.respond(#"{"token":"test-session","expires_at":"2027-01-01T00:00:00Z","username":"login-test"}"#)
        } else if path.hasSuffix("/snapshot/") {
            snapshot = request
            onSnapshot?()
        } else {
            request.respond(#"{"ok":true}"#)
        }
    }
}

@MainActor
final class LoginActivationTests: XCTestCase {
    private func makeStore() throws -> (LibraryStore, LoginTransport, URL, UserDefaults) {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = "LoginTests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let transport = LoginTransport()
        let previousToken = TokenStore.read()
        addTeardownBlock {
            transport.session.invalidateAndCancel()
            LoginURLProtocol.handler = nil
            TokenStore.save(previousToken)
            try? FileManager.default.removeItem(at: directory)
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        return (LibraryStore(storageDirectory: directory, defaults: defaults, session: transport.session),
                transport, directory, defaults)
    }

    private func authenticate(_ store: LibraryStore, reauthenticate: Bool = false) async throws -> LibraryStore.PendingLogin {
        try await store.authenticate(path: "account/apple/login/", credentials: ["proof": "test"],
                                     reauthenticate: reauthenticate)
    }

    func testLoginCompletesBeforeCloudSyncAndStaysSignedInWhenSyncFails() async throws {
        let (store, transport, _, _) = try makeStore()
        let pending = try await authenticate(store)
        try await store.activateLogin(pending, importLocal: false, synchronize: false)
        XCTAssertTrue(store.signedIn)
        XCTAssertFalse(store.isLoading)
        XCTAssertFalse(transport.paths.contains("/api/mobile/snapshot/"))

        let requested = expectation(description: "Sync starts after login completion")
        transport.onSnapshot = { requested.fulfill() }
        let refresh = Task { await store.refresh() }
        await fulfillment(of: [requested], timeout: 2)
        XCTAssertTrue(store.signedIn)
        XCTAssertTrue(store.isLoading)
        transport.snapshot?.client?.urlProtocol(transport.snapshot!, didFailWithError: URLError(.timedOut))
        await refresh.value
        XCTAssertTrue(store.signedIn)
        XCTAssertFalse(store.needsLogin)
        XCTAssertNotNil(store.errorMessage)
    }

    func testImportedLocalBooksAreDurableBeforeLoginCompletes() async throws {
        let (store, transport, directory, defaults) = try makeStore()
        var draft = BookDraft()
        draft.title = "登录时导入的藏书"
        draft.location = "书房"
        try store.create(draft)
        let pending = try await authenticate(store)
        try await store.activateLogin(pending, importLocal: true, synchronize: false)
        XCTAssertEqual(store.total, 1)
        XCTAssertEqual(store.pendingCount, 1)
        XCTAssertEqual(store.items.first?.copy.location, "书房")
        let restored = LibraryStore(storageDirectory: directory, defaults: defaults, session: transport.session)
        XCTAssertEqual(restored.username, "login-test")
        XCTAssertEqual(restored.items.first?.edition.title, draft.title)
        XCTAssertEqual(restored.pendingCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appending(path: "local.json").path))
        XCTAssertFalse(transport.paths.contains("/api/mobile/copies/"))
    }

    func testReauthenticationKeepsPendingEditsAndCurrentFilters() async throws {
        let (store, transport, _, _) = try makeStore()
        let initial = try await authenticate(store)
        try await store.activateLogin(initial, importLocal: false, synchronize: false)
        store.setSyncPaused(true)
        var draft = BookDraft()
        draft.title = "保留待同步修改"
        try store.create(draft)
        store.search = "保留"
        store.sort = "title_asc"
        let pending = try await authenticate(store, reauthenticate: true)
        try await store.activateLogin(pending, importLocal: false, synchronize: false)
        XCTAssertEqual(store.search, "保留")
        XCTAssertEqual(store.sort, "title_asc")
        XCTAssertEqual(store.items.first?.edition.title, draft.title)
        XCTAssertEqual(store.pendingCount, 1)
        XCTAssertTrue(store.syncPaused)
        XCTAssertFalse(transport.paths.contains("/api/mobile/snapshot/"))
    }
}

@MainActor
private final class DeferredLookups {
    private var pending: [String: [CheckedContinuation<LookupResponse, Error>]] = [:]
    private(set) var requests: [String] = []
    private(set) var active = 0
    private(set) var maximumActive = 0

    func lookup(_ isbn: String) async throws -> LookupResponse {
        requests.append(isbn)
        active += 1
        maximumActive = max(maximumActive, active)
        defer { active -= 1 }
        return try await withCheckedThrowingContinuation { continuation in
            pending[isbn, default: []].append(continuation)
        }
    }

    func complete(_ isbn: String, title: String? = nil, author: String? = nil) {
        let continuation = pending[isbn]!.removeFirst()
        continuation.resume(returning: LookupResponse(existing: false, isbn: isbn, book: nil,
            metadata: BookMetadata(title: title, author: author, publisher: "测试出版社", publishedYear: 2024, coverUrl: nil)))
    }

    func fail(_ isbn: String, error: Error = URLError(.notConnectedToInternet)) {
        pending[isbn]!.removeFirst().resume(throwing: error)
    }
}

@MainActor
final class ScanExperienceTests: XCTestCase {
    private let first = "9787544258975"
    private let second = "9787506365437"
    private let third = "9787020002207"

    private func makeStore() throws -> (LibraryStore, URL, UserDefaults) {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = "ScanTests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        return (LibraryStore(storageDirectory: directory, defaults: defaults), directory, defaults)
    }

    private func eventually(_ predicate: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<200 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("异步状态未在预期时间内完成", file: file, line: line)
        throw URLError(.timedOut)
    }

    func testContinuousSaveIsDurableBeforeMetadataReturns() async throws {
        let (store, directory, defaults) = try makeStore()
        let lookups = DeferredLookups()
        let session = ScanSession(store: store, lookup: lookups.lookup)
        let draft = BookDraft(isbn: first)
        await session.save(draft)
        try await eventually { lookups.requests.count == 1 }
        XCTAssertEqual(session.savedCount, 1)
        XCTAssertEqual(session.queryingCount, 1)
        XCTAssertEqual(store.localCount, 1)
        XCTAssertEqual(LibraryStore(storageDirectory: directory, defaults: defaults).localCount, 1)
        lookups.complete(first, title: "异步补全的书名")
        try await eventually { session.queryingCount == 0 }
        XCTAssertEqual(store.createdBook(draft.requestId)?.title, "异步补全的书名")
        XCTAssertEqual(LibraryStore(storageDirectory: directory, defaults: defaults).items.first?.edition.title, "异步补全的书名")
    }

    func testOutOfOrderLookupsUpdateOnlyTheirOwnRowsAndLimitConcurrency() async throws {
        let (store, _, _) = try makeStore()
        let lookups = DeferredLookups()
        let session = ScanSession(store: store, lookup: lookups.lookup)
        let drafts = [first, second, third].map(BookDraft.init(isbn:))
        for draft in drafts { await session.save(draft) }
        try await eventually { lookups.requests.count == 2 }
        XCTAssertEqual(session.queryingCount, 3)
        XCTAssertEqual(session.latest?.id, drafts[2].requestId)
        lookups.complete(second, title: "第二本")
        try await eventually { lookups.requests.count == 3 }
        XCTAssertEqual(session.latest?.id, drafts[2].requestId)
        XCTAssertTrue(session.latest!.draft.title.isEmpty)
        lookups.complete(third, title: "第三本")
        lookups.complete(first, title: "第一本")
        try await eventually { session.queryingCount == 0 }
        XCTAssertEqual(lookups.maximumActive, 2)
        XCTAssertEqual(session.latest?.draft.title, "第三本")
        XCTAssertEqual(session.records.first { $0.id == drafts[0].requestId }?.draft.title, "第一本")
    }

    func testOfflineLookupKeepsSavedStatusAndRetryDoesNotAddAnotherCopy() async throws {
        let (store, _, _) = try makeStore()
        let lookups = DeferredLookups()
        let session = ScanSession(store: store, lookup: lookups.lookup)
        let draft = BookDraft(isbn: first)
        await session.save(draft)
        try await eventually { lookups.requests.count == 1 }
        lookups.fail(first)
        try await eventually { session.queryingCount == 0 }
        XCTAssertEqual(session.latest?.saveState, .saved)
        XCTAssertEqual(session.incompleteCount, 1)
        XCTAssertEqual(session.latest?.lookupState, .failed("网络不可用，联网后可重试"))
        session.retryLookup(draft.requestId)
        session.retryLookup(draft.requestId)
        try await eventually { lookups.requests.count == 2 }
        lookups.complete(first, title: "重试成功")
        try await eventually { session.queryingCount == 0 }
        XCTAssertEqual(store.localCount, 1)
        XCTAssertEqual(session.savedCount, 1)
        XCTAssertEqual(session.incompleteCount, 0)
    }

    func testUndoDuringLookupCannotResurrectCopy() async throws {
        let (store, _, _) = try makeStore()
        let lookups = DeferredLookups()
        let session = ScanSession(store: store, lookup: lookups.lookup)
        let draft = BookDraft(isbn: first)
        await session.save(draft)
        try await eventually { lookups.requests.count == 1 }
        session.undo(draft.requestId)
        lookups.complete(first, title: "迟到的资料")
        try await eventually { lookups.active == 0 }
        XCTAssertEqual(store.localCount, 0)
        XCTAssertNil(store.createdBook(draft.requestId))
        XCTAssertEqual(session.savedCount, 0)
        XCTAssertEqual(session.latest?.saveState, .undone)
    }

    func testLookupFillsMissingFieldsWithoutOverwritingManualEdits() async throws {
        let (store, _, _) = try makeStore()
        let lookups = DeferredLookups()
        let session = ScanSession(store: store, lookup: lookups.lookup)
        var draft = BookDraft(isbn: first)
        draft.location = "书房"
        await session.save(draft)
        try await eventually { lookups.requests.count == 1 }
        let book = try XCTUnwrap(store.createdBook(draft.requestId))
        var edit = BookDraft(book: book)
        edit.title = "我核对过的书名"
        try store.updateBook(book.id, draft: edit)
        lookups.complete(first, title: "外部来源的书名", author: "补全作者")
        try await eventually { session.queryingCount == 0 }
        XCTAssertEqual(store.createdBook(draft.requestId)?.title, "我核对过的书名")
        XCTAssertEqual(store.createdBook(draft.requestId)?.author, "补全作者")
        XCTAssertEqual(session.latest?.draft.title, "我核对过的书名")
        XCTAssertEqual(session.latest?.draft.location, "书房")
    }

    func testMissingMetadataIsPendingDetailsRatherThanSaveFailure() async throws {
        let (store, _, _) = try makeStore()
        let lookups = DeferredLookups()
        let session = ScanSession(store: store, lookup: lookups.lookup)
        await session.save(BookDraft(isbn: first))
        try await eventually { lookups.requests.count == 1 }
        lookups.complete(first)
        try await eventually { session.queryingCount == 0 }
        XCTAssertEqual(session.latest?.lookupState, .notFound)
        XCTAssertEqual(session.latest?.saveState, .saved)
        XCTAssertEqual(session.incompleteCount, 1)
    }

    func testCreateAndSessionAreIdempotentForTheSameRequest() async throws {
        let (store, _, _) = try makeStore()
        var draft = BookDraft(isbn: first)
        draft.title = "已有资料"
        XCTAssertTrue(try store.create(draft))
        XCTAssertFalse(try store.create(draft))
        let session = ScanSession(store: store, lookup: { _ in
            XCTFail("本机已有完整书目时不应查询网络")
            throw URLError(.badURL)
        })
        await session.save(draft)
        await session.save(draft)
        XCTAssertEqual(store.localCount, 1)
        XCTAssertEqual(session.savedCount, 1)
        XCTAssertEqual(session.records.count, 1)
        XCTAssertEqual(session.latest?.lookupState, .found)
    }

    func testSavingFailureCanRetryWithOriginalRequestAndKeepsCorrectCounts() async throws {
        let (store, directory, _) = try makeStore()
        let snapshot = directory.appending(path: "local.json")
        try FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: true)
        var draft = BookDraft(isbn: first)
        draft.title = "保存重试"
        let session = ScanSession(store: store)
        await session.save(draft)
        guard case .failed = session.latest?.saveState else { return XCTFail("应报告本机保存失败") }
        XCTAssertEqual(session.savedCount, 0)
        XCTAssertEqual(store.localCount, 0)
        try FileManager.default.removeItem(at: snapshot)
        await session.retrySave(draft.requestId)
        await session.retrySave(draft.requestId)
        XCTAssertEqual(session.latest?.id, draft.requestId)
        XCTAssertEqual(session.savedCount, 1)
        XCTAssertEqual(store.localCount, 1)
    }

    func testExistingISBNAddsOneCopyAndShowsCopyCount() async throws {
        let (store, _, _) = try makeStore()
        var firstCopy = BookDraft(isbn: first)
        firstCopy.title = "已有的书"
        try store.create(firstCopy)
        let session = ScanSession(store: store)
        await session.save(BookDraft(isbn: first))
        XCTAssertEqual(store.localCount, 2)
        XCTAssertEqual(session.latest?.copyCount, 2)
        XCTAssertEqual(session.latest?.draft.title, "已有的书")
        XCTAssertEqual(session.queryingCount, 0)
    }

    func testManualEntryStopsLateLookupAndSlowHint() async throws {
        let lookup = DraftLookup(state: .loading)
        let responses = DeferredLookups()
        let task = Task { await lookup.load(first, slowDelay: .milliseconds(10), using: responses.lookup) }
        try await eventually { lookup.isSlow }
        lookup.stop()
        responses.complete(first, title: "不应覆盖手动输入")
        let result = await task.value
        XCTAssertNil(result)
        XCTAssertEqual(lookup.state, .manual)
        XCTAssertFalse(lookup.isSlow)
    }

    func testDismissalCancelsDraftLookupResult() async throws {
        let lookup = DraftLookup()
        let responses = DeferredLookups()
        let task = Task { await lookup.load(first, using: responses.lookup) }
        try await eventually { responses.requests.count == 1 }
        task.cancel()
        responses.complete(first, title: "已关闭弹窗的资料")
        let result = await task.value
        XCTAssertNil(result)
    }

    func testNewLookupIgnoresOlderRequestThatFinishesLater() async throws {
        let lookup = DraftLookup()
        let responses = DeferredLookups()
        let old = Task { await lookup.load(first, using: responses.lookup) }
        try await eventually { responses.requests.count == 1 }
        let current = Task { await lookup.load(second, using: responses.lookup) }
        try await eventually { responses.requests.count == 2 }
        responses.complete(second, title: "当前的书")
        let currentResult = await current.value
        XCTAssertEqual(currentResult?.isbn, second)
        responses.fail(first)
        let oldResult = await old.value
        XCTAssertNil(oldResult)
        XCTAssertEqual(lookup.state, .found)
    }

    func testDraftLookupDistinguishesNotFoundFromTimeoutAndRecoversOnRetry() async throws {
        let lookup = DraftLookup()
        let responses = DeferredLookups()
        let empty = Task { await lookup.load(first, using: responses.lookup) }
        try await eventually { responses.requests.count == 1 }
        responses.complete(first)
        _ = await empty.value
        XCTAssertEqual(lookup.state, .notFound)
        let timedOut = Task { await lookup.load(first, using: responses.lookup) }
        try await eventually { responses.requests.count == 2 }
        responses.fail(first, error: URLError(.timedOut))
        _ = await timedOut.value
        XCTAssertEqual(lookup.state, .failed("查询超时，请重试"))
        let retry = Task { await lookup.load(first, using: responses.lookup) }
        try await eventually { responses.requests.count == 3 }
        responses.complete(first, title: "查询成功")
        _ = await retry.value
        XCTAssertEqual(lookup.state, .found)
    }

    func testLateMetadataKeepsEachCopyOrdinalAtTheTimeItWasSaved() async throws {
        let (store, _, _) = try makeStore()
        let lookups = DeferredLookups()
        let session = ScanSession(store: store, lookup: lookups.lookup)
        let firstCopy = BookDraft(isbn: first)
        let secondCopy = BookDraft(isbn: first)
        await session.save(firstCopy)
        await session.save(secondCopy)
        try await eventually { lookups.requests.count == 2 }
        lookups.complete(first, title: "同一本书")
        lookups.complete(first, title: "同一本书")
        try await eventually { session.queryingCount == 0 }
        XCTAssertEqual(session.records.first { $0.id == firstCopy.requestId }?.copyCount, 1)
        XCTAssertEqual(session.records.first { $0.id == secondCopy.requestId }?.copyCount, 2)
        XCTAssertEqual(store.localCount, 2)
    }

    func testBatchRetrySkipsUndoneCopiesAndAvoidsDuplicateRequests() async throws {
        let (store, _, _) = try makeStore()
        let lookups = DeferredLookups()
        let session = ScanSession(store: store, lookup: lookups.lookup)
        let one = BookDraft(isbn: first)
        let two = BookDraft(isbn: second)
        await session.save(one)
        await session.save(two)
        try await eventually { lookups.requests.count == 2 }
        lookups.fail(first)
        lookups.fail(second)
        try await eventually { session.queryingCount == 0 }
        session.undo(two.requestId)
        session.retryIncompleteLookups()
        session.retryIncompleteLookups()
        try await eventually { lookups.requests.count == 3 }
        XCTAssertEqual(lookups.requests.last, first)
        lookups.complete(first, title: "批量重试补全")
        try await eventually { session.queryingCount == 0 }
        XCTAssertEqual(session.incompleteCount, 0)
        XCTAssertEqual(store.localCount, 1)
        XCTAssertEqual(session.savedCount, 1)
    }
}

@MainActor
final class ShelfSearchHistoryTests: XCTestCase {
    func testRecentSearchesPersistDeduplicateLimitAndStayInTheirLibrary() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = "ShelfSearchTests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let store = LibraryStore(storageDirectory: directory, defaults: defaults)
        store.search = "  \n"
        store.rememberSearch()
        XCTAssertTrue(store.recentSearches.isEmpty)
        for index in 0..<12 {
            store.search = "Book \(index)"
            store.rememberSearch()
        }
        store.search = "  book 11  "
        store.rememberSearch()
        XCTAssertEqual(store.recentSearches.count, 10)
        XCTAssertEqual(store.recentSearches.first, "book 11")
        XCTAssertFalse(store.recentSearches.contains("Book 11"))
        let reopened = LibraryStore(storageDirectory: directory, defaults: defaults)
        XCTAssertEqual(reopened.recentSearches, store.recentSearches)
        defaults.set("separate-search-account", forKey: "librarySyncAccount")
        let account = LibraryStore(storageDirectory: directory, defaults: defaults)
        XCTAssertTrue(account.recentSearches.isEmpty)
        account.search = "Account only"
        account.rememberSearch()
        XCTAssertFalse(store.recentSearches.contains("Account only"))
        store.clearRecentSearches()
        XCTAssertTrue(reopened.recentSearches.isEmpty)
        XCTAssertEqual(account.recentSearches, ["Account only"])
    }
}

@MainActor
final class DeviceLayoutTests: XCTestCase {
    func testTransientZeroSizeDoesNotProduceInvalidFrames() {
        for size in [CGSize.zero, CGSize(width: 320, height: 0)] {
            let layout = ScannerLayout(size: size)
            XCTAssertEqual(layout.camera, .zero)
            XCTAssertEqual(layout.controls, .zero)
        }
        let layout = ScannerLayout(size: CGSize(width: 950, height: 670),
                                   divisions: [CGRect(x: 460, y: -50, width: 30, height: 770)])
        XCTAssertTrue(CGRect(x: 0, y: 0, width: 950, height: 670).contains(layout.camera))
        XCTAssertTrue(CGRect(x: 0, y: 0, width: 950, height: 670).contains(layout.controls))
    }

    func testScannerFitsNarrowWideAndShortWindows() {
        for size in [CGSize(width: 320, height: 480), CGSize(width: 466, height: 678),
                     CGSize(width: 951, height: 669), CGSize(width: 1194, height: 834),
                     CGSize(width: 540, height: 260)] {
            let layout = ScannerLayout(size: size)
            let bounds = CGRect(origin: .zero, size: size)
            XCTAssertTrue(bounds.contains(layout.camera))
            XCTAssertTrue(bounds.contains(layout.controls))
            XCTAssertFalse(layout.camera.intersects(layout.controls))
            XCTAssertGreaterThan(layout.controls.height, 100)
            let target = ScannerCamera.targetRect(in: CGRect(origin: .zero, size: layout.camera.size))
            XCTAssertTrue(CGRect(origin: .zero, size: layout.camera.size).contains(target))
            XCTAssertGreaterThan(target.width, 100)
            XCTAssertGreaterThan(target.height, 30)
        }
    }

    func testScannerKeepsBothPanesClearOfVerticalAndHorizontalFolds() {
        let size = CGSize(width: 950, height: 670)
        for fold in [CGRect(x: 460, y: 0, width: 30, height: 670),
                     CGRect(x: 0, y: 320, width: 950, height: 30)] {
            let layout = ScannerLayout(size: size, divisions: [fold])
            XCTAssertFalse(layout.camera.intersects(fold))
            XCTAssertFalse(layout.controls.intersects(fold))
            XCTAssertFalse(layout.camera.intersects(layout.controls))
            XCTAssertGreaterThan(layout.camera.width, 100)
            XCTAssertGreaterThan(layout.controls.height, 100)
        }
    }

    func testCameraOcclusionDoesNotCoverGuideOrControls() {
        let occlusion = CGRect(x: 850, y: 0, width: 100, height: 45)
        let layout = ScannerLayout(size: CGSize(width: 950, height: 670), occlusions: [occlusion])
        XCTAssertFalse(layout.camera.intersects(occlusion))
        XCTAssertFalse(layout.controls.intersects(occlusion))
        let target = ScannerCamera.targetRect(in: CGRect(x: 10, y: 20, width: 220, height: 150))
        XCTAssertEqual(target.midX, 120)
        XCTAssertEqual(target.midY, 95)
        XCTAssertTrue(CGRect(x: 10, y: 20, width: 220, height: 150).contains(target))
    }
}
