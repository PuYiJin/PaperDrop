import AppKit
import SwiftUI
import WebKit
import Combine

final class FloatingCardPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }
}

final class GooeyOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class NonInteractiveWebView: WKWebView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - Orbital Descriptor Shared Between AppKit Hit-Testing and SVG Liquid-Gooey Renderer

struct OrbitalSpec {
    struct BranchSpec {
        let subfolderID: UUID
        let title: String
        let short: String
        let colorHex: String
        let angleRad: Double
    }
    let id: String
    let notebookID: UUID? // nil => "+ 新建文件夹"
    let name: String
    let sfSymbol: String
    let colorHex: String
    let count: Int
    let angleRad: Double
    let branches: [BranchSpec]
}

enum DropDestination {
    case centerAutoRoute
    case folder(UUID)
    case subfolder(UUID, UUID)
    case plusOrb
}

// MARK: - Transparent AppKit Input & Drag-Drop Layer Sitting Directly Over Transparent WKWebView

@MainActor
final class GooeyInputOverlayView: NSView {
    var orbCenter: CGPoint = CGPoint(x: 180, y: 180) // Top-left CSS/WebKit coords
    var isExpanded: Bool = false
    var isDraggingExternal: Bool = false
    var activeFolderIdx: Int = -1
    var activeBranchIdx: Int = -1
    var orbitals: [OrbitalSpec] = []
    var hasAnyFormalFolders: Bool = false

    let primaryDist: Double = 61.0
    let branchDist: Double = 48.5

    var onHoverStateChanged: ((Bool) -> Void)?
    var onSelectionChanged: ((Int, Int, String?) -> Void)?
    var onOrbDraggedBy: ((CGPoint) -> Void)?
    var onOrbDragFinished: (() -> Void)?
    var onClickCenter: (() -> Void)?
    var onClickNotebook: ((UUID) -> Void)?
    var onClickSubfolder: ((UUID, UUID) -> Void)?
    var onClickCreateNotebook: (() -> Void)?
    var onDropPayload: ((IncomingDropPayload, DropDestination) -> Void)?
    var onContextMenu: (() -> NSMenu)?

