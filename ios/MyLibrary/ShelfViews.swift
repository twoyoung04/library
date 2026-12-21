import SwiftUI
import UniformTypeIdentifiers

struct ShelfView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selectedBookID: Int?
    @State private var compactColumn: NavigationSplitViewColumn = .sidebar
    @Namespace private var searchTransition
    let onScan: () -> Void
    let onManual: () -> Void
    @State private var showFilters = false
    @State private var isSearching = false
    private let horizontalInset: CGFloat = 20

    private var hasFilters: Bool {
        store.tagId != nil || !store.location.isEmpty || store.sort != "added_desc"
    }

    private var shelfHeading: some View {
        HStack(spacing: 12) {
            Text("藏书")
                .font(.largeTitle.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button(action: onScan) {
                Image(systemName: "barcode.viewfinder")
                    .font(.title3.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.accent)
            .accessibilityLabel("扫码录书")
        }
        .padding(.horizontal, horizontalInset)
        .padding(.top, 10)
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Button {
                setSearching(true)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").accessibilityHidden(true)
                    Text("书名、作者、ISBN 等").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("搜索藏书")
            .accessibilityIdentifier("shelf.openSearch")
            Button {
                showFilters = true
            } label: {
                Image(systemName: hasFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                    .foregroundStyle(hasFilters ? Palette.accent : Color.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("筛选与排序")
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .frame(minHeight: 48)
    }

    private var pinnedSearchBar: some View {
        Group {
            if #available(iOS 26, *) {
                searchBar.glassEffect(.regular, in: .capsule)
            } else {
                searchBar.background(.regularMaterial, in: Capsule())
            }
        }
        .matchedGeometryEffect(id: "search-field", in: searchTransition,
                               properties: reduceMotion ? [] : .frame)
        .padding(.horizontal, horizontalInset)
        .padding(.vertical, 7)
    }

    private var bookList: some View {
        LazyVStack(spacing: 0) {
            ForEach(store.items) { item in
                Button { selectBook(item.edition.id) } label: {
                    BookRow(
                        item: item,
                        horizontalInset: horizontalInset,
                        showsDivider: item.id != store.items.last?.id
                    )
                }
                .buttonStyle(BookRowButtonStyle())
                .background(horizontalSizeClass == .regular && selectedBookID == item.edition.id
                            ? Palette.accent.opacity(0.1) : Color.clear)
                .accessibilityAddTraits(horizontalSizeClass == .regular && selectedBookID == item.edition.id ? .isSelected : [])
            }
        }
    }

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            ZStack {
                Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
                ScrollViewReader { _ in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                            shelfHeading.id("shelf-heading")
                            Section {
                                LazyVStack(alignment: .leading, spacing: 14) {
                                    if store.items.isEmpty && (!store.isLoading || store.total > 0) {
                                        if store.search.isEmpty && store.tagId == nil && store.location.isEmpty && store.errorMessage == nil {
                                            ContentUnavailableView {
                                                Label("书库还是空的", systemImage: "books.vertical")
                                            } description: {
                                                Text("扫描书背的 ISBN，添加第一本书。")
                                            } actions: {
                                                Button("扫码录书", action: onScan).buttonStyle(.borderedProminent)
                                                Button("手动录入", action: onManual)
                                            }
                                            .padding(.horizontal, horizontalInset)
                                            .padding(.top, 46)
                                        } else {
                                            ContentUnavailableView(
                                                store.errorMessage == nil ? "没有找到图书" : "暂时无法加载书库",
                                                systemImage: store.errorMessage == nil ? "magnifyingglass" : "wifi.exclamationmark",
                                                description: Text(store.errorMessage ?? "试试其他关键词或筛选条件。")
                                            )
                                            .padding(.horizontal, horizontalInset)
                                            .padding(.top, 46)
                                        }
                                    }
                                    if !store.items.isEmpty {
                                        bookList
                                    }
                                    if store.isLoading && store.total == 0 {
                                        ProgressView().frame(maxWidth: .infinity).padding(24)
                                    }
                                }
                                .padding(.top, 5)
                                .padding(.bottom, 30)
                            } header: {
                                if isSearching {
                                    Color.clear.frame(height: 62)
                                } else {
                                    pinnedSearchBar
                                }
                            }
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .refreshable { await store.refresh() }
                }
                .opacity(isSearching ? 0 : 1)
                .offset(y: isSearching && !reduceMotion ? -12 : 0)
                .allowsHitTesting(!isSearching)
                .accessibilityHidden(isSearching)
                ZStack {
                    if isSearching {
                        ShelfSearchView(searchTransition: searchTransition,
                                        selectedBookID: selectedBookID, onSelect: selectBook,
                                        onFilters: { showFilters = true }) {
                            store.search = ""
                            setSearching(false)
                        }
                        .transition(.opacity)
                    }
                }
                .allowsHitTesting(isSearching)
                .accessibilityHidden(!isSearching)
                .zIndex(1)
            }
            .toolbar(isSearching ? .hidden : .visible, for: .tabBar)
            .navigationTitle("藏书")
            .toolbar(.hidden, for: .navigationBar)
            .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 440)
            .sheet(isPresented: $showFilters) { FilterSheet() }
        } detail: {
            if let selectedBookID {
                BookDetailView(bookId: selectedBookID, onRemoved: {
                    self.selectedBookID = nil
                    compactColumn = .sidebar
                })
                .id(selectedBookID)
            } else {
                ContentUnavailableView("选择一本图书", systemImage: "book.closed",
                                       description: Text("从书库中选择图书，查看详情或编辑藏书。"))
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: store.username) { _, _ in
            selectedBookID = nil
            compactColumn = .sidebar
        }
    }

    private func selectBook(_ id: Int) {
        selectedBookID = id
        compactColumn = .detail
    }

    private func setSearching(_ presented: Bool) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.16) : .spring(duration: 0.35, bounce: 0)) {
            isSearching = presented
        }
    }
}

