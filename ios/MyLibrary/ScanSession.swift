import Foundation
import SwiftUI

enum BookLookupState: Equatable {
    case idle, queued, loading, found, notFound, manual
    case failed(String)

    var isLoading: Bool { self == .loading || self == .queued }
}

@MainActor
final class DraftLookup: ObservableObject {
    @Published private(set) var state: BookLookupState
    @Published private(set) var isSlow = false
    private var generation = UUID()

    init(state: BookLookupState = .idle) { self.state = state }

    func prepare() { state = .loading; isSlow = false }

    func stop() {
        generation = UUID()
        state = .manual
        isSlow = false
    }

    func load(_ isbn: String, slowDelay: Duration = .seconds(5),
              using lookup: (String) async throws -> LookupResponse) async -> LookupResponse? {
        let current = UUID()
        generation = current
        prepare()
        let slow = Task { @MainActor in
            try? await Task.sleep(for: slowDelay)
            guard !Task.isCancelled, current == generation, state.isLoading else { return }
            isSlow = true
        }
        defer { slow.cancel() }
        do {
            let result = try await lookup(isbn)
            try Task.checkCancellation()
            guard generation == current else { return nil }
            state = result.resolvedMetadata?.title?.isEmpty == false ? .found : .notFound
            return result
        } catch {
            guard !Task.isCancelled, current == generation else { return nil }
            state = .failed(ScanSession.lookupError(error))
            return nil
        }
    }
}

extension LookupResponse {
    var resolvedMetadata: BookMetadata? {
        if let book {
            return BookMetadata(title: book.title, author: book.author, publisher: book.publisher,
                publishedYear: book.publishedYear, coverUrl: book.coverUrl)
        }
        return metadata
    }
}

struct ScanRecord: Identifiable {
    enum SaveState: Equatable { case saving, saved, failed(String), undone }
    var draft: BookDraft
    var saveState: SaveState = .saving
    var lookupState: BookLookupState = .idle
    var copyCount = 1
    var id: String { draft.requestId }
    var isSaved: Bool { saveState == .saved }
    var title: String { draft.title.isEmpty ? "ISBN \(draft.isbn)" : draft.title }

    mutating func refresh(from book: BookInfo) {
        draft.title = book.title
        draft.author = book.author
        draft.publisher = book.publisher
        draft.publishedYear = book.publishedYear
        draft.coverUrl = book.coverUrl
    }

    var status: String {
        switch saveState {
        case .saving: return "正在保存到本机…"
        case .failed: return "未保存"
        case .undone: return "已撤销"
        case .saved: return "已保存到本机"
        }
    }

    var detail: String {
        switch saveState {
        case .failed(let message): return message
        case .undone: return "这册书已从本次录入中移除"
        case .saving: return "识别成功，正在写入书库"
        case .saved:
            switch lookupState {
            case .queued: return "等待查询图书资料，可继续扫描"
            case .loading: return "正在查找图书资料，可继续扫描"
            case .failed(let message): return "资料未补全：\(message)"
            case .notFound: return "暂未找到书目，待补充书名"
            default: return copyCount > 1 ? "本次新增第 \(copyCount) 册" : "可继续扫描下一本"
            }
        }
    }
}

/// The session keeps individual results stable while up to two metadata requests run.
/// Lookup tasks retain the session until completion, so closing the scanner doesn't lose a saved book's lookup.
@MainActor
final class ScanSession: ObservableObject {
    @Published private(set) var records: [ScanRecord] = []
    @Published var errorMessage: String?
    private let store: LibraryStore
    private let lookup: (String) async throws -> LookupResponse
    private var lookupTasks: [String: Task<Void, Never>] = [:]
    private var waiting: [String] = []

    init(store: LibraryStore, lookup: ((String) async throws -> LookupResponse)? = nil) {
        self.store = store
        self.lookup = lookup ?? { try await store.lookup($0) }
    }

    var savedCount: Int { records.filter(\.isSaved).count }
    var queryingCount: Int { records.filter { $0.isSaved && $0.lookupState.isLoading }.count }
    var incompleteCount: Int { records.filter { $0.isSaved && !$0.lookupState.isLoading && $0.draft.title.isEmpty }.count }
    var failedCount: Int { records.filter { if case .failed = $0.saveState { return true }; return false }.count }
    var isSaving: Bool { records.contains { $0.saveState == .saving } }
    var latest: ScanRecord? { records.first }

