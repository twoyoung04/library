import SwiftUI

struct DraftFields: View {
    @Binding var draft: BookDraft
    var showBookFields = true
    var showCopyFields = true

    var body: some View {
        if showBookFields {
            Section("书目信息") {
                LabeledContent("书名") { TextField("未填写", text: $draft.title).accessibilityLabel("书名") }
                LabeledContent("作者") { TextField("未填写", text: $draft.author).accessibilityLabel("作者") }
            }
            Section("出版资料") {
                LabeledContent("出版社") {
                    TextField("未填写", text: $draft.publisher).accessibilityLabel("出版社")
                }
                LabeledContent("出版年") {
                    TextField("未填写", value: $draft.publishedYear, format: .number.grouping(.never))
                        .keyboardType(.numberPad).accessibilityLabel("出版年")
                }
                LabeledContent("ISBN") {
                    TextField("未填写", text: $draft.isbn)
                        .keyboardType(.asciiCapable).textInputAutocapitalization(.characters)
                        .autocorrectionDisabled().accessibilityLabel("ISBN 或期刊条码")
                }
            }
            Section("补充资料") {
                LabeledContent("封面链接") {
                    TextField("未填写", text: $draft.coverUrl)
                        .keyboardType(.URL).textInputAutocapitalization(.never).accessibilityLabel("封面链接")
                }
                LibraryChoiceRow(kind: .tags, value: $draft.tags)
            }
        }
        if showCopyFields { Section("我的藏书") {
            LibraryChoiceRow(kind: .location, value: $draft.location)
            Picker("阅读状态", selection: $draft.status) {
                ForEach(CopyInfo.readingStates, id: \.0) { value, title in
                    Text(title).tag(value)
                }
            }
            TextField("入藏日期 YYYY-MM-DD", text: Binding(
                get: { draft.acquiredOn ?? "" },
                set: { draft.acquiredOn = $0.isEmpty ? nil : $0 }
            )).keyboardType(.numbersAndPunctuation)
            LabeledContent("备注") {
                TextField("未填写", text: $draft.notes, axis: .vertical)
                    .lineLimit(2...5).accessibilityLabel("备注")
            }
        } }
    }
}

enum LibraryChoiceKind {
    case tags, location

    var label: String { self == .tags ? "标签" : "存放位置" }
    var name: String { self == .tags ? "标签" : "位置" }
    var limit: Int { self == .tags ? 80 : 120 }
}

struct LibraryChoiceRow: View {
    let kind: LibraryChoiceKind
    @Binding var value: String
    @State private var showingChoices = false