/// Search stays in the shelf's navigation stack so returning from a book preserves results.
private struct ShelfSearchView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let searchTransition: Namespace.ID
    let selectedBookID: Int?
    let onSelect: (Int) -> Void
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @FocusState private var searchFocused: Bool
    let onFilters: () -> Void
    let onClose: () -> Void

    private var query: String { store.search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                searchField
                Button {
                    searchFocused = false
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.title3)
                        .frame(width: 48, height: 48)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .modifier(SearchSurface())
                .accessibilityLabel("关闭搜索")
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 18)

            if store.tagId != nil || !store.location.isEmpty {
                Button("已应用筛选 · 调整") {
                    searchFocused = false
                    onFilters()
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, 20)
            }
            ScrollView {
                if query.isEmpty {
                    recentSearches
                } else if store.items.isEmpty {
                    ContentUnavailableView.search(text: query)
                        .padding(.top, 30)
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        Text("搜索结果 · \(store.items.count) 册")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .padding(.horizontal, 20).padding(.bottom, 12)
                        ForEach(store.items) { item in
                            Button {
                                store.rememberSearch()
                                searchFocused = false
                                onSelect(item.edition.id)
                            } label: {
                                BookRow(item: item, horizontalInset: 20,
                                        showsDivider: item.id != store.items.last?.id)
                            }
                            .buttonStyle(BookRowButtonStyle())
                            .background(horizontalSizeClass == .regular && selectedBookID == item.edition.id
                                        ? Palette.accent.opacity(0.1) : Color.clear)
                            .accessibilityAddTraits(horizontalSizeClass == .regular && selectedBookID == item.edition.id ? .isSelected : [])
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .task {
            // Let the field start moving before the keyboard changes the safe area.
            if !reduceMotion {
                do { try await Task.sleep(for: .milliseconds(120)) }
                catch { return }
            }
            searchFocused = true
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            TextField("搜索藏书", text: $store.search, prompt: Text("书名、作者、ISBN 等"))
                .focused($searchFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .accessibilityIdentifier("shelf.searchField")
                .onSubmit {
                    store.rememberSearch()
                    searchFocused = false
                }
            if !store.search.isEmpty {
                Button {
                    store.search = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 48)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, store.search.isEmpty ? 16 : 0)
        .frame(minHeight: 48)
        .modifier(SearchSurface())
        .matchedGeometryEffect(id: "search-field", in: searchTransition,
                               properties: reduceMotion ? [] : .frame)
    }

    private var recentSearches: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("最近搜索").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                if !store.recentSearches.isEmpty {
                    Button("清空") { store.clearRecentSearches() }
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel("清空最近搜索")
                }
            }
            .padding(.horizontal, 20)
            if store.recentSearches.isEmpty {
                Text("搜索书名、作者或 ISBN，快速找到你的藏书。")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(store.recentSearches, id: \.self) { term in
                        Button {
                            store.search = term
                            store.rememberSearch()
                            searchFocused = false
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "clock").foregroundStyle(.secondary)
                                Text(term).frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 20).padding(.vertical, 16)
                            .frame(minHeight: 56)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(BookRowButtonStyle())
                        .overlay(alignment: .bottom) {
                            Divider().padding(.leading, 54).padding(.trailing, 20)
                        }
                    }
                }
            }
        }
    }
}