    private var tracking: NSTrackingArea?
    private var mouseDownScreen: CGPoint?
    private var lastDragScreen: CGPoint?
    private var isRepositioningOrb: Bool = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        registerForDraggedTypes([.fileURL, .png, .tiff, .string, .URL])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }

    /// Convert AppKit bottom-left view coords to WebKit top-left CSS coords.
    private func webPoint(from appKitPoint: NSPoint) -> CGPoint {
        CGPoint(x: appKitPoint.x, y: bounds.height - appKitPoint.y)
    }

    enum HitTarget: Equatable {
        case none
        case center
        case notebook(Int)
        case branch(Int, Int)
    }

    private func hitTarget(at pt: CGPoint) -> HitTarget {
        let c = orbCenter
        if hypot(pt.x - c.x, pt.y - c.y) <= 25 {
            return .center
        }
        guard isExpanded else { return .none }

        // Check active folder's 2nd-level subfolder orbs first so they are crisp to target
        if activeFolderIdx >= 0 && activeFolderIdx < orbitals.count {
            let orb = orbitals[activeFolderIdx]
            let ox = c.x + cos(orb.angleRad) * primaryDist
            let oy = c.y + sin(orb.angleRad) * primaryDist
            for (bIdx, br) in orb.branches.enumerated() {
                let bx = ox + cos(br.angleRad) * branchDist
                let by = oy + sin(br.angleRad) * branchDist
                if hypot(pt.x - bx, pt.y - by) <= 18 {
                    return .branch(activeFolderIdx, bIdx)
                }
            }
        }

        for (idx, orb) in orbitals.enumerated() {
            let ox = c.x + cos(orb.angleRad) * primaryDist
            let oy = c.y + sin(orb.angleRad) * primaryDist
            if hypot(pt.x - ox, pt.y - oy) <= 21 {
                return .notebook(idx)
            }
        }
        return .none
    }

    private func distanceToSegment(point p: CGPoint, a: CGPoint, b: CGPoint) -> CGFloat {
        let abx = b.x - a.x
        let aby = b.y - a.y
        let lenSq = abx * abx + aby * aby
        if lenSq <= 0.001 { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * abx + (p.y - a.y) * aby) / lenSq))
        let projX = a.x + t * abx
        let projY = a.y + t * aby
        return hypot(p.x - projX, p.y - projY)
    }

    func isInsideInteractiveEnvelope(_ pt: CGPoint) -> Bool {
        let c = orbCenter
        let dist = hypot(pt.x - c.x, pt.y - c.y)
        if !isExpanded {
            return dist <= 26
        }
        if dist <= 27 { return true }

        // Tight geometry-aware envelope covering ONLY actual existing orbs & their radial corridors
        for orb in orbitals {
            let ox = c.x + cos(orb.angleRad) * primaryDist
            let oy = c.y + sin(orb.angleRad) * primaryDist
            if hypot(pt.x - ox, pt.y - oy) <= 25 { return true }
            if distanceToSegment(point: pt, a: c, b: CGPoint(x: ox, y: oy)) <= 19 { return true }
        }

        if activeFolderIdx >= 0 && activeFolderIdx < orbitals.count {
            let orb = orbitals[activeFolderIdx]
            let ox = c.x + cos(orb.angleRad) * primaryDist
            let oy = c.y + sin(orb.angleRad) * primaryDist
            let oPt = CGPoint(x: ox, y: oy)
            for br in orb.branches {
                let bx = ox + cos(br.angleRad) * branchDist
                let by = oy + sin(br.angleRad) * branchDist
                if hypot(pt.x - bx, pt.y - by) <= 22 { return true }
                if distanceToSegment(point: pt, a: oPt, b: CGPoint(x: bx, y: by)) <= 16 { return true }
            }
        }
        return false
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        let pt = webPoint(from: local)
        if isDraggingExternal || isInsideInteractiveEnvelope(pt) {
            return self
        }
        return nil
    }

    // MARK: - Pointer Tracking

    override func mouseEntered(with event: NSEvent) {
        let pt = webPoint(from: convert(event.locationInWindow, from: nil))
        handleMove(at: pt)
    }

    override func mouseMoved(with event: NSEvent) {
        guard !isRepositioningOrb else { return }
        let pt = webPoint(from: convert(event.locationInWindow, from: nil))
        handleMove(at: pt)
    }

    override func mouseExited(with event: NSEvent) {
        guard !isRepositioningOrb, !isDraggingExternal else { return }
        onHoverStateChanged?(false)
    }

    private func handleMove(at pt: CGPoint) {
        let hit = hitTarget(at: pt)
        let inside = isInsideInteractiveEnvelope(pt)

        if !isExpanded {
            if hit == .center {
                onHoverStateChanged?(true)
            }
            return
        }

        onHoverStateChanged?(inside)

        switch hit {
        case .center:
            onSelectionChanged?(activeFolderIdx, -1, nil)
        case .notebook(let idx):
            let orb = orbitals[idx]
            let label = orb.notebookID == nil ? "新建文件夹" : orb.name
            onSelectionChanged?(idx, -1, label)
        case .branch(let idx, let bIdx):
            let orb = orbitals[idx]
            let br = orb.branches[bIdx]
            onSelectionChanged?(idx, bIdx, "\(orb.name) · \(br.title)")
        case .none:
            onSelectionChanged?(activeFolderIdx, -1, nil)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = webPoint(from: convert(event.locationInWindow, from: nil))
        if hitTarget(at: pt) == .center {
            mouseDownScreen = NSEvent.mouseLocation
            lastDragScreen = mouseDownScreen
            isRepositioningOrb = false
        } else {
            mouseDownScreen = nil
            lastDragScreen = nil
            isRepositioningOrb = false
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownScreen, let last = lastDragScreen else { return }
        let now = NSEvent.mouseLocation
        if hypot(now.x - start.x, now.y - start.y) > 4 {
            isRepositioningOrb = true
        }
        if isRepositioningOrb {
            onOrbDraggedBy?(CGPoint(x: now.x - last.x, y: now.y - last.y))
        }
        lastDragScreen = now
    }

    override func mouseUp(with event: NSEvent) {
        if isRepositioningOrb {
            onOrbDragFinished?()
            mouseDownScreen = nil
            lastDragScreen = nil
            isRepositioningOrb = false
            return
        }
        mouseDownScreen = nil
        lastDragScreen = nil

        let pt = webPoint(from: convert(event.locationInWindow, from: nil))
        switch hitTarget(at: pt) {
        case .center:
            onClickCenter?()
        case .notebook(let idx):
            let orb = orbitals[idx]
            if let nbID = orb.notebookID {
                onClickNotebook?(nbID)
            } else {
                onClickCreateNotebook?()
            }
        case .branch(let idx, let bIdx):
            let orb = orbitals[idx]
            if let nbID = orb.notebookID {
                onClickSubfolder?(nbID, orb.branches[bIdx].subfolderID)
            }
        case .none:
            break
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onContextMenu?()
    }

    // MARK: - Native System Drag-and-Drop (Text + Images -> Center AI Auto-Route OR Specific Folder / Subfolder)

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        isDraggingExternal = true
        onHoverStateChanged?(true)
        updateDragHover(sender)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        updateDragHover(sender)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isDraggingExternal = false
        onSelectionChanged?(-1, -1, nil)
        onHoverStateChanged?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        isDraggingExternal = false
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pt = webPoint(from: convert(sender.draggingLocation, from: nil))
        let pb = sender.draggingPasteboard

        var payload = IncomingDropPayload()
        if let extracted = ImageOCRService.extractImage(from: pb) {
            payload.imageData = extracted.data
            payload.imageExtension = extracted.ext
        }
        if let str = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
            // Avoid polluting pure local image drops with a raw file path string
            if payload.imageData == nil || (!str.hasPrefix("file://") && !str.hasPrefix("/Users/")) {
                payload.text = str
            }
        } else if payload.imageData == nil,
                  let urlStr = pb.string(forType: .URL)?.trimmingCharacters(in: .whitespacesAndNewlines), !urlStr.isEmpty {
            payload.text = urlStr
        }

        let dest = resolveDropDestination(at: pt)

        isDraggingExternal = false
        onSelectionChanged?(-1, -1, nil)
        onHoverStateChanged?(false)

        guard !payload.isEmpty else { return false }
        onDropPayload?(payload, dest)
        return true
    }

    private func resolveDropDestination(at pt: CGPoint) -> DropDestination {
        switch hitTarget(at: pt) {
        case .center:
            return .centerAutoRoute
        case .branch(let idx, let bIdx):
            if let nbID = orbitals[idx].notebookID {
                return .subfolder(nbID, orbitals[idx].branches[bIdx].subfolderID)
            }
            return .plusOrb
        case .notebook(let idx):
            if let nbID = orbitals[idx].notebookID {
                return .folder(nbID)
            }
            return .plusOrb
        case .none:
            if activeFolderIdx >= 0 && activeFolderIdx < orbitals.count {
                let orb = orbitals[activeFolderIdx]
                if activeBranchIdx >= 0 && activeBranchIdx < orb.branches.count, let nbID = orb.notebookID {
                    return .subfolder(nbID, orb.branches[activeBranchIdx].subfolderID)
                }
                if let nbID = orb.notebookID {
                    return .folder(nbID)
                }
                return .plusOrb
            }
            return .centerAutoRoute
        }
    }

    private func updateDragHover(_ sender: NSDraggingInfo) {
        let pt = webPoint(from: convert(sender.draggingLocation, from: nil))
        switch hitTarget(at: pt) {
        case .branch(let idx, let bIdx):
            let orb = orbitals[idx]
            let br = orb.branches[bIdx]
            onSelectionChanged?(idx, bIdx, "\(orb.name) · \(br.title)")
        case .notebook(let idx):
            let orb = orbitals[idx]
            let hint = orb.notebookID != nil ? orb.name : "新建文件夹"
            onSelectionChanged?(idx, -1, hint)
        case .center:
            let hint = hasAnyFormalFolders ? "AI 自动归类" : "新建文件夹"
            onSelectionChanged?(-1, -1, hint)
        case .none:
            let dist = hypot(pt.x - orbCenter.x, pt.y - orbCenter.y)
            if dist > 31 {
                // Check if close to an active subfolder orb first
                if activeFolderIdx >= 0 && activeFolderIdx < orbitals.count {
                    let orb = orbitals[activeFolderIdx]
                    let ox = orbCenter.x + cos(orb.angleRad) * primaryDist
                    let oy = orbCenter.y + sin(orb.angleRad) * primaryDist
                    if let nearestBranch = nearestBranchIndex(for: pt, parentOrigin: CGPoint(x: ox, y: oy), branches: orb.branches) {
                        let br = orb.branches[nearestBranch]
                        onSelectionChanged?(activeFolderIdx, nearestBranch, "\(orb.name) · \(br.title)")
                        return
                    }
                }
                if let nearest = nearestNotebookIndex(for: pt) {
                    let orb = orbitals[nearest]
                    let hint = orb.notebookID != nil ? orb.name : "新建文件夹"
                    onSelectionChanged?(nearest, -1, hint)
                    return
                }
            }
            let hint = hasAnyFormalFolders ? "AI 自动归类" : "新建文件夹"
            onSelectionChanged?(-1, -1, hint)
        }
    }

    private func nearestBranchIndex(for pt: CGPoint, parentOrigin: CGPoint, branches: [OrbitalSpec.BranchSpec]) -> Int? {
        var bestIdx: Int?
        var bestDist = Double.greatestFiniteMagnitude
        for (bIdx, br) in branches.enumerated() {
            let bx = parentOrigin.x + cos(br.angleRad) * branchDist
            let by = parentOrigin.y + sin(br.angleRad) * branchDist
            let d = hypot(pt.x - bx, pt.y - by)
            if d < 34 && d < bestDist {
                bestDist = d
                bestIdx = bIdx
            }
        }
        return bestIdx
    }

    private func nearestNotebookIndex(for pt: CGPoint) -> Int? {
        var bestIdx: Int?
        var bestDist = Double.greatestFiniteMagnitude
        for (idx, orb) in orbitals.enumerated() {
            let ox = orbCenter.x + cos(orb.angleRad) * primaryDist
            let oy = orbCenter.y + sin(orb.angleRad) * primaryDist
            let d = hypot(pt.x - ox, pt.y - oy)
            if d < 48 && d < bestDist {
                bestDist = d
                bestIdx = idx
            }
        }
        return bestIdx
    }
}

