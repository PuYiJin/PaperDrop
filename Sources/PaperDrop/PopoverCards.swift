import SwiftUI
import AppKit

// MARK: - Color Helper

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var val: UInt64 = 0
        Scanner(string: s).scanHexInt64(&val)
        let r = Double((val >> 16) & 0xFF) / 255.0
        let g = Double((val >> 8) & 0xFF) / 255.0
        let b = Double(val & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

// MARK: - Signature Top-Left Accent Corner Arc

struct TopLeftAccentCornerArc: Shape {
    var cornerRadius: CGFloat = 20
    var armLength: CGFloat = 18

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r = min(cornerRadius, min(rect.width, rect.height) / 2)
        let arm = max(0, min(armLength, min(rect.width, rect.height) / 2 - r))
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + r + arm))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addArc(
            center: CGPoint(x: rect.minX + r, y: rect.minY + r),
            radius: r,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )
        p.addLine(to: CGPoint(x: rect.minX + r + arm, y: rect.minY))
        return p
    }
}

// MARK: - Airy Apple Frosted Glass Card Container (Lowest Opacity 0.58 + 0.06 Hairline + Top-Left Arc + ZERO Square Shadow Box)

private struct MilkyCardContainer<Content: View>: View {
    var cornerRadius: CGFloat = 20
    var accentColor: Color = Color(white: 0.14)
    @ViewBuilder let content: Content

    var body: some View {
        content
            .background(
                ZStack {
                    VisualEffectBlur(material: .popover, blendingMode: .behindWindow)
                    Color(red: 0.976, green: 0.978, blue: 0.986).opacity(0.58)
                    CardWindowDragView()
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.75), lineWidth: 0.75)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color(red: 0.06, green: 0.09, blue: 0.16, opacity: 0.06), lineWidth: 0.65)
            )
            .overlay(
                TopLeftAccentCornerArc(cornerRadius: cornerRadius, armLength: 18)
                    .stroke(accentColor.opacity(0.86), style: StrokeStyle(lineWidth: 1.65, lineCap: .round))
            )
            .shadow(color: Color(red: 0.06, green: 0.09, blue: 0.16, opacity: 0.05), radius: 2, x: 0, y: 1)
            .shadow(color: Color(red: 0.06, green: 0.09, blue: 0.16, opacity: 0.09), radius: 13, x: 0, y: 6)
            .padding(36)
            .preferredColorScheme(.light)
            .focusEffectDisabled()
    }
}

struct VisualEffectBlur: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blendingMode
        v.state = .active
        v.appearance = NSAppearance(named: .aqua)
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// Native macOS drag surface placed behind interactive SwiftUI buttons/editors:
/// clicking buttons (×, 保存, 润色整理, etc.) fires immediately, while dragging header/blank card area moves the window smoothly.
private struct CardWindowDragView: NSViewRepresentable {
    final class DragNSView: NSView {
        override var isOpaque: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }

    func makeNSView(context: Context) -> DragNSView {
        DragNSView()
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {}
}

struct MilkyToastView: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .light))
            .foregroundStyle(Color(white: 0.15))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .padding(.vertical, 6.5)
            .background(
                Capsule(style: .continuous)
                    .fill(Color(red: 0.980, green: 0.982, blue: 0.988).opacity(0.76))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color(red: 0.06, green: 0.09, blue: 0.16, opacity: 0.06), lineWidth: 0.65)
            )
            .shadow(color: Color.black.opacity(0.08), radius: 8, x: 0, y: 3)
            .padding(14)
            .preferredColorScheme(.light)
    }
}

private struct SubtleCloseButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 10.5, weight: .light))
                .foregroundStyle(Color(white: 0.34))
                .frame(width: 26, height: 26)
                .background(Color.black.opacity(0.055), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }
}

// MARK: - 1. Folder Workspace Card (Subfolders + Pin-to-Ring + Image Thumbnails + Timing C Relocate)

struct NotebookWorkspaceView: View {
    @EnvironmentObject var store: VaultStore
    @State var currentNotebookID: UUID
    @State var selectedSubfolderID: UUID?
    @State var selectedCategoryFilter: String? = nil

    @State private var isEditingMeta = false
    @State private var editName = ""
    @State private var editDesc = ""
    @State private var editSymbol = "doc.text"
    @State private var editColor = "#1D1D1F"

    @State private var showAddSubfolder = false
    @State private var newSubName = ""
    @State private var newSubDesc = ""

    @State private var showInlineAdd = false
    @State private var inlineText = ""
    @State private var inlineImageData: Data? = nil
    @State private var inlineImageExt: String = "png"

    @State private var searchQuery: String = ""
    @FocusState private var isSearchFocused: Bool

    @State private var editingEntry: ClipEntry? = nil

    let onCreateNotebook: () -> Void
    let onClose: () -> Void

    init(notebookID: UUID, initialSubfolderID: UUID?, onCreateNotebook: @escaping () -> Void, onClose: @escaping () -> Void) {
        _currentNotebookID = State(initialValue: notebookID)
        _selectedSubfolderID = State(initialValue: initialSubfolderID)
        self.onCreateNotebook = onCreateNotebook
        self.onClose = onClose
    }

    private var notebook: Notebook? {
        store.notebook(for: currentNotebookID) ?? store.notebooks.first
    }

    private var activeSubfolder: Subfolder? {
        guard let nb = notebook, let subID = selectedSubfolderID else { return nil }
        return nb.subfolders.first { $0.id == subID }
    }

    var body: some View {
        let accent = activeSubfolder.map { Color(hex: $0.colorHex) }
            ?? notebook.map { Color(hex: $0.colorHex) }
            ?? Color(white: 0.14)

        MilkyCardContainer(cornerRadius: 22, accentColor: accent) {
            if let nb = notebook {
                VStack(alignment: .leading, spacing: 10) {
                    // Minimal Folder Tabs (All folders — pinned & unpinned) + Close
                    HStack(spacing: 6) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(store.notebooks) { item in
                                    let active = item.id == nb.id
                                    Button {
                                        currentNotebookID = item.id
                                        selectedSubfolderID = nil
                                        selectedCategoryFilter = nil
                                        searchQuery = ""
                                        isEditingMeta = false
                                        showAddSubfolder = false
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: item.sfSymbol)
                                                .font(.system(size: 10.5, weight: .light))
                                                .foregroundStyle(active ? .white : Color(hex: item.colorHex))
                                            Text(item.name)
                                                .font(.system(size: 11, weight: active ? .regular : .light))
                                            if item.isPinnedToRing {
                                                Circle()
                                                    .fill(active ? Color.white.opacity(0.75) : Color(hex: item.colorHex).opacity(0.6))
                                                    .frame(width: 4, height: 4)
                                            }
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4.5)
                                        .foregroundStyle(active ? .white : Color(white: 0.24))
                                        .background(active ? Color(white: 0.16) : Color.white.opacity(0.45), in: Capsule())
                                        .overlay(
                                            Capsule()
                                                .strokeBorder(Color.black.opacity(active ? 0 : 0.05), lineWidth: 0.5)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .focusEffectDisabled()
                                }

                                Button(action: onCreateNotebook) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 10, weight: .light))
                                        .foregroundStyle(Color(white: 0.35))
                                        .frame(width: 22, height: 22)
                                        .background(Color.white.opacity(0.45), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .focusEffectDisabled()
                            }
                        }

                        SubtleCloseButton(action: onClose)
                    }

                    // Header / Inline Meta Editor
                    if isEditingMeta {
                        metaEditorBlock(nb)
                    } else {
                        headerBlock(nb)
                    }