private struct SearchSurface: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.glassEffect(.regular, in: .capsule)
        } else {
            content
                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                .overlay(Capsule().strokeBorder(Color(uiColor: .separator).opacity(0.3), lineWidth: 0.5))
        }
    }
}

private struct BookRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let item: BookItem
    let horizontalInset: CGFloat
    let showsDivider: Bool

    private let coverWidth: CGFloat = 52
    private let columnSpacing: CGFloat = 12

    var body: some View {
        HStack(spacing: columnSpacing) {
            CoverView(url: item.edition.coverUrl, width: coverWidth, height: 73)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.edition.displayTitle)
                    .font(.headline)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .truncationMode(.tail)
                Text(item.edition.author.isEmpty ? "作者未录入" : item.edition.author)
                    .font(.subheadline).foregroundStyle(.secondary)
                if !item.copy.location.isEmpty {
                    Text(item.copy.location)
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, horizontalInset)
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
            if showsDivider {
                Divider()
                    .padding(.leading, horizontalInset + coverWidth + columnSpacing)
                    .padding(.trailing, horizontalInset)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct BookRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.primary)
            .background(configuration.isPressed ? Color(uiColor: .tertiarySystemFill) : .clear)
    }
}

struct CoverView: View {
    let url: String
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        Color(red: 0.85, green: 0.81, blue: 0.74)
            .frame(width: width, height: height)
            .overlay {
                if let link = URL(string: url), !url.isEmpty {
                    AsyncImage(url: link) { image in image.resizable().scaledToFill() }
                        placeholder: { Image(systemName: "book.closed").foregroundStyle(Palette.muted) }
                } else {
                    Image(systemName: "book.closed").font(.title2).foregroundStyle(Palette.muted)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct FilterSheet: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Picker("排序", selection: $store.sort) {
                    Text("最近录入").tag("added_desc")
                    Text("最早录入").tag("added_asc")
                    Text("书名 A–Z").tag("title_asc")
                    Text("书名 Z–A").tag("title_desc")
                    Text("出版年 新–旧").tag("year_desc")
                    Text("出版年 旧–新").tag("year_asc")
                }
                Picker("标签", selection: $store.tagId) {
                    Text("全部标签").tag(Optional<Int>.none)
                    ForEach(store.tags) { tag in Text(tag.name).tag(Optional(tag.id)) }
                }
                Picker("位置", selection: $store.location) {
                    Text("全部位置").tag("")
                    Text("未录入位置").tag("missing")
                    ForEach(store.locations, id: \.self) { place in Text(place).tag("place:" + place) }
                }
                Button("清除筛选") { store.tagId = nil; store.location = ""; store.sort = "added_desc" }
            }
            .navigationTitle("筛选与排序")
            .toolbar { ToolbarItem(placement: .confirmationAction) {
                Button("完成", systemImage: "checkmark") { dismiss() }
            } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct BookDetailView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let bookId: Int
    var onRemoved: (() -> Void)? = nil
    @State private var book: BookInfo?
    @State private var editing = false
    @State private var removedLastCopy = false
    @State private var error: String?

    var body: some View {
        Group {
            if let book {
                ScrollView {
                    VStack(alignment: .leading, spacing: 30) {
                        bookIdentity(book)
                        VStack(alignment: .leading, spacing: 16) {
                            sectionTitle("书目信息")
                            VStack(alignment: .leading, spacing: 22) {
                                LazyVGrid(columns: dynamicTypeSize.isAccessibilitySize
                                          ? [GridItem(.flexible(), alignment: .leading)]
                                          : [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                                          alignment: .leading, spacing: 20) {
                                    publicationField("出版社", value: book.publisher.isEmpty ? "未录入" : book.publisher)
                                    publicationField("出版年", value: book.publishedYear.map(String.init) ?? "未录入")
                                }
                                publicationField("ISBN", value: book.isbn ?? "未录入", monospaced: true)
                            }
                            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18))
                        }
                        if !book.tags.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                sectionTitle("标签")
                                Label(book.tags.map(\.name).joined(separator: "  ·  "), systemImage: "tag")
                                    .font(.subheadline).foregroundStyle(Palette.accent)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if let copies = book.copies, !copies.isEmpty {
                            VStack(alignment: .leading, spacing: 16) {
                                HStack(alignment: .firstTextBaseline) {
                                    sectionTitle("我的藏书")
                                    Spacer()
                                    Text("\(copies.count) 册").font(.subheadline).foregroundStyle(.secondary)
                                }
                                ForEach(Array(copies.enumerated()), id: \.element.id) { index, copy in
                                    copyCard(copy, number: copies.count > 1 ? index + 1 : nil)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 36)
                    .frame(maxWidth: 620).frame(maxWidth: .infinity)
                }
                .refreshable { await reload() }
                .accessibilityIdentifier("book.detail.content")
            } else if let error {
                ContentUnavailableView {
                    Label("暂时无法加载图书", systemImage: "wifi.exclamationmark")
                } description: { Text(error) } actions: {
                    Button("重试") { Task { await reload() } }
                }
            } else { ProgressView("正在加载图书") }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("图书详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if book != nil {
                ToolbarItem(placement: .topBarTrailing) { Button("编辑", systemImage: "square.and.pencil") { editing = true } }
            }
        }
        .task(id: bookId) { await reload() }
        .onChange(of: store.isLoading) { _, value in
            if !value && !editing { Task { await reload() } }
        }
        .sheet(isPresented: $editing, onDismiss: {
            if removedLastCopy {
                if let onRemoved { onRemoved() } else { dismiss() }
            }
            else { Task { await reload() } }
        }) {
            if let book { EditBookSheet(book: book, onBookRemoved: { removedLastCopy = true }) }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.headline).accessibilityAddTraits(.isHeader)
    }

    private func bookIdentity(_ book: BookInfo) -> some View {
        VStack(spacing: 20) {
            CoverView(url: book.coverUrl, width: 142, height: 198)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .shadow(color: .black.opacity(0.12), radius: 10, x: 0, y: 7)
                .accessibilityHidden(true)
            VStack(spacing: 10) {
                Text(book.displayTitle).font(.system(.title, design: .serif).weight(.semibold))
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(book.author.isEmpty ? "作者未录入" : book.author)
                    .font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 16).frame(maxWidth: .infinity)
    }

    private func publicationField(_ title: String, value: String, monospaced: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(monospaced ? .system(.subheadline, design: .monospaced) : .body)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var copyLocationLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
    }

    private func copyCard(_ copy: CopyInfo, number: Int?) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            if let number {
                Text("第 \(number) 册").font(.subheadline).foregroundStyle(.secondary)
            }
            copyLocationLayout {
                Image(systemName: "books.vertical.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(copy.location.isEmpty ? Color.secondary : Palette.accent)
                    .padding(12)
                    .background(Palette.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text("存放位置").font(.caption).foregroundStyle(.secondary)
                    Text(copy.location.isEmpty ? "尚未录入存放位置" : copy.location)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(copy.location.isEmpty ? Color.secondary : Palette.accent)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            if let date = copy.acquiredOn {
                Text("入藏于 \(date)").font(.subheadline).foregroundStyle(.secondary)
            }
            if !copy.notes.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("备注").font(.caption).foregroundStyle(.secondary)
                    Text(copy.notes).font(.body).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func reload() async {
        do { book = try store.book(bookId); error = nil }
        catch { self.book = nil; self.error = error.localizedDescription }
    }
}

struct SettingsView: View {
    @Environment(\.openURL) private var openURL
    @State private var reviewMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        AccountSettingsView()
                    } label: {
                        Label("账号", systemImage: "person.crop.circle")
                    }
                    NavigationLink {
                        SyncSettingsView()
                    } label: {
                        Label("同步", systemImage: "arrow.triangle.2.circlepath")
                    }
                    NavigationLink {
                        AdvancedSettingsView()
                    } label: {
                        Label("高级", systemImage: "slider.horizontal.3")
                    }
                }
                Section {
                    Button(action: openReviewPage) {
                        Label("为书隅评分⭐️⭐️⭐️⭐️⭐️", systemImage: "star")
                    }
                    .accessibilityLabel("为书隅评分")
                }
                Section("关于书隅") {
                    Link(destination: URL(string: ServerConfig.defaultURL + "/privacy/")!) {
                        Label("隐私政策", systemImage: "hand.raised")
                    }
                    Link(destination: URL(string: ServerConfig.defaultURL + "/support/")!) {
                        Label("帮助与反馈", systemImage: "questionmark.circle")
                    }
                    Link(destination: URL(string: ServerConfig.defaultURL + "/terms/")!) {
                        Label("使用条款", systemImage: "doc.text")
                    }
                    LabeledContent("版本", value: appVersion)
                }
            }
            .navigationTitle("设置")
            .alert("为书隅评分", isPresented: Binding(
                get: { reviewMessage != nil },
                set: { if !$0 { reviewMessage = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(reviewMessage ?? "")
            }
        }
    }

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }

    private func openReviewPage() {
        guard let appID = Bundle.main.object(forInfoDictionaryKey: "AppStoreID") as? String,
              let numericID = UInt64(appID), numericID > 0,
              let url = URL(string: "https://apps.apple.com/app/id\(numericID)?action=write-review") else {
            reviewMessage = "App Store 评分页面暂未开放。"
            return
        }
        openURL(url) { accepted in
            if !accepted { reviewMessage = "无法打开 App Store，请稍后再试。" }
        }
    }
}

private struct AdvancedSettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var importBooks = false
    @State private var exportBooks = false
    @State private var backup: LibraryBackup?
    @State private var backupMessage: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("藏书总数", value: "\(store.total) 册")
                if let message = store.storageError {
                    Text(message).foregroundStyle(.secondary)
                }
            }
            Section {
                Button {
                    backup = store.backup()
                    exportBooks = true
                } label: {
                    Label("导出到文件", systemImage: "square.and.arrow.up")
                }
                .disabled(store.storageError != nil || store.localCount == 0)
                Button {
                    importBooks = true
                } label: {
                    Label("从文件导入", systemImage: "square.and.arrow.down")
                }
                .disabled(store.storageError != nil)
            } header: {
                Text("书库备份")
            } footer: {
                if let backupMessage { Text(backupMessage) }
            }
        }
        .navigationTitle("高级")
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(isPresented: $exportBooks, document: backup, contentType: .json,
                      defaultFilename: "我的藏书备份") { result in
            switch result {
            case .success: backupMessage = "已导出书库备份。"
            case .failure(let error): backupMessage = error.localizedDescription
            }
            backup = nil
        }
        .fileImporter(isPresented: $importBooks, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 20 * 1024 * 1024 else {
                    throw LocalLibraryError.invalid("备份文件最大为 20 MB。")
                }
                let count = try store.importBackup(LibraryBackup.decode(Data(contentsOf: url)))
                backupMessage = count == 0 ? "这份备份没有新的记录。" : "已导入 \(count) 册。"
            } catch { backupMessage = error.localizedDescription }
        }
    }
}

