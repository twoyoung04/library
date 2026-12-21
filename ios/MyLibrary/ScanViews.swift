import PhotosUI
import SwiftUI
import UIKit
import Vision

struct ScanView: View {
    @EnvironmentObject private var store: LibraryStore
    let onFinish: (Int) -> Void
    var body: some View { ScannerScreen(store: store, onFinish: onFinish) }
}

private struct ScannerScreen: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var session: ScanSession
    private let store: LibraryStore
    let onFinish: (Int) -> Void
    @State private var torch = false
    @State private var scanSettings = false
    @State private var draft = BookDraft()
    @State private var scanTags = ""
    @State private var scanLocation = ""
    @State private var photo: PhotosPickerItem?
    @State private var manualISBN = ""
    @State private var showManual = false
    @State private var showDraft = false
    @State private var showHistory = false
    @State private var finishing = false
    @State private var continuous = false
    @State private var recognizingPhoto = false
    @State private var scanPaused = false
    @State private var feedback = "将书背条码放入取景框"
    @State private var recentCode = ""
    @State private var cameraError: String?
    @State private var lookupISBN: String?
    @State private var highlighted = false
    @State private var photoTask: Task<Void, Never>?

    init(store: LibraryStore, onFinish: @escaping (Int) -> Void) {
        self.store = store
        self.onFinish = onFinish
        _session = StateObject(wrappedValue: ScanSession(store: store))
    }

    private var cameraActive: Bool {
        scenePhase == .active && !showDraft && !showManual && !scanSettings && !showHistory && !recognizingPhoto
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let layout = scannerLayout(in: geometry)
                ZStack(alignment: .topLeading) {
                    cameraPane
                        .frame(width: layout.camera.width, height: layout.camera.height)
                        .clipped()
                        .position(x: layout.camera.midX, y: layout.camera.midY)
                    ScrollView {
                        scannerFooter.padding(12).frame(maxWidth: 520)
                            .frame(maxWidth: .infinity)
                    }
                    .frame(width: layout.controls.width, height: layout.controls.height)
                    .position(x: layout.controls.midX, y: layout.controls.midY)
                }
            }
            .background(Color.black.ignoresSafeArea())
            .foregroundStyle(.white)
            .buttonStyle(ScannerButtonStyle())
            .navigationTitle(continuous ? "连续扫描" : "扫描 ISBN")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭扫码", systemImage: "xmark") {
                        if session.records.isEmpty { finish() }
                        else { finishing = true; showHistory = true }
                    }.disabled(session.isSaving)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(torch ? "关闭手电筒" : "开启手电筒",
                           systemImage: torch ? "flashlight.on.fill" : "flashlight.off.fill") { torch.toggle() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $scanSettings) { settingsSheet }
        .sheet(isPresented: $showHistory) {
            ScanHistorySheet(session: session, onFinish: finishing ? finish : nil)
        }
        .sheet(isPresented: $showDraft) {
            NewCopySheet(draft: $draft, existingCopyCount: nil, lookupISBN: lookupISBN) { saved in
                guard saved else { return }
                session.recordConfirmed(draft)
                feedback = "已保存到本机"
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
        .onChange(of: photo) { _, value in
            guard let value else { return }
            photoTask?.cancel()
            photoTask = Task {
                recognizingPhoto = true
                feedback = "正在识别照片…"
                if let data = try? await value.loadTransferable(type: Data.self),
                   let code = await PhotoISBN.recognize(data) {
                    guard !Task.isCancelled else { return }
                    recognizingPhoto = false
                    scanPaused = false
                    recentCode = ""
                    await handleCode(code)
                } else {
                    recognizingPhoto = false
                    feedback = "未找到有效 ISBN，请拍清楚条码或数字。"
                }
                photo = nil
            }
        }
        .onDisappear { photoTask?.cancel() }
        .alert("输入 ISBN", isPresented: $showManual) {
            TextField("ISBN-10 / ISBN-13", text: $manualISBN)
            Button("录入") {
                let raw = manualISBN
                manualISBN = ""; scanPaused = false; recentCode = ""
                Task { await handleCode(raw) }
            }
            Button("没有 ISBN，手动录入") {
                manualISBN = ""
                prepareCopy()
                lookupISBN = nil
                scanPaused = true
                showDraft = true
            }
            Button("取消", role: .cancel) { manualISBN = "" }
        } message: { Text("也可在下一步手动补充书名。") }
        .alert("操作未完成", isPresented: Binding(
            get: { session.errorMessage != nil }, set: { if !$0 { session.errorMessage = nil } }
        )) { Button("好") { session.errorMessage = nil } }
        message: { Text(session.errorMessage ?? "") }
        .task(id: highlighted) {
            guard highlighted else { return }
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { highlighted = false }
        }
    }

    private func scannerLayout(in geometry: GeometryProxy) -> ScannerLayout {
        if #available(iOS 27.1, *) {
            func frames(_ regions: [ReservedRegion]) -> [CGRect] {
                regions.filter(\.isActive).map { region in
                    let frame = region.frame
                    return CGRect(x: frame.minX - region.margins.leading,
                                  y: frame.minY - region.margins.top,
                                  width: frame.width + region.margins.leading + region.margins.trailing,
                                  height: frame.height + region.margins.top + region.margins.bottom)
                }
            }
            return ScannerLayout(size: geometry.size,
                                 divisions: frames(geometry.reservedRegions(kind: .division, layoutDirectionBehavior: .fixed)),
                                 occlusions: frames(geometry.reservedRegions(kind: .occlusion, layoutDirectionBehavior: .fixed)))
        }
        return ScannerLayout(size: geometry.size)
    }

    private var cameraPane: some View {
        ScannerCamera(active: cameraActive, torch: torch, onCode: { code in
            Task { await handleCode(code) }
        }, onError: { cameraError = $0 })
        .overlay {
            GeometryReader { geometry in
                let target = ScannerCamera.targetRect(in: CGRect(origin: .zero, size: geometry.size))
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(highlighted ? Color.green : .white.opacity(0.85), lineWidth: highlighted ? 3 : 2)
                    .frame(width: target.width, height: target.height)
                    .position(x: target.midX, y: target.midY)
            }.accessibilityHidden(true).allowsHitTesting(false)
        }
    }

    private var scannerFooter: some View {
        VStack(spacing: 12) {
            if let record = session.latest {
                ScanResultCard(record: record, onUndo: { session.undo(record.id) },
                    onRetrySave: { Task { await session.retrySave(record.id) } },
                    onRetryLookup: { session.retryLookup(record.id) })
                .environment(\.colorScheme, .dark)
                .padding(14)
                .background(.black.opacity(0.9), in: RoundedRectangle(cornerRadius: 18))
                .accessibilityIdentifier("scan.latestResult")
            }
            VStack(spacing: 10) {
                Label(cameraError ?? feedback, systemImage: cameraError == nil ? "barcode.viewfinder" : "exclamationmark.triangle")
                    .font(.subheadline).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                    .accessibilityIdentifier("scan.guidance")
                if !session.records.isEmpty {
                    HStack {
                        Text(summary).font(.caption).monospacedDigit()
                        Spacer()
                        Button("本次记录") { finishing = false; showHistory = true }.accessibilityIdentifier("scan.history")
                    }
                }
                if scanPaused {
                    Button("继续扫描") { scanPaused = false; recentCode = ""; feedback = "将书背条码放入取景框" }
                }
                HStack {
                    PhotosPicker(selection: $photo, matching: .images) { Label("相册", systemImage: "photo") }
                    Spacer()
                    Button { showManual = true } label: { Label("手动输入", systemImage: "keyboard") }
                    Spacer()
                    Button { scanSettings = true } label: { Label("录入设置", systemImage: "slider.horizontal.3") }
                    if continuous && !recentCode.isEmpty && !scanPaused {
                        Spacer()
                        Button("再录一册") { recentCode = ""; feedback = "请对准需要新增一册的条码" }
                            .accessibilityLabel("再录一册相同条码")
                    }
                }
                .labelStyle(.iconOnly).disabled(recognizingPhoto || session.isSaving)
            }
            .padding(14)
            .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 18))
        }
    }

    private var summary: String {
        var parts = ["已录入 \(session.savedCount) 册"]
        if session.queryingCount > 0 { parts.append("查询中 \(session.queryingCount)") }
        if session.incompleteCount > 0 { parts.append("待补资料 \(session.incompleteCount)") }
        return parts.joined(separator: " · ")
    }

    private var settingsSheet: some View {
        NavigationStack {
            Form {
                Toggle("连续扫描并保存", isOn: $continuous)
                Section {
                    LibraryChoiceRow(kind: .location, value: $scanLocation)
                    LibraryChoiceRow(kind: .tags, value: $scanTags)
                } footer: { Text("应用到接下来扫描的每一册。书目资料会在保存后继续查询。") }
            }
            .navigationTitle("录入设置").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成", systemImage: "checkmark") { scanSettings = false } } }
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }

    private func prepareCopy() {
        draft.nextCopy()
        draft.tags = scanTags
        draft.location = scanLocation
    }

    private func finish() {
        onFinish(session.savedCount)
        dismiss()
    }

    private func handleCode(_ raw: String) async {
        guard !session.isSaving, !recognizingPhoto, !showDraft, !scanPaused, !scanSettings, !showHistory else { return }
        guard let isbn = ISBN.normalize(raw) else { feedback = "ISBN 无效，请核对数字。"; return }
        guard isbn != recentCode else { return }
        prepareCopy()
        recentCode = isbn
        draft.isbn = isbn
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { highlighted = true }
        if continuous && !isbn.hasPrefix("977") {
            feedback = "已识别，可准备下一本"
            await session.save(draft)
            if session.latest?.isSaved == true {
                feedback = "可继续扫描下一本；相同条码只会录入一次"
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                UIAccessibility.post(notification: .announcement, argument: "已保存到本机，可继续扫描")
            } else {
                feedback = "这册尚未保存，请在结果卡重试"
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        } else {
            scanPaused = true
            lookupISBN = isbn
            feedback = isbn.hasPrefix("977") ? "期刊条码：请核对并填写期号" : "已识别 ISBN，请核对资料"
            showDraft = true
        }
    }
}

private struct ScannerButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.padding(.horizontal, 8).frame(minWidth: 44, minHeight: 44)
            .background(.white.opacity(configuration.isPressed ? 0.30 : 0.16), in: Capsule())
    }
}