                    // Subfolder Strip + Right-Aligned Compact Expandable Search Capsule (Zero Extra Row — Option B)
                    HStack(spacing: 6) {
                        subfolderStrip(nb)
                        compactInlineSearchCapsule
                    }

                    // Inline Create Subfolder Mini-Row
                    if showAddSubfolder {
                        HStack(spacing: 6) {
                            TextField("子文件夹名称", text: $newSubName)
                                .textFieldStyle(.plain)
                                .font(.system(size: 11.5, weight: .light))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Color.white.opacity(0.48), in: RoundedRectangle(cornerRadius: 8))
                                .frame(width: 120)

                            TextField("描述", text: $newSubDesc)
                                .textFieldStyle(.plain)
                                .font(.system(size: 11.5, weight: .light))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Color.white.opacity(0.48), in: RoundedRectangle(cornerRadius: 8))

                            Button("添加") {
                                if let created = store.addSubfolder(to: nb.id, name: newSubName, description: newSubDesc, colorHex: nb.colorHex) {
                                    selectedSubfolderID = created.id
                                    selectedCategoryFilter = nil
                                }
                                newSubName = ""
                                newSubDesc = ""
                                showAddSubfolder = false
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4.5)
                            .background(Color(white: newSubName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.65 : 0.16), in: Capsule())
                            .disabled(newSubName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .focusEffectDisabled()

                            Button {
                                showAddSubfolder = false
                                newSubName = ""
                                newSubDesc = ""
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9.5, weight: .light))
                                    .foregroundStyle(Color(white: 0.45))
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                        }
                        .padding(7)
                        .background(Color.white.opacity(0.30), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }

                    // Inline Quick Add (Text + Paste Image)
                    if showInlineAdd {
                        VStack(alignment: .leading, spacing: 7) {
                            if let data = inlineImageData, let nsImg = NSImage(data: data) {
                                HStack(spacing: 8) {
                                    Image(nsImage: nsImg)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 46, height: 34)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    Spacer()
                                    Button {
                                        inlineImageData = nil
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 13))
                                            .foregroundStyle(Color(white: 0.55))
                                    }
                                    .buttonStyle(.plain)
                                    .focusEffectDisabled()
                                }
                            }
                            TextEditor(text: $inlineText)
                                .font(.system(size: 12, weight: .light))
                                .frame(height: 60)
                                .scrollContentBackground(.hidden)
                                .padding(8)
                                .background(Color.white.opacity(0.42), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.black.opacity(0.06), lineWidth: 0.6))
                            HStack {
                                Button("粘贴") {
                                    if let img = ImageOCRService.extractImage(from: .general) {
                                        inlineImageData = img.data
                                        inlineImageExt = img.ext
                                    }
                                    if let clip = NSPasteboard.general.string(forType: .string), !clip.isEmpty {
                                        inlineText = inlineText.isEmpty ? clip : inlineText + "\n" + clip
                                    }
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: .light))
                                .foregroundStyle(Color(white: 0.35))
                                .focusEffectDisabled()

                                Spacer()

                                Button("取消") {
                                    showInlineAdd = false
                                    inlineText = ""
                                    inlineImageData = nil
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: .light))
                                .foregroundStyle(Color(white: 0.45))
                                .focusEffectDisabled()

                                Button("保存") {
                                    let payload = IncomingDropPayload(
                                        text: inlineText,
                                        imageData: inlineImageData,
                                        imageExtension: inlineImageExt
                                    )
                                    guard !payload.isEmpty else { return }
                                    store.addClip(payload: payload, to: nb.id, subfolderID: selectedSubfolderID, sourceHint: "")
                                    inlineText = ""
                                    inlineImageData = nil
                                    showInlineAdd = false
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 4)
                                .background(Color(white: 0.16), in: Capsule())
                                .focusEffectDisabled()
                            }
                        }
                        .padding(9)
                        .background(Color.white.opacity(0.28), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }

                    // Category Filter Pills (shown when not actively searching)
                    let trimmedSearch = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                    let isSearching = !trimmedSearch.isEmpty
                    let groups = store.groupedEntries(in: nb.id, subfolderID: selectedSubfolderID)
                    let currentCount = store.entryCount(in: nb.id, subfolderID: selectedSubfolderID, includeAllSubfolders: false)
                    if !isSearching && groups.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                categoryPill(title: "全部", count: currentCount, active: selectedCategoryFilter == nil) {
                                    selectedCategoryFilter = nil
                                }
                                ForEach(groups) { g in
                                    categoryPill(title: g.name, count: g.entries.count, active: selectedCategoryFilter == g.name) {
                                        selectedCategoryFilter = (selectedCategoryFilter == g.name) ? nil : g.name
                                    }
                                }
                            }
                        }
                    }

                    // Main Stack: Search Results (Newest -> Oldest, auto-scrolled to top) OR Categorized Groups
                    if isSearching {
                        let matches = searchMatches(in: nb, query: trimmedSearch)
                        if matches.isEmpty {
                            Spacer()
                            VStack(spacing: 6) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 22, weight: .ultraLight))
                                    .foregroundStyle(Color(white: 0.50))
                                Text("未找到匹配笔记")
                                    .font(.system(size: 12, weight: .light))
                                    .foregroundStyle(Color(white: 0.48))
                            }
                            .frame(maxWidth: .infinity)
                            Spacer()
                        } else {
                            ScrollViewReader { proxy in
                                ScrollView(showsIndicators: false) {
                                    LazyVStack(alignment: .leading, spacing: 9) {
                                        HStack(spacing: 6) {
                                            Text("匹配结果")
                                                .font(.system(size: 12, weight: .regular))
                                                .foregroundStyle(Color(white: 0.16))
                                            Text("\(matches.count)")
                                                .font(.system(size: 10, weight: .light, design: .rounded))
                                                .foregroundStyle(Color(white: 0.46))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1.5)
                                                .background(Color.black.opacity(0.045), in: Capsule())
                                            Spacer()
                                            Text("最新优先")
                                                .font(.system(size: 10, weight: .light))
                                                .foregroundStyle(Color(white: 0.48))
                                        }
                                        .id("workspace-top-anchor")

                                        ForEach(Array(matches.enumerated()), id: \.element.id) { idx, entry in
                                            let subName = selectedSubfolderID == nil
                                                ? store.subfolder(for: entry.subfolderID, in: nb)?.name
                                                : nil
                                            entryCard(
                                                number: idx + 1,
                                                entry: entry,
                                                accent: accent,
                                                categoryBadge: entry.category,
                                                subfolderBadge: subName,
                                                timestampLabel: formatTimestamp(entry.createdAt)
                                            )
                                        }
                                    }
                                    .padding(.vertical, 2)
                                }
                                .onChange(of: searchQuery) { _, _ in
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        proxy.scrollTo("workspace-top-anchor", anchor: .top)
                                    }
                                }
                                .onChange(of: matches.map(\.id)) { _, _ in
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        proxy.scrollTo("workspace-top-anchor", anchor: .top)
                                    }
                                }
                            }
                        }
                    } else {
                        let visibleGroups = selectedCategoryFilter == nil ? groups : groups.filter { $0.name == selectedCategoryFilter }
                        if visibleGroups.isEmpty {
                            Spacer()
                            VStack(spacing: 6) {
                                Image(systemName: nb.sfSymbol)
                                    .font(.system(size: 24, weight: .ultraLight))
                                    .foregroundStyle(accent.opacity(0.45))
                                Text("暂无内容")
                                    .font(.system(size: 12, weight: .light))
                                    .foregroundStyle(Color(white: 0.48))
                            }
                            .frame(maxWidth: .infinity)
                            Spacer()
                        } else {
                            ScrollView(showsIndicators: false) {
                                LazyVStack(alignment: .leading, spacing: 14) {
                                    ForEach(visibleGroups) { group in
                                        VStack(alignment: .leading, spacing: 8) {
                                            HStack(spacing: 6) {
                                                Text(group.name)
                                                    .font(.system(size: 12.5, weight: .regular))
                                                    .foregroundStyle(Color(white: 0.16))
                                                Text("\(group.entries.count)")
                                                    .font(.system(size: 10, weight: .light, design: .rounded))
                                                    .foregroundStyle(Color(white: 0.46))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 1.5)
                                                    .background(Color.black.opacity(0.045), in: Capsule())
                                                Spacer()
                                            }

                                            ForEach(Array(group.entries.enumerated()), id: \.element.id) { idx, entry in
                                                entryCard(number: idx + 1, entry: entry, accent: accent)
                                            }
                                        }
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }

                    // Airy Bottom Control Row
                    HStack(spacing: 10) {
                        Button {
                            store.openMarkdownInDefaultApp(for: nb, subfolderID: selectedSubfolderID)
                        } label: {
                            Image(systemName: "doc.plaintext")
                                .font(.system(size: 12, weight: .light))
                                .foregroundStyle(Color(white: 0.42))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .help("打开 .md")

                        // Timing C: Open in Finder OR Relocate folder directory
                        Menu {
                            Button("在 Finder 打开") {
                                store.openFolderInFinder(for: nb, subfolderID: selectedSubfolderID)
                            }
                            Button("更改本地保存位置…") {
                                let panel = NSOpenPanel()
                                panel.title = "选择「\(nb.name)」的新保存位置"
                                panel.prompt = "移至此处"
                                panel.canChooseFiles = false
                                panel.canChooseDirectories = true
                                panel.canCreateDirectories = true
                                panel.directoryURL = store.folderDirectoryURL(for: nb).deletingLastPathComponent()
                                if panel.runModal() == .OK, let parent = panel.url {
                                    store.relocateNotebook(id: nb.id, toParent: parent)
                                }
                            }
                        } label: {
                            Image(systemName: "folder")
                                .font(.system(size: 12, weight: .light))
                                .foregroundStyle(Color(white: 0.42))
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .focusEffectDisabled()

                        Spacer()

                        Menu {
                            ForEach(AIProvider.allCases) { p in
                                Button {
                                    store.settings.activeProvider = p
                                    store.saveSettings()
                                } label: {
                                    HStack {
                                        Text("\(p.displayName) · \(store.settings.config(for: p).model)")
                                        if store.settings.activeProvider == p {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: store.settings.activeProvider.sfSymbol)
                                    .font(.system(size: 10, weight: .light))
                                Text(store.settings.activeProvider.displayName)
                                    .font(.system(size: 11, weight: .light))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8, weight: .light))
                            }
                            .foregroundStyle(Color(white: 0.30))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.45), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.black.opacity(0.05), lineWidth: 0.5))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .focusEffectDisabled()

                        Button {
                            showInlineAdd.toggle()
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 11.5, weight: .light))
                                .foregroundStyle(Color(white: 0.25))
                                .frame(width: 24, height: 24)
                                .background(Color.white.opacity(0.45), in: Circle())
                                .overlay(Circle().strokeBorder(Color.black.opacity(0.05), lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()

                        Button {
                            Task { await store.organizeNotebookWithAI(notebookID: nb.id, subfolderID: selectedSubfolderID) }
                        } label: {
                            HStack(spacing: 4) {
                                if store.organizingNotebookID == nb.id {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 10.5, weight: .light))
                                }
                                Text("整理")
                                    .font(.system(size: 11, weight: .regular))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(Color(white: 0.16), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .disabled(store.isAIWorking || currentCount == 0)
                    }
                    .padding(.top, 2)
                }
                .padding(18)
                .sheet(item: $editingEntry) { item in
                    EntryEditSheet(entry: item)
                        .environmentObject(store)
                }
                .onChange(of: store.notebooks) { _, newList in
                    if newList.isEmpty {
                        onClose()
                    } else if !newList.contains(where: { $0.id == currentNotebookID }) {
                        currentNotebookID = newList.first!.id
                        selectedSubfolderID = nil
                        selectedCategoryFilter = nil
                    } else if let subID = selectedSubfolderID,
                              let cur = newList.first(where: { $0.id == currentNotebookID }),
                              !cur.subfolders.contains(where: { $0.id == subID }) {
                        selectedSubfolderID = nil
                        selectedCategoryFilter = nil
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func headerBlock(_ nb: Notebook) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 7) {
                Image(systemName: nb.sfSymbol)
                    .font(.system(size: 15, weight: .light))
                    .foregroundStyle(Color(hex: nb.colorHex))
                Text(nb.name)
                    .font(.system(size: 16, weight: .light))
                    .foregroundStyle(Color(white: 0.10))
                if let sub = activeSubfolder {
                    Text("/ \(sub.name)")
                        .font(.system(size: 13.5, weight: .light))
                        .foregroundStyle(Color(white: 0.45))
                }
                Spacer()

                // Pin-to-Outer-Ring control (caps at 5 pinned folders; offers 1-click swap when full)
                pinControl(for: nb)

                Button {
                    editName = nb.name
                    editDesc = nb.description
                    editSymbol = nb.sfSymbol
                    editColor = nb.colorHex
                    isEditingMeta = true
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .light))
                        .foregroundStyle(Color(white: 0.45))
                        .padding(4)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
            let shownDesc = activeSubfolder.flatMap { $0.description.isEmpty ? nil : $0.description } ?? nb.description
            if !shownDesc.isEmpty {
                Text(shownDesc)
                    .font(.system(size: 11.5, weight: .light))
                    .foregroundStyle(Color(white: 0.46))
            }
            if selectedSubfolderID == nil && !nb.overview.isEmpty {
                Text(nb.overview)
                    .font(.system(size: 11, weight: .light))
                    .foregroundStyle(Color(white: 0.34))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.38), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private func pinControl(for nb: Notebook) -> some View {
        if nb.isPinnedToRing {
            Button {
                store.setPinned(false, for: nb.id)
            } label: {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10.5, weight: .light))
                    .foregroundStyle(Color(hex: nb.colorHex))
                    .padding(4)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help("已常驻外圈")
        } else if store.hasFreePinSlot {
            Button {
                store.setPinned(true, for: nb.id)
            } label: {
                Image(systemName: "pin")
                    .font(.system(size: 10.5, weight: .light))
                    .foregroundStyle(Color(white: 0.50))
                    .padding(4)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help("常驻外圈")
        } else {
            // 5 pinned slots full -> 1-click swap menu
            Menu {
                ForEach(store.pinnedNotebooks) { existing in
                    Button("替换「\(existing.name)」") {
                        store.setPinned(true, for: nb.id, replacing: existing.id)
                    }
                }
            } label: {
                Image(systemName: "pin")
                    .font(.system(size: 10.5, weight: .light))
                    .foregroundStyle(Color(white: 0.50))
                    .padding(4)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .focusEffectDisabled()
            .help("替换外圈常驻位")
        }
    }

    private var isSearchExpanded: Bool {
        isSearchFocused || !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @ViewBuilder
    private var compactInlineSearchCapsule: some View {
        HStack(spacing: 4.5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 9.5, weight: .light))
                .foregroundStyle(isSearchExpanded ? Color(white: 0.25) : Color(white: 0.46))

            TextField("搜索", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 10.5, weight: .light))
                .foregroundStyle(Color(white: 0.14))
                .tint(Color(white: 0.24))
                .focused($isSearchFocused)

            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color(white: 0.52))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
        }
        .padding(.horizontal, 7.5)
        .padding(.vertical, 3.5)
        .frame(width: isSearchExpanded ? 134 : 78)
        .background(Color.white.opacity(isSearchExpanded ? 0.72 : 0.38), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.black.opacity(isSearchExpanded ? 0.14 : 0.05), lineWidth: 0.55)
        )
        .animation(.spring(response: 0.24, dampingFraction: 0.82), value: isSearchExpanded)
        .background(
            Button("") { isSearchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .frame(width: 0, height: 0)
        )
    }

    @ViewBuilder
    private func subfolderStrip(_ nb: Notebook) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                let rootActive = (selectedSubfolderID == nil)
                Button {
                    selectedSubfolderID = nil
                    selectedCategoryFilter = nil
                } label: {
                    HStack(spacing: 4) {
                        Text("主目录")
                            .font(.system(size: 10.5, weight: rootActive ? .regular : .light))
                        Text("\(store.entryCount(in: nb.id, subfolderID: nil, includeAllSubfolders: false))")
                            .font(.system(size: 9.5, weight: .light, design: .rounded))
                            .opacity(0.65)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .foregroundStyle(rootActive ? Color(white: 0.10) : Color(white: 0.42))
                    .background(rootActive ? Color.white.opacity(0.75) : Color.white.opacity(0.32), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.black.opacity(rootActive ? 0.10 : 0.04), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()

                ForEach(nb.subfolders) { sub in
                    let active = (selectedSubfolderID == sub.id)
                    Button {
                        selectedSubfolderID = sub.id
                        selectedCategoryFilter = nil
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "folder")
                                .font(.system(size: 9.5, weight: .light))
                                .foregroundStyle(Color(hex: sub.colorHex))
                            Text(sub.name)
                                .font(.system(size: 10.5, weight: active ? .regular : .light))
                            Text("\(store.entryCount(in: nb.id, subfolderID: sub.id, includeAllSubfolders: false))")
                                .font(.system(size: 9.5, weight: .light, design: .rounded))
                                .opacity(0.65)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .foregroundStyle(active ? Color(white: 0.10) : Color(white: 0.42))
                        .background(active ? Color.white.opacity(0.75) : Color.white.opacity(0.32), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.black.opacity(active ? 0.10 : 0.04), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .contextMenu {
                        Button("在 Finder 打开") {
                            store.openFolderInFinder(for: nb, subfolderID: sub.id)
                        }
                        Button("删除子文件夹", role: .destructive) {
                            if selectedSubfolderID == sub.id { selectedSubfolderID = nil }
                            store.deleteSubfolder(id: sub.id, in: nb.id)
                        }
                    }
                }

                Button {
                    showAddSubfolder.toggle()
                } label: {
                    HStack(spacing: 2.5) {
                        Image(systemName: "plus")
                            .font(.system(size: 9.5, weight: .light))
                        Text("子文件夹")
                            .font(.system(size: 10, weight: .light))
                    }
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 3.5)
                    .foregroundStyle(Color(white: 0.38))
                    .background(Color.white.opacity(0.36), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.black.opacity(0.05), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
            .padding(.trailing, 10)
        }
        .mask(
            HStack(spacing: 0) {
                Color.black
                LinearGradient(
                    colors: [Color.black, Color.clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: 12)
            }
        )
    }

    @ViewBuilder
    private func metaEditorBlock(_ nb: Notebook) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("名称", text: $editName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5, weight: .light))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))

                // Allow deleting down to 0 folders cleanly
                Button(role: .destructive) {
                    store.deleteNotebook(id: nb.id)
                    if let next = store.notebooks.first {
                        currentNotebookID = next.id
                        selectedSubfolderID = nil
                        isEditingMeta = false
                    } else {
                        onClose()
                    }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5, weight: .light))
                        .foregroundStyle(Color.red.opacity(0.75))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
            TextField("描述", text: $editDesc)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, weight: .light))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))

            iconAndColorPicker(selectedSymbol: $editSymbol, selectedColor: $editColor)

            HStack {
                Spacer()
                Button("取消") { isEditingMeta = false }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .light))
                    .foregroundStyle(Color(white: 0.45))
                    .focusEffectDisabled()
                Button("保存") {
                    var updated = nb
                    updated.name = editName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nb.name : editName.trimmingCharacters(in: .whitespacesAndNewlines)
                    updated.description = editDesc.trimmingCharacters(in: .whitespacesAndNewlines)
                    updated.sfSymbol = editSymbol
                    updated.colorHex = editColor
                    store.updateNotebook(updated)
                    isEditingMeta = false
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .padding(.vertical, 4)
                .background(Color(white: 0.16), in: Capsule())
                .focusEffectDisabled()
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.32), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func categoryPill(title: String, count: Int, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 10.5, weight: active ? .regular : .light))
                Text("\(count)")
                    .font(.system(size: 9.5, weight: .light, design: .rounded))
                    .opacity(0.65)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .foregroundStyle(active ? Color(white: 0.10) : Color(white: 0.42))
            .background(active ? Color.white.opacity(0.75) : Color.white.opacity(0.32), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.black.opacity(active ? 0.10 : 0.04), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

    private func searchMatches(in nb: Notebook, query: String) -> [ClipEntry] {
        let terms = query
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard !terms.isEmpty else { return [] }

        // In folder root, search across the folder + all its subfolders; inside a subfolder, search within that subfolder
        let candidates = store.entries.filter { entry in
            guard entry.notebookID == nb.id else { return false }
            if let subID = selectedSubfolderID {
                return entry.subfolderID == subID
            }
            return true
        }

        return candidates
            .filter { entry in
                let subName = store.subfolder(for: entry.subfolderID, in: nb)?.name ?? ""
                let haystack = [
                    entry.rawText,
                    entry.ocrText ?? "",
                    entry.category,
                    entry.keywords.joined(separator: " "),
                    subName
                ]
                .joined(separator: " ")
                .lowercased()
                return terms.allSatisfy { haystack.contains($0) }
            }
            .sorted { $0.createdAt > $1.createdAt } // Newest first!
    }

    private func formatTimestamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: date)
    }

    @ViewBuilder
    private func entryCard(
        number: Int,
        entry: ClipEntry,
        accent: Color,
        categoryBadge: String? = nil,
        subfolderBadge: String? = nil,
        timestampLabel: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 6) {
                Text("\(number)")
                    .font(.system(size: 10, weight: .regular, design: .rounded))
                    .foregroundStyle(Color(white: 0.25))
                    .frame(width: 17, height: 17)
                    .background(Color.black.opacity(0.055), in: Circle())

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        if let sub = subfolderBadge, !sub.isEmpty {
                            Text("/ \(sub)")
                                .font(.system(size: 9.5, weight: .light))
                                .foregroundStyle(Color(white: 0.36))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.05), in: Capsule())
                        }
                        if let cat = categoryBadge, !cat.isEmpty {
                            Text(cat)
                                .font(.system(size: 9.5, weight: .regular))
                                .foregroundStyle(Color(white: 0.24))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.06), in: Capsule())
                        }
                        ForEach(entry.keywords, id: \.self) { kw in
                            Text(kw)
                                .font(.system(size: 10, weight: .light))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(accent.opacity(0.08), in: Capsule())
                        }
                    }
                }

                Spacer()

                if let ts = timestampLabel {
                    Text(ts)
                        .font(.system(size: 9.5, weight: .light, design: .monospaced))
                        .foregroundStyle(Color(white: 0.48))
                }

                Button {
                    NSPasteboard.general.clearContents()
                    if !entry.rawText.isEmpty {
                        NSPasteboard.general.setString(entry.rawText, forType: .string)
                    } else if let url = store.imageFileURL(for: entry), let img = NSImage(contentsOf: url) {
                        NSPasteboard.general.writeObjects([img])
                    }
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 10.5, weight: .light))
                        .foregroundStyle(Color(white: 0.50))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()

                Button {
                    editingEntry = entry
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 10.5, weight: .light))
                        .foregroundStyle(Color(white: 0.50))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()

                Button {
                    store.deleteEntry(id: entry.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10.5, weight: .light))
                        .foregroundStyle(Color(white: 0.55))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }

            // Original Full-Res Image Preview Thumbnail (Click to open original file)
            if let imgURL = store.imageFileURL(for: entry),
               let nsImg = NSImage(contentsOf: imgURL) {
                Button {
                    NSWorkspace.shared.open(imgURL)
                } label: {
                    Image(nsImage: nsImg)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 148, alignment: .leading)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.black.opacity(0.06), lineWidth: 0.5)
                        )
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }

            // Strictly Preserved Verbatim Original Text
            if !entry.rawText.isEmpty {
                Text(entry.rawText)
                    .font(.system(size: 12.2, weight: .light))
                    .foregroundStyle(Color(white: 0.14))
                    .lineSpacing(3.6)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(11)
        .background(Color.white.opacity(0.46), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color(red: 0.06, green: 0.09, blue: 0.16, opacity: 0.055), lineWidth: 0.6)
        )
        .overlay(
            TopLeftAccentCornerArc(cornerRadius: 13, armLength: 10)
                .stroke(accent.opacity(0.65), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
        )
    }
}