    func save(_ draft: BookDraft) async {
        guard !records.contains(where: { $0.id == draft.requestId }) else { return }
        records.insert(ScanRecord(draft: draft), at: 0)
        await persist(draft.requestId)
    }

    func recordConfirmed(_ draft: BookDraft) {
        guard !records.contains(where: { $0.id == draft.requestId }) else { return }
        var record = ScanRecord(draft: draft, saveState: .saved,
            lookupState: draft.title.isEmpty ? .notFound : .found)
        if let book = store.createdBook(draft.requestId) {
            record.copyCount = book.copyCount ?? 1
        }
        records.insert(record, at: 0)
    }

    func retrySave(_ id: String) async {
        guard let index = index(id), case .failed = records[index].saveState else { return }
        records[index].saveState = .saving
        await persist(id)
    }

    private func persist(_ id: String) async {
        // Give the recognition feedback an opportunity to render before the local disk write.
        await Task.yield()
        guard let index = index(id), records[index].saveState == .saving else { return }
        do {
            let draft = records[index].draft
            _ = try store.create(draft)
            guard let book = store.createdBook(id) else { throw LocalLibraryError.missing }
            records[index].saveState = .saved
            records[index].copyCount = book.copyCount ?? 1
            records[index].refresh(from: book)
            if records[index].draft.title.isEmpty { enqueueLookup(id) }
            else { records[index].lookupState = .found }
        } catch { records[index].saveState = .failed(error.localizedDescription) }
    }

    func retryLookup(_ id: String) {
        guard let index = index(id), records[index].isSaved, !records[index].lookupState.isLoading else { return }
        enqueueLookup(id)
    }

    func retryIncompleteLookups() {
        let ids = records.filter { $0.isSaved && !$0.lookupState.isLoading && $0.draft.title.isEmpty }.map(\.id)
        for id in ids { enqueueLookup(id) }
    }

    private func enqueueLookup(_ id: String) {
        guard let index = index(id), lookupTasks[id] == nil, !waiting.contains(id) else { return }
        records[index].lookupState = .queued
        waiting.append(id)
        startLookups()
    }

    private func startLookups() {
        while lookupTasks.count < 2, !waiting.isEmpty {
            let id = waiting.removeFirst()
            guard let index = index(id), records[index].isSaved else { continue }
            let isbn = records[index].draft.isbn
            records[index].lookupState = .loading
            lookupTasks[id] = Task {
                defer { lookupTasks[id] = nil; startLookups() }
                do {
                    let result = try await lookup(isbn)
                    try Task.checkCancellation()
                    guard let metadata = result.resolvedMetadata,
                          let book = try store.enrichCreatedCopy(id, isbn: isbn, metadata: metadata) else {
                        setLookup(id, to: .notFound)
                        return
                    }
                    guard let index = self.index(id), records[index].isSaved else { return }
                    records[index].refresh(from: book)
                    records[index].lookupState = book.title.isEmpty ? .notFound : .found
                } catch is CancellationError { }
                catch { setLookup(id, to: .failed(Self.lookupError(error))) }
            }
        }
    }

    private func setLookup(_ id: String, to state: BookLookupState) {
        guard let index = index(id), records[index].isSaved else { return }
        records[index].lookupState = state
    }

    func undo(_ id: String) {
        guard let index = index(id), records[index].isSaved else { return }
        do {
            try store.undoCreate(id)
            lookupTasks[id]?.cancel()
            waiting.removeAll { $0 == id }
            records[index].saveState = .undone
        } catch { errorMessage = error.localizedDescription }
    }

    func refreshRecord(_ id: String) {
        guard let index = index(id), records[index].isSaved else { return }
        guard let book = store.createdBook(id) else {
            lookupTasks[id]?.cancel()
            records[index].saveState = .undone
            return
        }
        records[index].refresh(from: book)
        if !book.title.isEmpty { records[index].lookupState = .found }
        else if !records[index].lookupState.isLoading { records[index].lookupState = .notFound }
    }

    private func index(_ id: String) -> Int? { records.firstIndex { $0.id == id } }

    static func lookupError(_ error: Error) -> String {
        if case APIError.notFound = error { return "书目查询服务暂不可用，可稍后重试" }
        if let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost: return "网络不可用，联网后可重试"
            case .timedOut: return "查询超时，请重试"
            default: break
            }
        }
        return error.localizedDescription
    }
}
