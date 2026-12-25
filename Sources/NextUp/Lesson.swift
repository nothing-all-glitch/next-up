import SwiftUI

/// The note under the menu bar tab that says where Next Up went.
struct NoteView: View {
    static let size = CGSize(width: 234, height: 66)
    static let margin: CGFloat = 28
    static let arrow: CGFloat = 8
    var model: NoteModel
    var open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(model.hasRoom ? "Next Up is up here." : "There’s no room for its tab.").fontWeight(.bold)
            Text(model.hasRoom ? "Click the tab to open it again." : "Open it with Cmd+Space.")
        }
        .font(.system(size: 14)).lineHeight(.exact(points: 19))
        .foregroundStyle(Palette.light.ink)
        .padding(.horizontal, 14)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .leading)
        .background { Bubble(tip: model.hasRoom ? model.tip : nil).fill(Palette.light.strong.field).shadow(color: .black.opacity(0.28), radius: 10, y: 4) }
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .offset(y: model.isUp ? 0 : -10)
        .opacity(model.isUp ? 1 : 0)
        .padding(EdgeInsets(top: Self.arrow, leading: Self.margin, bottom: Self.margin, trailing: Self.margin))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

@Observable final class NoteModel {
    var isUp = false
    var hasRoom = true
    /// Where the tab is, from the note's left side.
    var tip: CGFloat = 117
}

/// A rounded box with a point on top.
nonisolated struct Bubble: Shape {
    var tip: CGFloat?
    func path(in r: CGRect) -> Path {
        let box = Path(roundedRect: r, cornerRadius: 11, style: .continuous)
        guard let tip else { return box }
        return box.union(Point().path(in: CGRect(x: tip - 11, y: -8, width: 22, height: 9)))
    }
}

/// The small point by which the note, and at first the panel, hangs from the tab.
nonisolated struct Point: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.minX, y: r.maxY))
            p.addQuadCurve(to: CGPoint(x: r.midX - 1.5, y: r.minY + 1), control: CGPoint(x: r.midX - 5, y: r.maxY - 1))
            p.addQuadCurve(to: CGPoint(x: r.midX + 1.5, y: r.minY + 1), control: CGPoint(x: r.midX, y: r.minY - 0.5))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY), control: CGPoint(x: r.midX + 5, y: r.maxY - 1))
            p.closeSubpath()
        }
    }
}

final class NoteWindow: NSPanel {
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
    override var canBecomeKey: Bool { false }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}