// MARK: - 2. Compact「新建文件夹」Mini Glass Card (Name + Description + Icon/Color + Timing B Local Path + Pin Slot)

struct CreateNotebookCardView: View {
    @EnvironmentObject var store: VaultStore
    @State var name: String = ""
    @State var description: String = ""
    @State var sfSymbol: String = "doc.text"
    @State var colorHex: String = "#1D1D1F"
    @State var customParentURL: URL? = nil
    @State var pinToRing: Bool = true
    @State var replacePinnedID: UUID? = nil

    let initialPayload: IncomingDropPayload?
    let onCreated: (Notebook) -> Void
    let onClose: () -> Void

    init(initialPayload: IncomingDropPayload?, onCreated: @escaping (Notebook) -> Void, onClose: @escaping () -> Void) {
        self.initialPayload = initialPayload
        self.onCreated = onCreated
        self.onClose = onClose
    }

    var body: some View {
        MilkyCardContainer(cornerRadius: 20, accentColor: Color(hex: colorHex)) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: sfSymbol)
                        .font(.system(size: 13, weight: .light))
                        .foregroundStyle(Color(hex: colorHex))
                    Text("新建文件夹")
                        .font(.system(size: 13.5, weight: .light))
                        .foregroundStyle(Color(white: 0.12))
                    Spacer()
                    SubtleCloseButton(action: onClose)
                }

                // 1 line Folder Name
                TextField("文件夹名称", text: $name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5, weight: .light))
                    .foregroundStyle(Color(white: 0.12))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.black.opacity(0.06), lineWidth: 0.6))

                // 1 merged Description box
                ZStack(alignment: .topLeading) {
                    if description.isEmpty {
                        Text("描述")
                            .font(.system(size: 12, weight: .light))
                            .foregroundStyle(Color(white: 0.56))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                    }
                    TextEditor(text: $description)
                        .font(.system(size: 12, weight: .light))
                        .foregroundStyle(Color(white: 0.16))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                }
                .frame(height: 54)
                .background(Color.white.opacity(0.42), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.black.opacity(0.06), lineWidth: 0.6))

                // Compact Icon + Color Swatch Picker
                iconAndColorPicker(selectedSymbol: $sfSymbol, selectedColor: $colorHex)

                // Timing B: Compact Local Save Path Row (defaults to vaultPath; click 位置… for custom path)
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                        .font(.system(size: 10.5, weight: .light))
                        .foregroundStyle(Color(white: 0.45))
                    Text(store.abbreviatedPath(customParentURL?.path ?? store.settings.vaultPath))
                        .font(.system(size: 10.5, weight: .light, design: .monospaced))
                        .foregroundStyle(Color(white: 0.42))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("位置…") {
                        let panel = NSOpenPanel()
                        panel.title = "选择本地存储位置"
                        panel.prompt = "选择"
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        panel.canCreateDirectories = true
                        panel.directoryURL = customParentURL ?? store.vaultURL
                        if panel.runModal() == .OK, let chosen = panel.url {
                            customParentURL = chosen
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .light))
                    .foregroundStyle(Color(white: 0.25))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.50), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.black.opacity(0.06), lineWidth: 0.5))
                    .focusEffectDisabled()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.32), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                // Only shown when all 5 outer-ring pin slots are occupied
                if !store.hasFreePinSlot {
                    HStack(spacing: 8) {
                        Toggle("常驻外圈", isOn: $pinToRing)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 11, weight: .light))
                            .foregroundStyle(Color(white: 0.28))

                        if pinToRing {
                            Spacer()
                            Menu {
                                ForEach(store.pinnedNotebooks) { existing in
                                    Button("替换「\(existing.name)」") {
                                        replacePinnedID = existing.id
                                    }
                                }
                            } label: {
                                let targetName = store.pinnedNotebooks.first { $0.id == replacePinnedID }?.name
                                    ?? store.pinnedNotebooks.last?.name ?? ""
                                HStack(spacing: 3) {
                                    Text("替换：\(targetName)")
                                        .font(.system(size: 10.5, weight: .light))
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 8, weight: .light))
                                }
                                .foregroundStyle(Color(white: 0.30))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.white.opacity(0.48), in: Capsule())
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                            .focusEffectDisabled()
                        }
                    }
                }

                // Compact Dropped Payload Preview (if launched by dropping image onto `+` or empty ring)
                if let imgData = initialPayload?.imageData, let nsImg = NSImage(data: imgData) {
                    HStack(spacing: 8) {
                        Image(nsImage: nsImg)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 44, height: 32)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        Text("已附带图片")
                            .font(.system(size: 11, weight: .light))
                            .foregroundStyle(Color(white: 0.42))
                        Spacer()
                    }
                }

                HStack {
                    Spacer()
                    Button("取消", action: onClose)
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .light))
                        .foregroundStyle(Color(white: 0.45))
                        .padding(.horizontal, 8)
                        .focusEffectDisabled()

                    Button("创建") {
                        let nb = store.createNotebook(
                            name: name,
                            description: description,
                            sfSymbol: sfSymbol,
                            colorHex: colorHex,
                            customParentDirectory: customParentURL,
                            pinToRing: store.hasFreePinSlot ? true : pinToRing,
                            replacePinnedID: replacePinnedID,
                            initialPayload: initialPayload
                        )
                        onCreated(nb)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 5.5)
                    .background(
                        Color(white: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.65 : 0.16),
                        in: Capsule()
                    )
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .focusEffectDisabled()
                }
            }
            .padding(16)
        }
        .onAppear {
            pinToRing = store.hasFreePinSlot
            replacePinnedID = store.pinnedNotebooks.last?.id
        }
    }
}