// MARK: - Master Widget Controller (Transparent WKWebView SVG Renderer + AppKit Passthrough)

@MainActor
final class RingWidgetController: NSObject, WKNavigationDelegate {
    private let store = VaultStore.shared
    private var cancellables: Set<AnyCancellable> = []

    private let panelSize: CGFloat = 360
    private var orbScreenCenter: CGPoint = .zero

    private var overlayPanel: GooeyOverlayPanel!
    private var containerView: NSView!
    private var webView: NonInteractiveWebView!
    private var inputView: GooeyInputOverlayView!

    private var webLoaded: Bool = false
    private var isExpanded: Bool = false
    private var activeFolderIdx: Int = -1
    private var activeBranchIdx: Int = -1
    private var currentHint: String? = nil

    private var collapseWork: DispatchWorkItem?
    private var hoverOpenWork: DispatchWorkItem?
    private var globalMouseMonitor: Any?

    private var cardPanel: FloatingCardPanel?
    private var isQuickCaptureOpen: Bool = false
    private var toastPanel: GooeyOverlayPanel?
    private var settingsWindow: NSWindow?

    override init() {
        super.init()
        setupOverlayPanel()
        rebuildOrbitals()
        bindStore()
    }

    func showOrb() {
        restoreOrbScreenCenter()
        applyFixedPanelFrame()
        overlayPanel.orderFrontRegardless()
    }

