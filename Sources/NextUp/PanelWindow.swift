import AppKit
import NextUpCore
import SwiftUI

/// A window without a frame. It covers a strip of the screen, and only the panel inside it can be seen or clicked.
final class PanelWindow: NSPanel {
    var keys: (NSEvent) -> Bool = { _ in false }

    init(_ view: some View) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = .popUpMenu
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        animationBehavior = .none
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        host.safeAreaRegions = []
        contentView = host
    }

    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
    override func sendEvent(_ e: NSEvent) {
        // A sideways swipe with two fingers moves a row. Everything else scrolls as usual.
        if e.type == .scrollWheel, swipe(e) { return }
        super.sendEvent(e)
    }
    var swiped: (CGFloat, Bool, Bool) -> Bool = { _, _, _ in false }
    private enum Way { case undecided, sideways, other }
    private var way = Way.other

    private func swipe(_ e: NSEvent) -> Bool {
        if e.phase.contains(.began) { way = .undecided }
        if !e.momentumPhase.isEmpty || e.phase.isEmpty { return way == .sideways && !e.momentumPhase.isEmpty }
        let dx = e.isDirectionInvertedFromDevice ? e.scrollingDeltaX : -e.scrollingDeltaX
        if way == .undecided, abs(dx) + abs(e.scrollingDeltaY) > 0 {
            way = dx > abs(e.scrollingDeltaY) && swiped(0, true, false) ? .sideways : .other
        }
        guard way == .sideways else { return false }
        return swiped(dx, false, e.phase.contains(.ended) || e.phase.contains(.cancelled))
    }

    override func keyDown(with event: NSEvent) { if !keys(event) { super.keyDown(with: event) } }
}

/// The panel on its strip of screen, with its shadow.
struct PanelStage: View {
    static let margin: CGFloat = 48
    /// Between the menu bar and the panel.
    static let gap: CGFloat = 6
    @Environment(\.colorScheme) private var scheme
    var model: PanelModel
    var close: () -> Void

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear.contentShape(Rectangle()).onTapGesture(perform: close)
            let shape = Unfolding(open: model.unfolded, icon: model.icon)
            PanelView(model: model)
                .clipShape(shape)
                .overlay { shape.stroke(.black.opacity(0.35), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.32), radius: 22, y: 12)
                .overlay(alignment: .topLeading) {
                    // At first it visibly hangs from its tab.
                    if model.teaching, model.hasRoom {
                        Point().fill(PanelView.side(model, scheme == .dark ? .dark : .light).head).frame(width: 24, height: 8)
                            .offset(x: model.icon.midX - 12, y: -7).opacity(model.unfolded)
                    }
                }
                .offset(y: (model.unfolded - 1) * 16)
                .padding(.top, Self.gap)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Followed over the whole window, so that leaving the lanes in any direction is noticed.
        .onContinuousHover(coordinateSpace: .global) { if case .active(let at) = $0 { model.pointer(at) } else { model.look(nil) } }
    }
}

/// The outline of the panel as it unfolds from the menu bar icon.
nonisolated struct Unfolding: Shape {
    var open: CGFloat, icon: CGRect
    var animatableData: CGFloat { get { open } set { open = newValue } }
    func path(in r: CGRect) -> Path {
        let t = min(max(open, 0), 1)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
        let left = mix(icon.minX + 8, 0), right = mix(icon.maxX - 8, r.width)
        return Path(roundedRect: CGRect(x: left, y: 0, width: right - left, height: mix(18, r.height)), cornerRadius: mix(8, 14), style: .circular)
    }
}