// Shared compact Icon + Color Picker
@ViewBuilder
private func iconAndColorPicker(selectedSymbol: Binding<String>, selectedColor: Binding<String>) -> some View {
    VStack(alignment: .leading, spacing: 7) {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(Notebook.availableSymbols, id: \.self) { sym in
                    let active = selectedSymbol.wrappedValue == sym
                    Button {
                        selectedSymbol.wrappedValue = sym
                    } label: {
                        Image(systemName: sym)
                            .font(.system(size: 12.5, weight: .light))
                            .frame(width: 26, height: 26)
                            .foregroundStyle(active ? .white : Color(hex: selectedColor.wrappedValue))
                            .background(active ? Color(hex: selectedColor.wrappedValue) : Color.white.opacity(0.45), in: Circle())
                            .overlay(Circle().strokeBorder(Color.black.opacity(active ? 0 : 0.05), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
            }
        }

        HStack(spacing: 7) {
            ForEach(Notebook.availableColors, id: \.self) { hex in
                let active = selectedColor.wrappedValue == hex
                Button {
                    selectedColor.wrappedValue = hex
                } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 14, height: 14)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white, lineWidth: active ? 2 : 0)
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(Color(hex: hex).opacity(active ? 0.8 : 0), lineWidth: 1)
                                .padding(-2)
                        )
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
            Spacer()
        }
        .padding(.leading, 2)
    }
}