private struct SyncSettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var loginPurpose: LoginView.Purpose?
    @State private var resolveConflict = false

    var body: some View {
        Form {
            if store.signedIn {
                Section("云同步") {
                    Toggle("自动同步", isOn: Binding(
                        get: { !store.syncPaused },
                        set: { store.setSyncPaused(!$0) }
                    ))
                    if let lastSynced = store.lastSynced {
                        LabeledContent("上次同步") { Text(lastSynced, format: .dateTime.month().day().hour().minute()) }
                    }
                    if store.pendingCount > 0 {
                        LabeledContent("待同步", value: "\(store.pendingCount) 项")
                    }
                    if store.needsLogin {
                        Button("重新登录") { loginPurpose = .reauthenticate }
                    } else if store.syncIssue != nil {
                        Button("处理同步冲突") { resolveConflict = true }
                    } else {
                        Button(store.isLoading ? "正在同步" : "立即同步") {
                            Task { await store.syncNow() }
                        }
                        .disabled(store.isLoading || store.storageError != nil)
                    }
                    if let message = store.errorMessage { Text(message).foregroundStyle(.secondary) }
                }
            } else {
                Section {
                    Button("登录并开启云同步") { loginPurpose = .signIn }
                } footer: {
                    Text("登录后可在其他设备恢复藏书。")
                }
            }
        }
        .navigationTitle("同步")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $loginPurpose) { LoginView(purpose: $0) }
        .confirmationDialog("处理同步冲突", isPresented: $resolveConflict) {
            if store.syncIssue == .changed {
                Button("用本机修改覆盖云端", role: .destructive) { store.resolveSyncIssue(keepLocal: true) }
            }
            Button("放弃本机的冲突修改", role: .destructive) { store.resolveSyncIssue(keepLocal: false) }
        } message: {
            Text(store.errorMessage ?? "请选择保留哪一份。")
        }
    }
}

