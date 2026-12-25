import AppKit
import NextUpCore
import SwiftUI

/// Draws the panel to a picture, with invented content: `NextUp --render out.png [--scene] [--dark] [--place headset] [--empty] [--quiet] [--today [--look 300]]`
/// `--scene` puts it under a piece of menu bar, for the README. `--live` shows your own sessions instead.
enum Render {
    static func run(_ args: [String]) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        if args.contains("--appicon") { appIcon(to: args[0]); exit(0) }
        if args.contains("--icons") { icons(to: args[0]); exit(0) }
        let model = PanelModel(store: Store(folder: FileManager.default.temporaryDirectory.appending(path: "nextup-render-\(ProcessInfo.processInfo.processIdentifier)")))
        model.onScreen = true
        Task {
            var s = Sample.snapshot, now = Sample.now
            if args.contains("--live") { now = Date(); s = Snapshot([await SessionReader().read(now: now), await CodexReader().read(now: now), await NotesReader().read(now: now)], devices: await DeviceReader().read()) }
            if args.contains("--quiet") { s.working[0].quiet = Sample.at(14) }
            if args.contains("--empty") { s.items.removeAll { $0.kind == .agent }; s.working = [] }
            if args.contains("--broken") { s.items.removeAll { $0.kind == .agent }; s.working = []; s.problems = ["Can’t read Claude sessions"] }
            model.show(s, at: now)
            if let i = args.firstIndex(of: "--place"), let p = Place(rawValue: args[i + 1]) { model.pick(p) }
            if let i = args.firstIndex(of: "--height"), let h = Double(args[i + 1]) { model.opening(maxHeight: h) }
            if args.contains("--today") {
                model.day(args.contains("--live") ? await DayReader().read(now: now) : args.contains("--empty") ? [] : Sample.lanes, at: now)
                model.flip()
                if let i = args.firstIndex(of: "--look"), let x = Double(args[i + 1]) { model.look(CGPoint(x: x, y: 200)) }
            }
            if args.contains("--know") { model.taught(); model.foundTab() }
            let view = NSHostingView(rootView: Scene(model: model, framed: args.contains("--scene")))
            let w = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 440, height: 1000), styleMask: .borderless, backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: args.contains("--dark") ? .darkAqua : .aqua)
            w.contentView = view
            w.setContentSize(view.fittingSize)
            view.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(args.contains("--today") ? 1800 : 400))
            w.setContentSize(view.fittingSize)
            picture(of: view, to: args[0])
            let size = view.bounds.size
            print("\(Int(size.width)) x \(Int(size.height))")
            exit(0)
        }
        NSApplication.shared.run()
    }
}

extension Render {
    /// The app's own icon: the yellow tab, and the white side giving way under it.
    static func appIcon(to path: String) {
        let p = Palette.light
        let above = Path { q in
            q.move(to: .zero)
            q.addLine(to: CGPoint(x: 824, y: 0))
            q.addLine(to: CGPoint(x: 824, y: 560))
            q.addQuadCurve(to: CGPoint(x: 0, y: 560), control: CGPoint(x: 412, y: 690))
            q.closeSubpath()
        }
        let tab = Path { q in
            q.move(to: CGPoint(x: 0, y: 330))
            q.addCurve(to: CGPoint(x: 96, y: 246), control1: CGPoint(x: 62, y: 330), control2: CGPoint(x: 96, y: 300))
            q.addLine(to: CGPoint(x: 96, y: 220))
            q.addArc(tangent1End: CGPoint(x: 96, y: 130), tangent2End: CGPoint(x: 200, y: 130), radius: 84)
            q.addArc(tangent1End: CGPoint(x: 480, y: 130), tangent2End: CGPoint(x: 480, y: 230), radius: 84)
            q.addLine(to: CGPoint(x: 480, y: 246))
            q.addCurve(to: CGPoint(x: 576, y: 330), control1: CGPoint(x: 480, y: 300), control2: CGPoint(x: 514, y: 330))
            q.addLine(to: CGPoint(x: 824, y: 330))
            q.addLine(to: CGPoint(x: 824, y: 824))
            q.addLine(to: CGPoint(x: 0, y: 824))
            q.closeSubpath()
        }
        let art = ZStack(alignment: .top) {
            Rectangle().fill(p.base)
            above.fill(p.strong.head)
            tab.intersection(above).fill(p.strong.field)
            RoundedRectangle(cornerRadius: 27).fill(p.ink).frame(width: 470, height: 54).position(x: 331, y: 440)
        }
        .frame(width: 824, height: 824)
        .clipShape(RoundedRectangle(cornerRadius: 185, style: .continuous))
        .frame(width: 1024, height: 1024)
        let r = ImageRenderer(content: art)
        guard let c = r.cgImage else { return }
        try? NSBitmapImageRep(cgImage: c).representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
    }