// MARK: - 3. Compact「点击小笔速记」Mini Glass Card (Supports Text + Image + AI Auto-Route)

struct QuickCaptureCardView: View {
    @EnvironmentObject var store: VaultStore
    @State var text: String
    @State var imageData: Data?
    @State var imageExt: String
    @State var selectedNotebookID: UUID? // nil => AI Auto-Route when folders exist
    @State private var isPolishing: Bool = false
    @State private var rawBackupBeforePolish: String? = nil
    @State private var polishError: String? = nil
    let onOpenNotebook: (UUID) -> Void
    let onCreateNotebook: (IncomingDropPayload) -> Void
    let onClose: () -> Void

    init(
        initialText: String,
        initialImageData: Data? = nil,
        initialImageExt: String = "png",
        initialNotebookID: UUID?,
        onOpenNotebook: @escaping (UUID) -> Void,
        onCreateNotebook: @escaping (IncomingDropPayload) -> Void,
        onClose: @escaping () -> Void
    ) {
        _text = State(initialValue: initialText)
        _imageData = State(initialValue: initialImageData)
        _imageExt = State(initialValue: initialImageExt)
        _selectedNotebookID = State(initialValue: initialNotebookID)
        self.onOpenNotebook = onOpenNotebook
        self.onCreateNotebook = onCreateNotebook
        self.onClose = onClose
    }