private struct ScanResultCard: View {
    let record: ScanRecord
    let onUndo: () -> Void
    let onRetrySave: () -> Void
    let onRetryLookup: () -> Void

    private var statusColor: Color {
        switch record.saveState {
        case .saved: .green
        case .failed: .red
        default: .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if record.saveState == .saving { ProgressView().accessibilityLabel("正在保存") }
                else {
                    Image(systemName: record.isSaved ? "checkmark.circle.fill" :
                        (record.saveState == .undone ? "arrow.uturn.backward.circle" : "exclamationmark.circle.fill"))
                        .foregroundStyle(statusColor)
                }
                Text(record.status).font(.subheadline.weight(.medium))
                Spacer()
                if record.isSaved { Button("撤销", action: onUndo).font(.subheadline) }
            }
            HStack(alignment: .top, spacing: 12) {
                CoverView(url: record.draft.coverUrl, width: 42, height: 58).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.title).font(.headline).lineLimit(2)
                    if !record.draft.author.isEmpty { Text(record.draft.author).font(.subheadline).lineLimit(1) }
                    if !record.draft.title.isEmpty && !record.draft.isbn.isEmpty {
                        Text(record.draft.isbn).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            HStack(alignment: .top, spacing: 8) {
                if record.isSaved && record.lookupState.isLoading { ProgressView().controlSize(.small) }
                Text(record.detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if case .failed = record.saveState { Button("重试保存", action: onRetrySave) }
            if record.isSaved && !record.lookupState.isLoading {
                if case .failed = record.lookupState { Button("重试查询资料", action: onRetryLookup) }
                else if record.lookupState == .notFound { Button("重新查询资料", action: onRetryLookup) }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct ScanHistorySheet: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: ScanSession
    var onFinish: (() -> Void)? = nil
    @State private var editingBook: BookInfo?
    @State private var editingRecordID: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("已录入 \(session.savedCount) 册 · 查询中 \(session.queryingCount) · 待补资料 \(session.incompleteCount)")
                        .font(.subheadline).monospacedDigit()
                    if session.failedCount > 0 {
                        Label("\(session.failedCount) 册未保存，请重试。", systemImage: "exclamationmark.circle")
                            .foregroundStyle(.red)
                    }
                    if session.incompleteCount > 0 {
                        Button("重试未补全资料") { session.retryIncompleteLookups() }
                    }
                }
                ForEach(session.records) { record in
                    Section {
                        ScanResultCard(record: record, onUndo: { session.undo(record.id) },
                            onRetrySave: { Task { await session.retrySave(record.id) } },
                            onRetryLookup: { session.retryLookup(record.id) })
                            .buttonStyle(.borderless)
                        if record.isSaved {
                            Button(record.draft.title.isEmpty ? "补充资料" : "查看与编辑") {
                                editingRecordID = record.id
                                editingBook = store.createdBook(record.id)
                            }
                        }
                    }
                }
            }
            .navigationTitle(onFinish == nil ? "本次录入记录" : "本次录入完成")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(onFinish == nil ? "完成" : "返回书库", systemImage: "checkmark") {
                        if let onFinish { onFinish() } else { dismiss() }
                    }
                }
            }
            .sheet(item: $editingBook, onDismiss: {
                if let editingRecordID { session.refreshRecord(editingRecordID) }
            }) { book in EditBookSheet(book: book, onBookRemoved: {}) }
        }
    }
}