private struct AccountSettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var loginPurpose: LoginView.Purpose?
    @State private var continueUnbinding: LoginView.BindingMethod?
    @State private var selectedUnbinding: LoginView.BindingMethod?
    @State private var confirmUnbinding = false
    @State private var unbinding = false
    @State private var refreshAfterBinding = false
    @State private var identities: AccountIdentities?
    @State private var identityError: String?
    @State private var loadingIdentities = false
    @State private var showDeletionVerification = false
    @State private var deletionVerified = false
    @State private var confirmDelete = false
    @State private var checkingDeletion = false
    @State private var deleting = false
    @State private var accountMessage: String?
    @State private var confirmLogout = false

    var body: some View {
        Form {
            Section("当前账号") {
                if store.signedIn {
                    LabeledContent("账号", value: store.username.hasPrefix("library-") ? "已登录" : store.username)
                    if store.needsLogin {
                        Button("重新登录") {
                            accountMessage = nil
                            loginPurpose = .reauthenticate
                        }
                    }
                } else {
                    LabeledContent("账号", value: "游客")
                    Button("登录") {
                        accountMessage = nil
                        loginPurpose = .signIn
                    }
                }
                if let accountMessage { Text(accountMessage).foregroundStyle(.secondary) }
            }
            if store.signedIn {
                if !store.needsLogin { loginMethods }
                Section {
                    Button("退出账号") {
                        accountMessage = nil
                        if store.pendingCount > 0 { confirmLogout = true }
                        else { store.logout() }
                    }
                } footer: {
                    Text("退出后仍可使用本机书库，账号里的藏书会保留。")
                }
                Section {
                    Button("注销账号", role: .destructive) { Task { await beginDeletion() } }
                    if checkingDeletion || deleting {
                        ProgressView(deleting ? "正在注销账号" : "正在检查账号")
                    }
                } header: {
                    Text("永久注销")
                } footer: {
                    Text("删除账号及云端书库，无法恢复。需要保留藏书时，请先导出备份。")
                }
            }
        }
        .navigationTitle("账号")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(deleting)
        .disabled(checkingDeletion || deleting || unbinding)
        .listSectionSpacing(24)
        .onChange(of: store.username) {
            identities = nil
            identityError = nil
            loadingIdentities = false
        }
        .task(id: store.needsLogin ? "" : store.username) { await loadIdentities() }
        .sheet(item: $loginPurpose, onDismiss: loginDismissed) { purpose in
            LoginView(purpose: purpose) {
                if case .reauthenticateForUnbinding(let method) = purpose {
                    continueUnbinding = method
                } else if purpose.bindingMethod != nil || purpose.boundEmail != nil {
                    refreshAfterBinding = true
                }
            }
        }
        .sheet(isPresented: $showDeletionVerification, onDismiss: {
            if deletionVerified { confirmDelete = true }
            deletionVerified = false
        }) {
            LoginView(purpose: .reauthenticate) { deletionVerified = true }
        }
        .alert("注销账号", isPresented: $confirmDelete) {
            Button("永久注销", role: .destructive) { Task { await deleteAccount() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("云端书库、本机的账号缓存和待同步记录将被删除。游客书库仍保留。如需保留这份书库，请先前往「设置 → 高级」导出。")
        }
        .confirmationDialog("还有未同步的更改", isPresented: $confirmLogout) {
            Button("退出账号", role: .destructive) { store.logout() }
        } message: {
            Text("更改会保留在此账号的本机书库，下次登录后继续同步。")
        }
        .confirmationDialog("解绑登录方式", isPresented: $confirmUnbinding, titleVisibility: .visible,
                            presenting: selectedUnbinding) { method in
            Button("解绑\(method.name)", role: .destructive) { Task { await beginUnbinding(method) } }
                .disabled(!(identities?.canUnbind(method) ?? false))
            Button("取消", role: .cancel) {}
        } message: { method in
            if identities?.canUnbind(method) == true {
                Text("解绑后不能再使用此\(method.name)登录，账号和藏书会保留。" +
                     (method == .email ? "\n" + (identities?.email ?? "") : ""))
            } else {
                Text("这是当前唯一的登录方式。请先绑定另一种方式，再解绑\(method.name)。")
            }
        }
    }

    private var loginMethods: some View {
        Section("登录方式") {
            if let identities {
                loginMethod(.email, symbol: "envelope", value: identities.email)
                if let email = identities.email, let hasPassword = identities.hasEmailPassword {
                    Button(hasPassword ? "重置邮箱密码" : "设置邮箱密码") {
                        loginPurpose = .managePassword(email)
                    }
                }
                loginMethod(.apple, symbol: "apple.logo", value: identities.apple ? "已绑定" : nil)
                if unbinding { ProgressView("正在解绑") }
            } else if let identityError {
                Text(identityError).foregroundStyle(.secondary)
                Button("重新加载登录方式") { Task { await loadIdentities() } }
            } else {
                ProgressView("正在加载登录方式")
            }
        }
    }

    private func loginMethod(_ method: LoginView.BindingMethod, symbol: String, value: String?) -> some View {
        Button {
            if value != nil { selectedUnbinding = method; confirmUnbinding = true }
            else { Task { await beginBinding(method) } }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 22).foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(method.name).foregroundStyle(.primary)
                    if method == .email, let value {
                        Text(value).font(.footnote).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 8)
                Text(value == nil ? "去绑定" : "已绑定")
                    .font(.subheadline).foregroundStyle(value == nil ? Palette.accent : Color.secondary)
                    .fixedSize()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(loadingIdentities)
        .accessibilityIdentifier("account.method.\(method.rawValue)")
        .accessibilityLabel("\(method.name)，\(value == nil ? "去绑定" : "已绑定，管理绑定")")
    }

    private func beginBinding(_ method: LoginView.BindingMethod) async {
        guard !loadingIdentities, loginPurpose == nil else { return }
        accountMessage = nil
        await loadIdentities()
        guard let identities, !method.isBound(in: identities) else { return }
        loginPurpose = .bind(method)
    }

    private func loginDismissed() {
        if let method = continueUnbinding {
            continueUnbinding = nil
            Task { await performUnbinding(method) }
        } else if refreshAfterBinding {
            refreshAfterBinding = false
            Task { await loadIdentities() }
        }
    }

    private func beginUnbinding(_ method: LoginView.BindingMethod) async {
        guard !loadingIdentities, !unbinding, loginPurpose == nil else { return }
        accountMessage = nil
        await loadIdentities()
        guard let identities, method.isBound(in: identities) else { return }
        guard identities.canUnbind(method) else {
            accountMessage = "请先绑定另一种登录方式。"; return
        }
        if identities.recentlyVerified { await performUnbinding(method) }
        else { loginPurpose = .reauthenticateForUnbinding(method) }
    }

    private func performUnbinding(_ method: LoginView.BindingMethod) async {
        guard store.signedIn, !store.needsLogin, !unbinding else { return }
        let username = store.username
        unbinding = true
        defer { unbinding = false }
        do {
            let _: EmptyResponse = try await store.accountRequest("\(method.rawValue)/unbind/", method: "DELETE",
                                                                  body: ["confirm": true], authorized: true)
            guard store.username == username else { return }
            accountMessage = "\(method.name)已解绑。"
            await loadIdentities()
        } catch {
            if store.username == username { accountMessage = error.localizedDescription }
        }
    }

    private func loadIdentities() async {
        let username = store.username
        guard store.signedIn, !store.needsLogin else { return }
        loadingIdentities = true
        identityError = nil
        defer {
            if store.username == username { loadingIdentities = false }
        }
        do {
            let result: AccountIdentities = try await store.accountRequest("identities/", authorized: true)
            guard !Task.isCancelled, store.username == username else { return }
            identities = result
        } catch {
            guard !Task.isCancelled, store.username == username else { return }
            identities = nil
            identityError = error.localizedDescription
        }
    }

    private func beginDeletion() async {
        guard !checkingDeletion, !deleting else { return }
        accountMessage = nil
        if !store.needsLogin {
            checkingDeletion = true
            defer { checkingDeletion = false }
            do {
                let identities: AccountIdentities = try await store.accountRequest("identities/", authorized: true)
                if identities.recentlyVerified {
                    confirmDelete = true
                    return
                }
            } catch APIError.notSignedIn {
                // The current session needs verification.
            } catch {
                accountMessage = error.localizedDescription
                return
            }
        }
        showDeletionVerification = true
    }

    private func deleteAccount() async {
        guard !deleting else { return }
        deleting = true
        accountMessage = nil
        defer { deleting = false }
        do {
            try await store.deleteAccount()
            accountMessage = "账号已注销。"
        } catch {
            accountMessage = error.localizedDescription
        }
    }
}