    /// The menu bar icon in its states, six times as large, on a light and a dark menu bar.
    static func icons(to path: String) {
        let all: [(String, CGFloat, CGFloat)] = [("6", 0, 1), ("12", 0, 1), ("6", 0, 1.16), ("", 3.5, 1), ("", 7, 1), ("?", 0, 1)]
        let k = 6.0, w = 28.0 * k, h = 22.0 * k
        let sheet = NSImage(size: NSSize(width: w * Double(all.count), height: h * 2), flipped: false) { _ in
            for (row, ink) in [NSColor.white, .black].enumerated() {
                (row == 0 ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.9, alpha: 1)).setFill()
                NSRect(x: 0, y: Double(row) * h, width: w * Double(all.count), height: h).fill()
                for (n, i) in all.enumerated() {
                    let icon = StatusIcon.image(count: i.0, level: i.1, phase: 0.2, scale: i.2)
                    let tinted = NSImage(size: NSSize(width: w, height: h), flipped: false) { r in
                        icon.draw(in: r)
                        ink.set()
                        r.fill(using: .sourceAtop)
                        return true
                    }
                    tinted.draw(in: NSRect(x: Double(n) * w, y: Double(row) * h, width: w, height: h))
                }
            }
            return true
        }
        if let t = sheet.tiffRepresentation { try? NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:])?.write(to: URL(filePath: path)) }
    }

    static func bitmap(of view: NSView, scale: CGFloat = 2) -> NSBitmapImageRep {
        let size = view.bounds.size
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    static func picture(of view: NSView, to path: String) {
        try? bitmap(of: view).representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
    }

    /// Takes pictures of a movement as it runs, then saves them, named by the time in milliseconds.
    static func film(_ view: NSView, to folder: String, seconds: Double, start: () -> Void) {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let from = Date()
        start()
        Task {
            var frames: [(Int, NSBitmapImageRep)] = []
            while Date().timeIntervalSince(from) < seconds {
                frames.append((Int(Date().timeIntervalSince(from) * 1000), bitmap(of: view, scale: 1)))
                try? await Task.sleep(for: .milliseconds(12))
            }
            for (ms, f) in frames { try? f.representation(using: .png, properties: [:])?.write(to: URL(filePath: "\(folder)/\(String(format: "%05d", ms)).png")) }
            print("filmed \(frames.count)")
            fflush(stdout)
        }
    }
}

/// Sends the window the same events that a hand would, for testing.
enum Hands {
    static func act(_ words: [String], in w: PanelWindow) {
        let n = words.dropFirst().compactMap(Double.init)
        // Points from the top left of the panel.
        func at(_ x: Double, _ y: Double) -> NSPoint { NSPoint(x: PanelStage.margin + x, y: w.frame.height - PanelStage.gap - y) }
        func mouse(_ t: NSEvent.EventType, _ p: NSPoint) {
            w.sendEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        func after(_ s: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: f) }
        switch words[0] {
        case "key":
            let keys: [String: (UInt16, String)] = ["down": (125, "\u{F701}"), "up": (126, "\u{F700}"), "left": (123, "\u{F702}"), "right": (124, "\u{F703}"), "esc": (53, "\u{1b}"), "t": (17, "t"), "z": (6, "z"), "2": (19, "2"), "d": (2, "d")]
            guard let (code, s) = keys[words[1]] else { return }
            w.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!)
        case "move":
            // SwiftUI follows the pointer with tracking areas, so the view that owns them gets the event.
            let e = NSEvent.mouseEvent(with: .mouseMoved, location: at(n[0], n[1]), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
            func areas(_ v: NSView) -> [NSTrackingArea] { v.trackingAreas + v.subviews.flatMap(areas) }
            let all = w.contentView.map(areas) ?? []
            for a in all { (a.owner as? NSResponder)?.mouseEntered(with: e); (a.owner as? NSResponder)?.mouseMoved(with: e) }
            NSApp.sendEvent(e)
        case "click":
            mouse(.leftMouseDown, at(n[0], n[1]))
            after(0.05) { mouse(.leftMouseUp, at(n[0], n[1])) }
        case "drag":
            mouse(.leftMouseDown, at(n[0], n[1]))
            for i in 1...12 { after(Double(i) * 0.015) { mouse(.leftMouseDragged, at(n[0] + n[2] * Double(i) / 12, n[1])) } }
            after(0.22) { mouse(.leftMouseUp, at(n[0] + n[2], n[1])) }
        default:
            // Made events never count as "natural" scrolling, so moving the fingers right is negative here.
            for i in 0...13 {
                after(Double(i) * 0.015) {
                    guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: i == 13 ? 0 : -Int32(n[0] / 12), wheel3: 0) else { return }
                    e.setIntegerValueField(.scrollWheelEventScrollPhase, value: i == 0 ? 1 : i == 13 ? 4 : 2)
                    if let s = NSEvent(cgEvent: e) { w.sendEvent(s) }
                }
            }
        }
    }
}