struct NewCopySheet: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @Binding var draft: BookDraft
    let existingCopyCount: Int?
    let lookupISBN: String?
    let onFinish: (Bool) -> Void
    @State private var saving = false
    @State private var message: String?
    @StateObject private var lookup: DraftLookup
    @State private var lookupGeneration = UUID()
    @State private var foundCopyCount: Int?

    init(draft: Binding<BookDraft>, existingCopyCount: Int?, lookupISBN: String? = nil,
         onFinish: @escaping (Bool) -> Void) {
        _draft = draft
        self.existingCopyCount = existingCopyCount
        self.lookupISBN = lookupISBN
        self.onFinish = onFinish
        _lookup = StateObject(wrappedValue: DraftLookup(state: lookupISBN == nil ? .idle : .loading))
    }

    var body: some View {
        NavigationStack {
            Form {
                if let count = foundCopyCount ?? existingCopyCount, count > 0 {
                    Section {
                        Label("这本书已有 \(count) 册；保存会新增一册。", systemImage: "books.vertical").font(.footnote)
                    }
                }
                if draft.isbn.hasPrefix("977") {
                    Section {
                        Label("请核对期号并写入备注，避免把不同期刊混为一册。", systemImage: "exclamationmark.circle")
                            .font(.footnote)
                    }
                }
                if lookup.state.isLoading {
                    loadingSection
                    Section("标签") { LibraryChoiceRow(kind: .tags, value: $draft.tags) }
                    DraftFields(draft: $draft, showBookFields: false)
                } else {
                    lookupNotice
                    if !draft.title.isEmpty {
                        Section {
                            HStack(spacing: 14) {
                                CoverView(url: draft.coverUrl, width: 48, height: 66)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(draft.title).font(.headline)
                                    if !draft.author.isEmpty { Text(draft.author).font(.subheadline).foregroundStyle(.secondary) }
                                }
                            }
                        }
                    }
                    DraftFields(draft: $draft)
                }
                if let message { Section { Label(message, systemImage: "exclamationmark.circle").foregroundStyle(.red) } }
            }
            .disabled(saving)
            .navigationTitle("确认录入").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", systemImage: "xmark") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", systemImage: "checkmark", action: save)
                        .disabled(saving || lookup.state.isLoading || (draft.isbn.isEmpty && draft.title.isEmpty))
                        .accessibilityIdentifier("scan.confirmSave")
                }
            }
            .interactiveDismissDisabled(saving)
            .task(id: lookupGeneration) { await queryMetadata() }
        }
        .presentationDetents(lookupISBN == nil ? [.large] : [.fraction(0.72), .large])
        .presentationDragIndicator(.visible)
    }

    private var loadingSection: some View {
        Section {
            Label("已识别 ISBN", systemImage: "barcode").font(.subheadline)
            Text(draft.isbn).monospacedDigit().textSelection(.enabled)
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 6).fill(.secondary.opacity(0.12)).frame(width: 48, height: 66)
                VStack(alignment: .leading, spacing: 10) {
                    RoundedRectangle(cornerRadius: 4).fill(.secondary.opacity(0.12)).frame(height: 16)
                    RoundedRectangle(cornerRadius: 4).fill(.secondary.opacity(0.12)).frame(width: 110, height: 12)
                    RoundedRectangle(cornerRadius: 4).fill(.secondary.opacity(0.12)).frame(width: 140, height: 12)
                }
            }.accessibilityHidden(true)
            ProgressView("正在查找图书资料…").accessibilityIdentifier("scan.lookupLoading")
            if lookup.isSlow {
                Text("查询时间较长，可先手动填写或仅保存 ISBN。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            HStack {
                Button("手动填写") { stopLookup() }
                Spacer()
                Button("仅保存 ISBN") { stopLookup(); save() }
            }.buttonStyle(.borderless)
        }
    }

    @ViewBuilder private var lookupNotice: some View {
        if lookup.state == .notFound {
            Section {
                Label("暂未找到图书资料", systemImage: "book.closed").font(.subheadline)
                Text("可以手动填写，或仅保存 ISBN，稍后补充书名。")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("重新查询", action: retryLookup)
                Button("仅保存 ISBN", action: save)
            }
        } else if case .failed(let error) = lookup.state {
            Section {
                Label("图书资料查询失败，ISBN 已识别", systemImage: "exclamationmark.triangle").font(.subheadline)
                Text(error).font(.footnote).foregroundStyle(.secondary)
                Button("重试查询", action: retryLookup)
                Button("仅保存 ISBN", action: save)
            }
        }
    }

    private func stopLookup() {
        lookup.stop()
        lookupGeneration = UUID()
    }

    private func retryLookup() {
        message = nil
        lookup.prepare()
        lookupGeneration = UUID()
    }

    private func queryMetadata() async {
        guard let isbn = lookupISBN, lookup.state.isLoading else { return }
        foundCopyCount = store.copyCount(for: isbn)
        let requestID = draft.requestId
        let generation = lookupGeneration
        guard let result = await lookup.load(isbn, using: { try await store.lookup($0) }),
              !Task.isCancelled, generation == lookupGeneration,
              draft.requestId == requestID, draft.isbn == isbn else { return }
        if let metadata = result.resolvedMetadata { draft.apply(metadata) }
        foundCopyCount = result.book?.copyCount ?? store.copyCount(for: isbn)
    }

    private func save() {
        guard !saving, !lookup.state.isLoading else { return }
        saving = true
        message = nil
        Task { @MainActor in
            await Task.yield()
            defer { saving = false }
            do {
                let saved = try store.create(draft)
                onFinish(saved)
                dismiss()
            } catch { message = error.localizedDescription }
        }
    }
}

enum PhotoISBN {
    static func recognize(_ data: Data) async -> String? {
        await Task<String?, Never>.detached(priority: .userInitiated) {
            let barcode = VNDetectBarcodesRequest()
            if (try? VNImageRequestHandler(data: data, options: [:]).perform([barcode])) != nil {
                for result in barcode.results ?? [] {
                    if let raw = result.payloadStringValue, let value = ISBN.normalize(raw) { return value }
                }
            }
            let text = VNRecognizeTextRequest()
            text.recognitionLevel = .accurate
            guard (try? VNImageRequestHandler(data: data, options: [:]).perform([text])) != nil else { return nil }
            let content = (text.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
            let patterns = [#"(?:977|978|979)(?:[\s-]?\d){10}"#, #"\d(?:[\s-]?\d){8}[\s-]?[\dXx]"#]
            for pattern in patterns {
                guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
                for match in regex.matches(in: content, range: NSRange(content.startIndex..., in: content)) {
                    if let range = Range(match.range, in: content), let value = ISBN.normalize(String(content[range])) {
                        return value
                    }
                }
            }
            return nil
        }.value
    }
}