    func resetOrbPosition() {
        store.settings.orbCenterX = nil
        store.settings.orbCenterY = nil
        store.saveSettings()
        restoreOrbScreenCenter()
        collapseImmediately()
        applyFixedPanelFrame()
    }

    private func setupOverlayPanel() {
        containerView = NSView(frame: NSRect(x: 0, y: 0, width: panelSize, height: panelSize))
        containerView.wantsLayer = true
        containerView.layer?.backgroundColor = NSColor.clear.cgColor

        let config = WKWebViewConfiguration()
        config.suppressesIncrementalRendering = false
        webView = NonInteractiveWebView(frame: containerView.bounds, configuration: config)
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        webView.wantsLayer = true
        webView.layer?.backgroundColor = NSColor.clear.cgColor
        webView.allowsMagnification = false
        containerView.addSubview(webView)

        inputView = GooeyInputOverlayView(frame: containerView.bounds)
        inputView.autoresizingMask = [.width, .height]
        inputView.orbCenter = CGPoint(x: panelSize / 2, y: panelSize / 2)
        containerView.addSubview(inputView)

        overlayPanel = GooeyOverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: panelSize, height: panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        overlayPanel.isOpaque = false
        overlayPanel.backgroundColor = .clear
        overlayPanel.hasShadow = false
        overlayPanel.level = .floating
        overlayPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        overlayPanel.contentView = containerView

        wireInputCallbacks()
        webView.loadHTMLString(GooeyRendererHTML.html, baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webLoaded = true
        pushCenterToWeb()
        pushNotebooksToWeb()
        pushStateToWeb()
    }

    private func wireInputCallbacks() {
        inputView.onHoverStateChanged = { [weak self] inside in
            guard let self else { return }
            if inside {
                self.collapseWork?.cancel()
                self.collapseWork = nil
                if !self.isExpanded {
                    self.scheduleExpand()
                }
            } else {
                self.hoverOpenWork?.cancel()
                self.hoverOpenWork = nil
                if self.isExpanded {
                    self.scheduleCollapse()
                }
            }
        }

        inputView.onSelectionChanged = { [weak self] folderIdx, branchIdx, hint in
            guard let self else { return }
            if self.activeFolderIdx != folderIdx || self.activeBranchIdx != branchIdx || self.currentHint != hint {
                self.activeFolderIdx = folderIdx
                self.activeBranchIdx = branchIdx
                self.currentHint = hint
                self.inputView.activeFolderIdx = folderIdx
                self.inputView.activeBranchIdx = branchIdx
                self.pushStateToWeb()
            }
        }

        inputView.onOrbDraggedBy = { [weak self] delta in
            guard let self else { return }
            self.orbScreenCenter.x += delta.x
            self.orbScreenCenter.y += delta.y
            var frame = self.overlayPanel.frame
            frame.origin.x += delta.x
            frame.origin.y += delta.y
            self.overlayPanel.setFrameOrigin(frame.origin)
        }

        inputView.onOrbDragFinished = { [weak self] in
            guard let self else { return }
            self.clampOrbScreenCenter()
            self.store.settings.orbCenterX = Double(self.orbScreenCenter.x)
            self.store.settings.orbCenterY = Double(self.orbScreenCenter.y)
            self.store.saveSettings()
            self.applyFixedPanelFrame()
        }

        inputView.onClickCenter = { [weak self] in
            guard let self else { return }
            self.collapseImmediately()
            if self.isQuickCaptureOpen && self.cardPanel != nil {
                self.closeCard()
            } else {
                self.openQuickCapture(prefillFromClipboard: false, initialNotebookID: nil)
            }
        }

        inputView.onClickNotebook = { [weak self] notebookID in
            self?.collapseImmediately()
            self?.openNotebookWorkspace(notebookID: notebookID, focusSubfolderID: nil)
        }

        inputView.onClickSubfolder = { [weak self] notebookID, subfolderID in
            self?.collapseImmediately()
            self?.openNotebookWorkspace(notebookID: notebookID, focusSubfolderID: subfolderID)
        }

        inputView.onClickCreateNotebook = { [weak self] in
            self?.collapseImmediately()
            self?.openCreateNotebookCard(initialPayload: nil)
        }

        inputView.onDropPayload = { [weak self] payload, dest in
            guard let self else { return }
            switch dest {
            case .centerAutoRoute:
                if self.store.notebooks.isEmpty {
                    self.openCreateNotebookCard(initialPayload: payload)
                } else {
                    self.store.addClipWithAIAutoRoute(payload: payload, sourceHint: "拖拽摘录")
                }
            case .folder(let nbID):
                self.store.addClip(payload: payload, to: nbID, subfolderID: nil, sourceHint: "拖拽摘录")
            case .subfolder(let nbID, let subID):
                self.store.addClip(payload: payload, to: nbID, subfolderID: subID, sourceHint: "拖拽摘录")
            case .plusOrb:
                self.openCreateNotebookCard(initialPayload: payload)
            }
        }

        inputView.onContextMenu = { [weak self] in
            self?.buildContextMenu() ?? NSMenu()
        }
    }

    private func bindStore() {
        store.$notebooks
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildOrbitals() }
            .store(in: &cancellables)

        store.$entries
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildOrbitals() }
            .store(in: &cancellables)