/// The panel alone, or under a piece of menu bar.
private struct Scene: View {
    var model: PanelModel
    var framed: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if framed {
            let dark = scheme == .dark, shape = RoundedRectangle(cornerRadius: 14)
            VStack(spacing: PanelStage.gap) {
                ZStack {
                    Image(nsImage: StatusIcon.image(count: model.stops > 0 ? "\(model.stops)" : "", level: model.stops > 0 ? 0 : 7)).renderingMode(.template)
                    Text(Sample.now.formatted(.dateTime.weekday().day().month().hour().minute().locale(Locale(identifier: "en_GB")))).font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 16)
                }
                .frame(height: 28)
                .background(dark ? Color.black.opacity(0.35) : .white.opacity(0.45))
                PanelView(model: model).clipShape(shape).overlay { shape.stroke(.black.opacity(0.3), lineWidth: 0.5) }
                    .shadow(color: .black.opacity(0.3), radius: 22, y: 12)
                    .padding(.bottom, 44)
            }
            .frame(width: PanelView.width + 120)
            .background(dark ? Color(hex: 0x35424C) : Color(hex: 0xB9CBD6))
            .clipShape(RoundedRectangle(cornerRadius: 16))
        } else { PanelView(model: model) }
    }
}

/// Invented content. No real session belongs in here.
enum Sample {
    static let now = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 14, minute: 20))!
    static func at(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
    static func agent(_ id: String, _ m: Double, _ project: String, _ ask: String, _ detail: String, _ maker: Maker = .claude) -> TurnItem {
        TurnItem(id: "claude:\(id)", kind: .agent, place: .mac, project: project, ask: ask, detail: detail, since: at(m), opens: nil, session: id, maker: maker)
    }
    static func note(_ id: String, _ p: Place, _ days: Double, _ project: String, _ ask: String, _ detail: String) -> TurnItem {
        TurnItem(id: "note:\(id)", kind: .note, place: p, project: project, ask: ask, detail: detail, since: at(days * 1440 + 5), opens: nil)
    }
    static func worker(_ id: String, _ m: Double, _ project: String, _ doing: String, _ background: Background? = nil) -> WorkingAgent {
        var a = WorkingAgent(session: id, project: project, doing: doing, since: at(m), opens: nil)
        a.background = background
        return a
    }
    static let snapshot = Snapshot([Reading(items: [
        agent("bread", 134, "Bread Timer", "Should the alarm ring until someone taps it?", "The new alarm works on the test phone. Asked in “Alarm sounds”."),
        agent("choir", 41, "Choir Website", "Which photo should go at the top of the page?", "Three photos are ready. Asked in “New home page”."),
        agent("garden", 6, "Garden Map", "Delete the 14 plants that are on the map twice?", "Nothing is deleted yet. Asked in “Clean up the plant list”."),
        agent("tide", 2, "Tide Table", "Merge the new chart?", "All checks pass. Asked in “Weekly chart”.", .codex),
        note("choir", .mac, 3, "Choir Website", "Write a few lines about the spring concert", "Written in STATE.md."),
        note("boats1", .headset, 2, "Paper Boats VR", "Steer a boat through the storm and see if it feels right", "2 more on the list. Written in STATE.md."),
        note("museum", .headset, 5, "Pocket Museum", "Read the signs from where you stand", "Written in STATE.md."),
        note("bread", .phone, 1, "Bread Timer", "Try the alarm with the screen locked", "Written in STATE.md."),
    ], working: [
        worker("boats", 18, "Paper Boats VR", "Building the storm level"),
        worker("recipes", 12, "Recipe Box", "Command running: Shrink the photos", .commands(1)),
        worker("museum", 5, "Pocket Museum", "2 helpers working", .helpers(2)),
    ])], devices: .seen([Device(name: "Quest 3", place: .headset, link: .wifi, ready: true)]))

    /// A day with everything in it: long work, short breaks, a silence, open questions and a session that is over.
    static let lanes: [Lane] = {
        let end = now
        func lane(_ id: String, _ project: String, _ title: String, _ past: [(Stretch.Kind, Double, Double)], _ maker: Maker = .claude) -> Lane {
            Lane(session: id, project: project, title: title, opens: nil, maker: maker, past: past.map { p in Stretch(p.0, end.addingTimeInterval(-p.1 * 60), end.addingTimeInterval(-p.2 * 60)) })
        }
        return [
            lane("bread", "Bread Timer", "Alarm sounds", [(.work, 318, 262), (.wait, 262, 240), (.work, 240, 134)]),
            lane("boats", "Paper Boats VR", "Storm level", [(.work, 296, 214), (.quiet, 214, 190), (.work, 190, 120), (.wait, 120, 76), (.work, 76, 18)]),
            lane("letters", "Old Letters", "Read the scanned pages", [(.work, 262, 176)]),
            lane("choir", "Choir Website", "New home page", [(.work, 205, 150), (.wait, 150, 118), (.work, 118, 41)]),
            lane("recipes", "Recipe Box", "Smaller photos", [(.work, 96, 58), (.work, 40, 12)]),
            lane("garden", "Garden Map", "Clean up the plant list", [(.work, 62, 6)]),
            lane("museum", "Pocket Museum", "Signs for every room", [(.work, 47, 5)]),
            lane("tide", "Tide Table", "Weekly chart", [(.work, 33, 2)], .codex),
        ]
    }()
}