    var body: some View {
        Button {
            showingChoices = true
        } label: {
            LabeledContent(kind.label) {
                HStack(spacing: 8) {
                    Text(value.isEmpty ? "未设置" : value)
                        .multilineTextAlignment(.trailing)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(kind.label)
        .accessibilityValue(value.isEmpty ? "未设置" : value)
        .sheet(isPresented: $showingChoices) {
            LibraryChoiceSheet(kind: kind, initialValue: value) { value = $0 }
                .presentationDetents([.large])
        }
    }
}

private struct LibraryChoiceSheet: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    let kind: LibraryChoiceKind
    let onChoose: (String) -> Void
    @State private var selected: [String]
    @State private var query = ""

    init(kind: LibraryChoiceKind, initialValue: String, onChoose: @escaping (String) -> Void) {
        self.kind = kind
        self.onChoose = onChoose
        _selected = State(initialValue: kind == .tags
            ? BookDraft.tagNames(in: initialValue)
            : (initialValue.isEmpty ? [] : [initialValue]))
    }

    private var options: [String] {
        let saved = kind == .tags ? store.tags.map(\.name) : store.locations
        return Set(saved + selected).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var nameError: String? {
        if searchTerm.unicodeScalars.count > kind.limit { return "名称最多 \(kind.limit) 字。" }
        if kind == .tags, searchTerm.rangeOfCharacter(from: BookDraft.tagSeparators) != nil {
            return "标签名称不能包含逗号、顿号或换行。"
        }
        return nil
    }

    var body: some View {
        let all = options
        let recent = (kind == .tags ? store.recentTags : store.recentLocations).filter { all.contains($0) }
        NavigationStack {
            List {
                TextField("搜索或输入新\(kind.name)名称", text: $query)
                    .accessibilityLabel("搜索或输入新\(kind.name)名称")
                    .autocorrectionDisabled()

                if kind == .tags, !selected.isEmpty {
                    Section("已选标签") {
                        Text(selected.joined(separator: BookDraft.tagSeparator))
                    }
                }

                if searchTerm.isEmpty {
                    if kind == .location {
                        choice("未设置", isSelected: selected.isEmpty) { finish("") }
                    }
                    if !recent.isEmpty {
                        Section("最近使用") { choices(recent) }
                    }
                    let remaining = all.filter { !recent.contains($0) }
                    if !remaining.isEmpty {
                        Section(recent.isEmpty ? "全部\(kind.name)" : "其他\(kind.name)") { choices(remaining) }
                    }
                } else {
                    choices(all.filter {
                        $0.localizedStandardContains(searchTerm)
                            || $0.trimmingCharacters(in: .whitespacesAndNewlines) == searchTerm
                    })
                    if !all.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines) == searchTerm }) {
                        if let nameError {
                            Text(nameError).foregroundStyle(.secondary)
                        } else {
                            Button { select(searchTerm); query = "" } label: {
                                Label("新建\(kind.name)「\(searchTerm)」", systemImage: "plus")
                            }
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("选择\(kind.label)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", systemImage: "xmark") { dismiss() } }
                if kind == .tags {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成", systemImage: "checkmark") { finish(selected.joined(separator: BookDraft.tagSeparator)) }
                    }
                }
            }
        }
    }

    private func choices(_ names: [String]) -> some View {
        ForEach(names, id: \.self) { name in
            choice(name, isSelected: selected.contains(name)) { select(name) }
        }
    }

    private func choice(_ name: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(name).foregroundStyle(.primary)
                Spacer()
                if isSelected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func select(_ name: String) {
        if kind == .location {
            finish(name)
        } else if let index = selected.firstIndex(of: name) {
            selected.remove(at: index)
        } else {
            selected.append(name)
        }
    }

    private func finish(_ value: String) {
        onChoose(value)
        dismiss()
    }
}

struct EditBookSheet: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    let book: BookInfo
    let onBookRemoved: () -> Void
    @State private var draft: BookDraft
    @State private var copies: [CopyInfo]
    @State private var saving = false
    @State private var message: String?

    init(book: BookInfo, onBookRemoved: @escaping () -> Void) {
        self.book = book
        self.onBookRemoved = onBookRemoved
        _draft = State(initialValue: BookDraft(book: book))
        _copies = State(initialValue: book.copies ?? [])
    }

    var body: some View {
        NavigationStack {
            Form {
                DraftFields(draft: $draft, showCopyFields: false)
                if !copies.isEmpty {
                    Section("我的藏书") {
                        ForEach(Array(copies.enumerated()), id: \.element.id) { index, copy in
                            NavigationLink {
                                EditCopyForm(book: book, copy: copy, isLastCopy: copies.count == 1) { updated in
                                    if let updated, let i = copies.firstIndex(where: { $0.id == updated.id }) {
                                        copies[i] = updated
                                    } else if updated == nil {
                                        copies.removeAll { $0.id == copy.id }
                                        if copies.isEmpty {
                                            onBookRemoved()
                                            dismiss()
                                        }
                                    }
                                }
                            } label: {
                                Text(copies.count == 1 ? "编辑位置、状态与备注" : "编辑第 \(index + 1) 册")
                            }
                        }
                    }
                }
                if let message { Text(message).foregroundStyle(.red) }
            }
            .disabled(saving)
            .navigationTitle("编辑图书")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", systemImage: "xmark") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", systemImage: "checkmark") {
                        Task {
                            saving = true; defer { saving = false }
                            do { try store.updateBook(book.id, draft: draft); dismiss() }
                            catch { message = error.localizedDescription }
                        }
                    }.disabled(saving)
                }
            }
            .interactiveDismissDisabled(saving)
        }
    }
}

struct EditCopyForm: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    let book: BookInfo
    let copy: CopyInfo
    let isLastCopy: Bool
    let onChange: (CopyInfo?) -> Void
    @State private var draft: BookDraft
    @State private var saving = false
    @State private var showDelete = false
    @State private var deleting = false
    @State private var message: String?

    init(book: BookInfo, copy: CopyInfo, isLastCopy: Bool, onChange: @escaping (CopyInfo?) -> Void) {
        self.book = book; self.copy = copy
        self.isLastCopy = isLastCopy
        self.onChange = onChange
        _draft = State(initialValue: BookDraft(book: book, copy: copy))
    }

    var body: some View {
        Form {
            DraftFields(draft: $draft, showBookFields: false)
            Section { Button("删除这一册", role: .destructive) { showDelete = true } }
            if let message { Text(message).foregroundStyle(.red) }
        }
        .disabled(saving || deleting)
        .navigationTitle("编辑藏书")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(saving || deleting)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存", systemImage: "checkmark") {
                    Task {
                        saving = true; defer { saving = false }
                        do {
                            let updated = try store.updateCopy(copy.id, draft: draft)
                            dismiss()
                            onChange(updated)
                        }
                        catch { message = error.localizedDescription }
                    }
                }.disabled(saving || deleting)
            }
        }
        .confirmationDialog("确定删除这一册？", isPresented: $showDelete) {
            Button("删除", role: .destructive) {
                Task {
                    deleting = true; defer { deleting = false }
                    do {
                        try store.deleteCopy(copy)
                        if !isLastCopy { dismiss() }
                        onChange(nil)
                    }
                    catch { message = error.localizedDescription }
                }
            }
        } message: { Text("如果这是最后一册，对应图书记录也会删除。") }
        .interactiveDismissDisabled(saving || deleting)
    }
}