        store.$isAIWorking
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.pushStateToWeb() }
            .store(in: &cancellables)

        store.$statusBanner
            .receive(on: RunLoop.main)
            .sink { [weak self] text in
                if let text, !text.isEmpty {
                    self?.showToast(text)
                } else {
                    self?.hideToast()
                }
            }
            .store(in: &cancellables)
    }

    /// Outer Ring: Permanent `+` orb fixed at 12 o'clock (-90°), followed by 0..5 pinned formal folders
    /// stepping counter-clockwise every 60° (-150°, -210°, -270°, -330°, -30°).
    /// 2nd-Level Orbs: Each formal folder's user-created Subfolders (up to 4).
    private func rebuildOrbitals() {
        let pinned = store.pinnedNotebooks
        var specs: [OrbitalSpec] = []

        // Slot 0 (Always top / 12 o'clock, -90°): Permanent `+` Create Folder orb
        specs.append(OrbitalSpec(
            id: "__plus__",
            notebookID: nil,
            name: "新建文件夹",
            sfSymbol: "plus",
            colorHex: "#1D1D1F",
            count: 0,
            angleRad: -90.0 * .pi / 180.0,
            branches: []
        ))

        // Slots 1..5: Pinned formal folders appearing sequentially counter-clockwise (-150°, -210°, -270°, -330°, -30°)
        for (i, nb) in pinned.enumerated() {
            let deg = -90.0 - Double(i + 1) * 60.0
            let subs = Array(nb.subfolders.prefix(4))
            let branches: [OrbitalSpec.BranchSpec] = subs.enumerated().map { bIdx, sub in
                let spread: Double
                if subs.count == 1 { spread = 0 }
                else if subs.count == 2 { spread = (bIdx == 0 ? -34 : 34) }
                else if subs.count == 3 { spread = Double(bIdx - 1) * 38 }
                else { spread = (Double(bIdx) - 1.5) * 34 }

                let short = String(sub.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(3))
                return OrbitalSpec.BranchSpec(
                    subfolderID: sub.id,
                    title: sub.name,
                    short: short.isEmpty ? "子夹" : short,
                    colorHex: sub.colorHex,
                    angleRad: (deg + spread) * .pi / 180.0
                )
            }
            specs.append(OrbitalSpec(
                id: nb.id.uuidString,
                notebookID: nb.id,
                name: nb.name,
                sfSymbol: nb.sfSymbol,
                colorHex: nb.colorHex,
                count: store.entryCount(in: nb.id),
                angleRad: deg * .pi / 180.0,
                branches: branches
            ))
        }

        inputView.hasAnyFormalFolders = !store.notebooks.isEmpty
        inputView.orbitals = specs

        // Clamp/clear stale selection if a folder or subfolder was deleted
        if activeFolderIdx >= specs.count {
            activeFolderIdx = -1
            activeBranchIdx = -1
            currentHint = nil
            inputView.activeFolderIdx = -1
            inputView.activeBranchIdx = -1
        } else if activeFolderIdx >= 0 && activeBranchIdx >= specs[activeFolderIdx].branches.count {
            activeBranchIdx = -1
            inputView.activeBranchIdx = -1
        }

        pushNotebooksToWeb()
        pushStateToWeb()
    }

    // MARK: - JS Bridge Calls

    private func pushCenterToWeb() {
        guard webLoaded else { return }
        let c = inputView.orbCenter
        webView.evaluateJavaScript("window.nativeSetCenter(\(String(format: "%.1f", c.x)), \(String(format: "%.1f", c.y)));", completionHandler: nil)
    }

    private func pushNotebooksToWeb() {
        guard webLoaded else { return }
        struct PayloadItem: Encodable {
            struct Cat: Encodable { let title: String; let short: String; let colorHex: String }
            let id: String
            let name: String
            let sfSymbol: String
            let colorHex: String
            let count: Int
            let isPlus: Bool
            let angleDeg: Double
            let categories: [Cat]
        }
        let items = inputView.orbitals.map { orb in
            PayloadItem(
                id: orb.id,
                name: orb.name,
                sfSymbol: orb.sfSymbol,
                colorHex: orb.colorHex,
                count: orb.count,
                isPlus: orb.notebookID == nil,
                angleDeg: orb.angleRad * 180.0 / .pi,
                categories: orb.branches.map { .init(title: $0.title, short: $0.short, colorHex: $0.colorHex) }
            )
        }
        guard let data = try? JSONEncoder().encode(items),
              let json = String(data: data, encoding: .utf8) else { return }
        webView.evaluateJavaScript("window.nativeSyncNotebooks(\(json));", completionHandler: nil)
    }

    private func pushStateToWeb() {
        guard webLoaded else { return }
        let hintJSON: String
        if let h = currentHint, let d = try? JSONEncoder().encode(h), let s = String(data: d, encoding: .utf8) {
            hintJSON = s
        } else {
            hintJSON = "null"
        }
        let js = "window.nativeSetState(\(isExpanded ? "true" : "false"), \(inputView.isDraggingExternal ? "true" : "false"), \(activeFolderIdx), \(activeBranchIdx), \(hintJSON), \(store.isAIWorking ? "true" : "false"));"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    // MARK: - Screen Frame Positioning & Expand/Collapse

    private func restoreOrbScreenCenter() {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        if let x = store.settings.orbCenterX, let y = store.settings.orbCenterY {
            orbScreenCenter = CGPoint(x: x, y: y)
        } else {
            orbScreenCenter = CGPoint(x: visible.maxX - 96, y: visible.minY + 150)
        }
        clampOrbScreenCenter()
    }

    private func clampOrbScreenCenter() {
        let screen = overlayPanel.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }
        let pad: CGFloat = 104
        orbScreenCenter.x = min(max(orbScreenCenter.x, visible.minX + pad), visible.maxX - pad)
        orbScreenCenter.y = min(max(orbScreenCenter.y, visible.minY + pad), visible.maxY - pad)
    }

    /// Constant 460x460 transparent backing panel — NEVER resizes on hover/collapse, eliminating 100% of WebKit resize flicker!
    private func applyFixedPanelFrame() {
        let screen = overlayPanel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = panelSize
        let margin: CGFloat = 8

        let panelX = min(max(orbScreenCenter.x - size / 2, visible.minX + margin), visible.maxX - size - margin).rounded()
        let panelY = min(max(orbScreenCenter.y - size / 2, visible.minY + margin), visible.maxY - size - margin).rounded()
        let rect = CGRect(x: panelX, y: panelY, width: size, height: size)

        let localX = orbScreenCenter.x - rect.minX
        let localY = rect.maxY - orbScreenCenter.y

        overlayPanel.setFrame(rect, display: true)
        inputView.orbCenter = CGPoint(x: localX, y: localY)
        pushCenterToWeb()
    }

    private func scheduleExpand() {
        hoverOpenWork?.cancel()
        expandNow()
    }

    private func expandNow() {
        guard !isExpanded else { return }
        isExpanded = true
        inputView.isExpanded = true
        pushStateToWeb()
        overlayPanel.orderFrontRegardless()
        startGlobalMouseMonitor()
    }

    private func startGlobalMouseMonitor() {
        stopGlobalMouseMonitor()
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isExpanded, !self.inputView.isDraggingExternal else { return }
                let screenPt = NSEvent.mouseLocation
                let frame = self.overlayPanel.frame
                let webPt = CGPoint(x: screenPt.x - frame.minX, y: frame.maxY - screenPt.y)
                if !self.inputView.isInsideInteractiveEnvelope(webPt) {
                    self.scheduleCollapse()
                }
            }
        }
    }

    private func stopGlobalMouseMonitor() {
        if let m = globalMouseMonitor {
            NSEvent.removeMonitor(m)
            globalMouseMonitor = nil
        }
    }

    private func scheduleCollapse() {
        collapseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.inputView.isDraggingExternal else { return }
            self.stopGlobalMouseMonitor()
            self.isExpanded = false
            self.inputView.isExpanded = false
            self.activeFolderIdx = -1
            self.activeBranchIdx = -1
            self.currentHint = nil
            self.inputView.activeFolderIdx = -1
            self.inputView.activeBranchIdx = -1
            self.pushStateToWeb()
        }
        collapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
    }

    func collapseImmediately() {
        hoverOpenWork?.cancel()
        collapseWork?.cancel()
        stopGlobalMouseMonitor()
        isExpanded = false
        inputView.isExpanded = false
        inputView.isDraggingExternal = false
        activeFolderIdx = -1
        activeBranchIdx = -1
        currentHint = nil
        inputView.activeFolderIdx = -1
        inputView.activeBranchIdx = -1
        pushStateToWeb()
    }

    // MARK: - Apple Milky Floating Windows

    func openNotebookWorkspace(notebookID: UUID, focusSubfolderID: UUID?) {
        store.reconcileWithDisk(notifyUser: false)
        guard store.notebook(for: notebookID) != nil else { return }
        let view = NotebookWorkspaceView(
            notebookID: notebookID,
            initialSubfolderID: focusSubfolderID,
            onCreateNotebook: { [weak self] in self?.openCreateNotebookCard(initialPayload: nil) },
            onClose: { [weak self] in self?.closeCard() }
        )
        presentFloatingCard(rootView: view, size: CGSize(width: 500, height: 540))
    }

    func openCreateNotebookCard(initialPayload: IncomingDropPayload?) {
        let view = CreateNotebookCardView(
            initialPayload: initialPayload,
            onCreated: { [weak self] nb in
                self?.openNotebookWorkspace(notebookID: nb.id, focusSubfolderID: nil)
            },
            onClose: { [weak self] in self?.closeCard() }
        )
        let extraHeight: CGFloat = (store.hasFreePinSlot ? 0 : 28) + ((initialPayload?.imageData != nil) ? 46 : 0)
        presentFloatingCard(rootView: view, size: CGSize(width: 384, height: 368 + extraHeight))
    }

    func openQuickCapture(prefillFromClipboard: Bool, initialNotebookID: UUID?) {
        var initialText = ""
        var initialImg: Data? = nil
        var initialExt = "png"
        if prefillFromClipboard {
            if let img = ImageOCRService.extractImage(from: .general) {
                initialImg = img.data
                initialExt = img.ext
            }
            initialText = NSPasteboard.general.string(forType: .string) ?? ""
        }
        let view = QuickCaptureCardView(
            initialText: initialText,
            initialImageData: initialImg,
            initialImageExt: initialExt,
            initialNotebookID: initialNotebookID,
            onOpenNotebook: { [weak self] nbID in
                self?.openNotebookWorkspace(notebookID: nbID, focusSubfolderID: nil)
            },
            onCreateNotebook: { [weak self] payload in
                self?.openCreateNotebookCard(initialPayload: payload)
            },
            onClose: { [weak self] in self?.closeCard() }
        )
        presentFloatingCard(rootView: view, size: CGSize(width: 410, height: 326))
        isQuickCaptureOpen = true
    }

    func openSettings() {
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let host = NSHostingController(rootView: SettingsSheetView(onClose: { [weak self] in
            self?.settingsWindow?.close()
        }))
        let win = NSWindow(contentViewController: host)
        win.title = "PaperDrop 偏好设置"
        win.styleMask = [.titled, .closable, .fullSizeContentView]
        win.titlebarAppearsTransparent = true
        win.appearance = NSAppearance(named: .aqua)
        win.isReleasedWhenClosed = false
        win.setContentSize(NSSize(width: 520, height: 500))
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.settingsWindow = win
    }

    func closeCard() {
        cardPanel?.orderOut(nil)
        cardPanel = nil
        isQuickCaptureOpen = false
    }

    private func presentFloatingCard<V: View>(rootView: V, size: CGSize) {
        closeCard()
        let host = NSHostingView(rootView: rootView.environmentObject(store))
        host.appearance = NSAppearance(named: .aqua)

        let screen = overlayPanel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let anchorX = orbScreenCenter.x - size.width - 32
        let resolvedX = anchorX >= visible.minX + 18 ? anchorX : min(orbScreenCenter.x + 32, visible.maxX - size.width - 18)
        let resolvedY = min(max(orbScreenCenter.y - size.height / 2, visible.minY + 18), visible.maxY - size.height - 18)

        let panel = FloatingCardPanel(
            contentRect: CGRect(origin: CGPoint(x: resolvedX, y: resolvedY), size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.onEscape = { [weak self] in self?.closeCard() }
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Always above floating orb overlay so overlayPanel can NEVER block card close buttons!
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // False prevents AppKit window-drag recognizer from swallowing clicks on plain SwiftUI buttons (like ×)!
        panel.isMovableByWindowBackground = false
        panel.appearance = NSAppearance(named: .aqua)
        panel.contentView = host

        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 1
        }
        self.cardPanel = panel
    }

    private func showToast(_ text: String) {
        hideToast()
        let host = NSHostingView(rootView: MilkyToastView(text: text))
        host.appearance = NSAppearance(named: .aqua)
        let fitting = host.fittingSize
        let size = CGSize(width: max(200, min(380, fitting.width + 44)), height: 54)
        let screen = overlayPanel.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let x = min(max(orbScreenCenter.x - size.width / 2, visible.minX + 12), visible.maxX - size.width - 12)
        let y = min(orbScreenCenter.y + 34, visible.maxY - size.height - 12)

        let panel = GooeyOverlayPanel(
            contentRect: CGRect(origin: CGPoint(x: x, y: y), size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = host
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 1
        }
        self.toastPanel = panel
    }

    private func hideToast() {
        toastPanel?.orderOut(nil)
        toastPanel = nil
    }

    func buildContextMenu() -> NSMenu {
        store.reconcileWithDisk(notifyUser: false)
        let menu = NSMenu()
        let quick = NSMenuItem(title: "快速摘录 (⌥Space)", action: #selector(menuQuickCapture), keyEquivalent: "")
        quick.target = self
        menu.addItem(quick)

        let newNB = NSMenuItem(title: "新建文件夹…", action: #selector(menuNewNotebook), keyEquivalent: "n")
        newNB.target = self
        menu.addItem(newNB)

        if !store.notebooks.isEmpty {
            menu.addItem(.separator())
            for nb in store.notebooks {
                let pinMark = nb.isPinnedToRing ? "★ " : ""
                let item = NSMenuItem(title: "\(pinMark)\(nb.name) (\(store.entryCount(in: nb.id)))", action: #selector(menuOpenNotebook(_:)), keyEquivalent: "")
                item.representedObject = nb.id
                item.target = self
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())

        let finder = NSMenuItem(title: "在 Finder 打开默认目录", action: #selector(menuOpenVault), keyEquivalent: "")
        finder.target = self
        menu.addItem(finder)

        let resetPos = NSMenuItem(title: "重置小笔位置", action: #selector(menuResetOrb), keyEquivalent: "")
        resetPos.target = self
        menu.addItem(resetPos)

        let prefs = NSMenuItem(title: "模型与 API 设置…", action: #selector(menuSettings), keyEquivalent: ",")
        prefs.target = self
        menu.addItem(prefs)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "退出 PaperDrop", action: #selector(menuQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        return menu
    }

    @objc private func menuQuickCapture() { openQuickCapture(prefillFromClipboard: false, initialNotebookID: nil) }
    @objc private func menuNewNotebook() { openCreateNotebookCard(initialPayload: nil) }
    @objc private func menuOpenNotebook(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID {
            openNotebookWorkspace(notebookID: id, focusSubfolderID: nil)
        }
    }
    @objc private func menuOpenVault() { store.openVaultInFinder() }
    @objc private func menuResetOrb() { resetOrbPosition() }
    @objc private func menuSettings() { openSettings() }
    @objc private func menuQuit() { NSApp.terminate(nil) }
}