    private var activeNotebook: Notebook? {
        guard let id = selectedNotebookID else { return nil }
        return store.notebooks.first { $0.id == id }
    }

    private var hasContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || imageData != nil
    }

    var body: some View {
        let accent = activeNotebook.map { Color(hex: $0.colorHex) } ?? Color(white: 0.14)
        MilkyCardContainer(cornerRadius: 20, accentColor: accent) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "pencil")
                        .font(.system(size: 12.5, weight: .light))
                        .foregroundStyle(Color(white: 0.22))
                    Text("速记")
                        .font(.system(size: 13.5, weight: .light))
                        .foregroundStyle(Color(white: 0.14))
                    Spacer()

                    Button {
                        if let img = ImageOCRService.extractImage(from: .general) {
                            imageData = img.data
                            imageExt = img.ext
                        }
                        if let clip = NSPasteboard.general.string(forType: .string), !clip.isEmpty {
                            text = text.isEmpty ? clip : text + "\n" + clip
                        }
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: "doc.on.clipboard")
                                .font(.system(size: 10.5, weight: .light))
                            Text("粘贴")
                                .font(.system(size: 11, weight: .light))
                        }
                        .foregroundStyle(Color(white: 0.32))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.45), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.black.opacity(0.05), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()

                    SubtleCloseButton(action: onClose)
                }

                // Compact Destination Selector Pills (AI Auto + All Folders)
                if !store.notebooks.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            let autoActive = (selectedNotebookID == nil)
                            Button {
                                selectedNotebookID = nil
                            } label: {
                                HStack(spacing: 3.5) {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 10, weight: .light))
                                    Text("AI 自动")
                                        .font(.system(size: 11, weight: autoActive ? .regular : .light))
                                }
                                .padding(.horizontal, 8.5)
                                .padding(.vertical, 4)
                                .foregroundStyle(autoActive ? .white : Color(white: 0.24))
                                .background(autoActive ? Color(white: 0.16) : Color.white.opacity(0.45), in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.black.opacity(autoActive ? 0 : 0.05), lineWidth: 0.5))
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()

                            ForEach(store.notebooks) { nb in
                                let active = (selectedNotebookID == nb.id)
                                Button {
                                    selectedNotebookID = nb.id
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: nb.sfSymbol)
                                            .font(.system(size: 10, weight: .light))
                                            .foregroundStyle(active ? .white : Color(hex: nb.colorHex))
                                        Text(nb.name)
                                            .font(.system(size: 11, weight: active ? .regular : .light))
                                    }
                                    .padding(.horizontal, 8.5)
                                    .padding(.vertical, 4)
                                    .foregroundStyle(active ? .white : Color(white: 0.24))
                                    .background(active ? Color(white: 0.16) : Color.white.opacity(0.45), in: Capsule())
                                    .overlay(Capsule().strokeBorder(Color.black.opacity(active ? 0 : 0.05), lineWidth: 0.5))
                                }
                                .buttonStyle(.plain)
                                .focusEffectDisabled()
                            }
                        }
                    }
                }

                if let imgData = imageData, let nsImg = NSImage(data: imgData) {
                    HStack(spacing: 8) {
                        Image(nsImage: nsImg)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 52, height: 36)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        Spacer()
                        Button {
                            imageData = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Color(white: 0.52))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                    }
                }

                TextEditor(text: $text)
                    .font(.system(size: 12.2, weight: .light))
                    .foregroundStyle(Color(white: 0.14))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Color.white.opacity(0.44), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.black.opacity(0.06), lineWidth: 0.6))

                if let polishError {
                    Text(polishError)
                        .font(.system(size: 10.5, weight: .light))
                        .foregroundStyle(Color.red.opacity(0.75))
                        .lineLimit(1)
                }

                HStack(spacing: 7) {
                    // AI Polish & Organize button
                    Button {
                        runAIPolish()
                    } label: {
                        HStack(spacing: 4) {
                            if isPolishing {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 10, weight: .light))
                            }
                            Text(isPolishing ? "润色中…" : "润色整理")
                                .font(.system(size: 11, weight: .light))
                        }
                        .foregroundStyle(Color(white: 0.22))
                        .padding(.horizontal, 9.5)
                        .padding(.vertical, 4.5)
                        .background(Color.white.opacity(0.55), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.black.opacity(0.06), lineWidth: 0.5))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isPolishing || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .focusEffectDisabled()

                    if let backup = rawBackupBeforePolish {
                        Button("还原") {
                            text = backup
                            rawBackupBeforePolish = nil
                            polishError = nil
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .light))
                        .foregroundStyle(Color(white: 0.42))
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.42), in: Capsule())
                        .contentShape(Capsule())
                        .focusEffectDisabled()
                    }

                    Spacer()

                    if let targetID = selectedNotebookID ?? store.notebooks.first?.id {
                        Button("打开") {
                            onOpenNotebook(targetID)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .light))
                        .foregroundStyle(Color(white: 0.36))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(Color.white.opacity(0.45), in: Capsule())
                        .contentShape(Capsule())
                        .focusEffectDisabled()
                    }

                    Button(store.notebooks.isEmpty ? "新建文件夹" : "保存") {
                        let payload = IncomingDropPayload(text: text, imageData: imageData, imageExtension: imageExt)
                        guard !payload.isEmpty else { return }
                        if store.notebooks.isEmpty {
                            onCreateNotebook(payload)
                        } else if let targetID = selectedNotebookID {
                            store.addClip(payload: payload, to: targetID, subfolderID: nil, sourceHint: "")
                            onClose()
                        } else {
                            store.addClipWithAIAutoRoute(payload: payload, sourceHint: "")
                            onClose()
                        }
                    }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 5)
                    .background(
                        Color(white: hasContent ? 0.16 : 0.65),
                        in: Capsule()
                    )
                    .contentShape(Capsule())
                    .disabled(!hasContent || isPolishing)
                    .focusEffectDisabled()
                }
            }
            .padding(16)
        }
    }

    private func runAIPolish() {
        let draft = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.isEmpty else { return }
        let provider = store.settings.activeProvider
        let config = store.settings.activeConfig
        if provider.requiresAPIKey && config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            polishError = "请先填写 \(provider.displayName) API Key"
            return
        }
        polishError = nil
        if rawBackupBeforePolish == nil {
            rawBackupBeforePolish = text
        }
        isPolishing = true
        Task {
            defer { isPolishing = false }
            do {
                let polished = try await AIService.polishQuickNote(
                    text: draft,
                    provider: provider,
                    config: config
                )
                if !polished.isEmpty {
                    text = polished
                }
            } catch {
                polishError = error.localizedDescription
            }
        }
    }
}

// MARK: - 4. Entry Fine-Tune Sheet

private struct EntryEditSheet: View {
    @EnvironmentObject var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    @State var entry: ClipEntry
    @State var keywordsText: String

    init(entry: ClipEntry) {
        _entry = State(initialValue: entry)
        _keywordsText = State(initialValue: entry.keywords.joined(separator: "，"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("编辑条目")
                .font(.system(size: 14, weight: .light))

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("大类").font(.system(size: 11, weight: .light)).foregroundStyle(.secondary)
                    TextField("大类", text: $entry.category)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, weight: .light))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("序号").font(.system(size: 11, weight: .light)).foregroundStyle(.secondary)
                    TextField("1", value: $entry.orderIndex, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, weight: .light))
                        .frame(width: 60)
                }
            }

            // Optional Folder / Subfolder reassignment
            if !store.notebooks.isEmpty {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("文件夹").font(.system(size: 11, weight: .light)).foregroundStyle(.secondary)
                        Picker("", selection: $entry.notebookID) {
                            ForEach(store.notebooks) { nb in
                                Text(nb.name).tag(nb.id)
                            }
                        }
                        .labelsHidden()
                        .onChange(of: entry.notebookID) { _, _ in
                            entry.subfolderID = nil
                        }
                    }

                    if let currentNB = store.notebook(for: entry.notebookID), !currentNB.subfolders.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("子文件夹").font(.system(size: 11, weight: .light)).foregroundStyle(.secondary)
                            Picker("", selection: $entry.subfolderID) {
                                Text("主目录").tag(Optional<UUID>.none)
                                ForEach(currentNB.subfolders) { sub in
                                    Text(sub.name).tag(Optional<UUID>.some(sub.id))
                                }
                            }
                            .labelsHidden()
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("关键词").font(.system(size: 11, weight: .light)).foregroundStyle(.secondary)
                TextField("关键词", text: $keywordsText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, weight: .light))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("原文").font(.system(size: 11, weight: .light)).foregroundStyle(.secondary)
                TextEditor(text: $entry.rawText)
                    .font(.system(size: 12.2, weight: .light))
                    .frame(minHeight: 100)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.black.opacity(0.08), lineWidth: 0.6))
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    let parsed = keywordsText
                        .replacingOccurrences(of: ",", with: "，")
                        .split(separator: "，")
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    entry.keywords = parsed
                    store.updateEntry(entry)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 430, height: 390)
        .preferredColorScheme(.light)
    }
}

// MARK: - 5. Apple Native Multi-Provider Settings Sheet (Ollama + Gemini / GPT / Claude / Doubao / Qwen / Muse)

struct SettingsSheetView: View {
    @ObservedObject private var store = VaultStore.shared
    @ObservedObject private var localSetup = LocalAISetupService.shared
    let onClose: () -> Void
    @State private var showKey = false
    @State private var testing = false
    @State private var testResult: String?

    private var activeProvider: AIProvider {
        store.settings.activeProvider
    }

    private var apiKeyBinding: Binding<String> {
        Binding(
            get: { store.settings.config(for: activeProvider).apiKey },
            set: { newVal in
                var cfg = store.settings.config(for: activeProvider)
                cfg.apiKey = newVal
                store.settings.setConfig(cfg, for: activeProvider)
            }
        )
    }

    private var baseURLBinding: Binding<String> {
        Binding(
            get: { store.settings.config(for: activeProvider).baseURL },
            set: { newVal in
                var cfg = store.settings.config(for: activeProvider)
                cfg.baseURL = newVal
                store.settings.setConfig(cfg, for: activeProvider)
            }
        )
    }

    private var modelBinding: Binding<String> {
        Binding(
            get: { store.settings.config(for: activeProvider).model },
            set: { newVal in
                var cfg = store.settings.config(for: activeProvider)
                cfg.model = newVal
                store.settings.setConfig(cfg, for: activeProvider)
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 16, weight: .light))
                    .foregroundStyle(Color(white: 0.16))
                Text("模型与 API")
                    .font(.system(size: 15.5, weight: .light))
                Spacer()
                Text(activeProvider.displayName)
                    .font(.system(size: 11, weight: .light))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(Color.black.opacity(0.05), in: Capsule())
                    .foregroundStyle(Color(white: 0.25))
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 7)], spacing: 7) {
                ForEach(AIProvider.allCases) { p in
                    let selected = (activeProvider == p)
                    let configured = !p.requiresAPIKey || !store.settings.config(for: p).apiKey.isEmpty
                    Button {
                        store.settings.activeProvider = p
                        store.saveSettings()
                        testResult = nil
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: p.sfSymbol)
                                .font(.system(size: 11, weight: .light))
                            Text(p.displayName)
                                .font(.system(size: 11.5, weight: selected ? .regular : .light))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Circle()
                                .fill(configured ? Color.green : Color.black.opacity(0.14))
                                .frame(width: 5, height: 5)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .foregroundStyle(selected ? .white : Color(white: 0.20))
                        .background(selected ? Color(white: 0.16) : Color.black.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                if activeProvider == .ollama {
                    localAISetupBanner
                }

                if activeProvider.requiresAPIKey {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(activeProvider.displayName) API Key")
                            .font(.system(size: 11.5, weight: .light))
                        HStack {
                            if showKey {
                                TextField(activeProvider.keyPlaceholder, text: apiKeyBinding)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12, weight: .light))
                            } else {
                                SecureField(activeProvider.keyPlaceholder, text: apiKeyBinding)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12, weight: .light))
                            }
                            Button(showKey ? "隐藏" : "显示") { showKey.toggle() }
                                .controlSize(.small)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Base URL")
                        .font(.system(size: 11.5, weight: .light))
                    HStack {
                        TextField(activeProvider.defaultBaseURL, text: baseURLBinding)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, weight: .light, design: .monospaced))
                        Button("重置") {
                            var cfg = store.settings.config(for: activeProvider)
                            cfg.baseURL = activeProvider.defaultBaseURL
                            store.settings.setConfig(cfg, for: activeProvider)
                        }
                        .controlSize(.small)
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("模型")
                        .font(.system(size: 11.5, weight: .light))
                    TextField(activeProvider.defaultModel, text: modelBinding)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, weight: .light, design: .monospaced))

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(activeProvider.suggestedModels, id: \.self) { preset in
                                let isCurrent = store.settings.config(for: activeProvider).model == preset
                                Button(preset) {
                                    var cfg = store.settings.config(for: activeProvider)
                                    cfg.model = preset
                                    store.settings.setConfig(cfg, for: activeProvider)
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: .light, design: .monospaced))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .foregroundStyle(isCurrent ? .white : Color(white: 0.30))
                                .background(isCurrent ? Color(white: 0.16) : Color.black.opacity(0.05), in: Capsule())
                                .focusEffectDisabled()
                            }
                        }
                    }
                }

                Toggle("自动归类并提炼关键词", isOn: $store.settings.autoOrganizeOnDrop)
                    .font(.system(size: 11.5, weight: .light))
            }

            Divider()

            HStack {
                Text("默认目录")
                    .font(.system(size: 11.5, weight: .light))
                Text(store.abbreviatedPath(store.settings.vaultPath))
                    .font(.system(size: 11, weight: .light, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button("更改…") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    panel.canCreateDirectories = true
                    panel.directoryURL = store.vaultURL
                    if panel.runModal() == .OK, let url = panel.url {
                        store.settings.vaultPath = url.path
                        store.settings.hasConfirmedRootDirectory = true
                        store.saveSettings()
                    }
                }
                .controlSize(.small)
            }

            if let testResult {
                Text(testResult)
                    .font(.system(size: 11.5, weight: .light))
                    .foregroundStyle(testResult.hasPrefix("✅") ? Color.green : Color.secondary)
                    .lineLimit(2)
            }

            Spacer()

            HStack {
                Button {
                    store.saveSettings()
                    testing = true
                    testResult = "测试 \(activeProvider.displayName)…"
                    let provider = activeProvider
                    let cfg = store.settings.config(for: provider)
                    let t0 = Date()
                    Task {
                        defer { testing = false }
                        do {
                            let sampleNB = store.notebooks.first ?? Notebook(name: "论文精读")
                            let res = try await AIService.classifySingleEntry(
                                rawText: "感知时序锚点对齐比传统帧级 MSE 提升 21.4% 盲评一致性。",
                                notebook: sampleNB,
                                existingCategories: [],
                                provider: provider,
                                config: cfg
                            )
                            let ms = Int(Date().timeIntervalSince(t0) * 1000)
                            testResult = "✅ \(provider.displayName)（\(ms)ms）→ \(res.category) | \(res.keywords.joined(separator: "、"))"
                        } catch {
                            testResult = "❌ \(error.localizedDescription)"
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        if testing { ProgressView().controlSize(.mini) }
                        Text("测试连接").font(.system(size: 12, weight: .light))
                    }
                }
                .disabled(testing)

                Spacer()

                Button("保存并关闭") {
                    store.saveSettings()
                    onClose()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 520, height: 568)
        .preferredColorScheme(.light)
        .task {
            await localSetup.refreshStatus()
        }
    }

    @ViewBuilder
    private var localAISetupBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Circle()
                    .fill(localSetup.isAnyQwenReady ? Color.green : (localSetup.ollamaInstalled ? Color.orange : Color.black.opacity(0.22)))
                    .frame(width: 6.5, height: 6.5)

                Text(localStatusTitle)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Color(white: 0.14))

                Spacer()

                if !localSetup.isBusy {
                    Button {
                        Task { await localSetup.refreshStatus() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .light))
                            .foregroundStyle(Color(white: 0.45))
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
            }

            if localSetup.isBusy {
                VStack(alignment: .leading, spacing: 5) {
                    ProgressView(value: localSetup.progress, total: 1.0)
                        .progressViewStyle(.linear)
                        .tint(Color(white: 0.18))
                    HStack {
                        Text(localSetup.detailText)
                            .font(.system(size: 10.5, weight: .light, design: .monospaced))
                            .foregroundStyle(Color(white: 0.42))
                            .lineLimit(1)
                        Spacer()
                        Button("取消") {
                            localSetup.cancelInstall()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .light))
                        .foregroundStyle(Color(white: 0.42))
                        .focusEffectDisabled()
                    }
                }
            } else {
                HStack(spacing: 6) {
                    ForEach(LocalAISetupService.ModelOption.all) { opt in
                        let selected = (localSetup.selectedOption == opt)
                        Button {
                            localSetup.selectedOption = opt
                        } label: {
                            HStack(spacing: 4) {
                                Text(opt.displayTitle)
                                    .font(.system(size: 11, weight: selected ? .regular : .light))
                                Text(opt.id == "qwen3:8b" ? "4.8G" : "2.5G")
                                    .font(.system(size: 9.5, weight: .light, design: .monospaced))
                                    .opacity(0.68)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .foregroundStyle(selected ? .white : Color(white: 0.28))
                            .background(selected ? Color(white: 0.22) : Color.white.opacity(0.75), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.black.opacity(selected ? 0 : 0.06), lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                    }

                    Spacer()

                    if localSetup.ollamaInstalled && !localSetup.ollamaRunning {
                        Button("启动 Ollama") {
                            localSetup.startOllamaOnly()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(Color(white: 0.16), in: Capsule())
                        .focusEffectDisabled()
                    } else if localSetup.ollamaRunning && localSetup.isSelectedModelInstalled {
                        let currentModel = store.settings.config(for: .ollama).model
                        if currentModel == localSetup.selectedOption.id {
                            HStack(spacing: 3.5) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.green)
                                Text("已就绪")
                                    .font(.system(size: 11, weight: .light))
                                    .foregroundStyle(Color(white: 0.32))
                            }
                        } else {
                            Button("选用此模型") {
                                var cfg = store.settings.config(for: .ollama)
                                cfg.model = localSetup.selectedOption.id
                                store.settings.setConfig(cfg, for: .ollama)
                                store.saveSettings()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(Color(white: 0.16), in: Capsule())
                            .focusEffectDisabled()
                        }
                    } else {
                        Button {
                            localSetup.startOneClickSetup(option: localSetup.selectedOption)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.down.circle")
                                    .font(.system(size: 11, weight: .light))
                                Text("一键免费配置本地 AI")
                                    .font(.system(size: 11, weight: .regular))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5.5)
                            .background(Color(white: 0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                    }
                }

                if case .failed(let msg) = localSetup.phase {
                    Text(msg)
                        .font(.system(size: 10.5, weight: .light))
                        .foregroundStyle(Color.red.opacity(0.80))
                        .lineLimit(2)
                } else if case .completed(let msg) = localSetup.phase {
                    Text("✅ \(msg)")
                        .font(.system(size: 10.5, weight: .light))
                        .foregroundStyle(Color.green)
                        .lineLimit(1)
                } else if !localSetup.detailText.isEmpty {
                    Text(localSetup.detailText)
                        .font(.system(size: 10.5, weight: .light))
                        .foregroundStyle(Color(white: 0.45))
                        .lineLimit(1)
                }
            }
        }
        .padding(11)
        .background(Color.black.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.black.opacity(0.055), lineWidth: 0.5)
        )
    }

    private var localStatusTitle: String {
        if localSetup.isBusy {
            return "正在配置本地免费 AI…"
        }
        if localSetup.isAnyQwenReady {
            let active = store.settings.config(for: .ollama).model
            return "本地免费 AI 已就绪（\(active)）"
        }
        if localSetup.ollamaInstalled && !localSetup.ollamaRunning {
            return "已安装 Ollama（未启动）"
        }
        if localSetup.ollamaRunning && localSetup.installedModels.isEmpty {
            return "Ollama 已运行 · 待下载免费模型"
        }
        return "免费离线 AI · 无需 API Key（本机 \(localSetup.systemMemoryGB)GB 内存）"
    }
}
