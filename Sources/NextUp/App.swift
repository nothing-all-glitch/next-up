import AppKit
import NextUpCore
import ServiceManagement
import SwiftUI

@main enum Main {
    static func main() {
        let app = NSApplication.shared
        if let i = CommandLine.arguments.firstIndex(of: "--render") {
            Render.run(Array(CommandLine.arguments[(i + 1)...]))
            return
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Tests keep what they write in a folder of their own.
    private let model = PanelModel(store: Store(folder: value("--store").map { URL(filePath: $0) } ?? Store.folder))
    private static func value(_ name: String) -> String? { CommandLine.arguments.firstIndex(of: name).flatMap { CommandLine.arguments.dropFirst($0 + 1).first } }
    private let sessions = SessionReader()
    private let codex = CodexReader()
    private let notes = NotesReader()
    private let devices = DeviceReader()
    private lazy var day = DayReader(claude: sessions, codex: codex)
    /// When the Mac last woke up. Agents slept too, so their silence starts again.
    private var awake = Date.distantPast { didSet { model.awake = awake } }
    private var seen = DeviceState.unknown
    private var item: NSStatusItem!
    private var window: PanelWindow!
    private let note = NoteModel()
    private var noteWindow: NoteWindow!
    private var noteRun: Task<Void, Never>?
    /// The menu bar tab stands on yellow.
    private var lit = false { didSet { if lit != oldValue { drawIcon() } } }
    private var watcher: Watcher?, codexWatcher: Watcher?
    private var outside: Any?
    private var readings: [String: Reading] = [:]
    private static let sources = ["sessions", "codex", "notes"]
    private var reading = Set<String>(), again = Set<String>()
    /// The files that have changed since the last reading. Nothing means that all of them must be looked at.
    private var touched: Set<String>?
    /// The screen is off, so nobody can see what changes.
    private var resting = false

    // MARK: Being opened

    private static let showName = Notification.Name("nextup.show")
    /// Opened by you, not by login: the panel opens as soon as there is a list to show.
    private var showsWhenReady = false

    /// Opening the app again opens the panel. There is no window or Dock icon that would show it is running.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !model.isOpen { show() }
        return false
    }

    /// Another copy, as new as this one or newer, already runs. It shows its panel and this one leaves.
    private func handsOver() -> Bool {
        guard let id = Bundle.main.bundleIdentifier, let mine = Bundle.main.infoDictionary?["CFBundleVersion"] as? String else { return false }
        let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).contains { a in
            guard a.processIdentifier != ProcessInfo.processInfo.processIdentifier, let u = a.bundleURL else { return false }
            let v = NSDictionary(contentsOf: u.appending(path: "Contents/Info.plist"))?["CFBundleVersion"] as? String ?? "0"
            return v.compare(mine, options: .numeric) != .orderedAscending
        }
        if other { DistributedNotificationCenter.default().postNotificationName(Self.showName, object: nil, userInfo: nil, deliverImmediately: true) }
        return other
    }

    private var openedByLogin: Bool {
        guard let e = NSAppleEventManager.shared().currentAppleEvent, e.eventID == kAEOpenApplication else { return false }
        return e.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    func applicationDidFinishLaunching(_: Notification) {
        if handsOver() { NSApp.terminate(nil); return }
        showsWhenReady = !openedByLogin && !debug && !CommandLine.arguments.contains("--closed")
        DistributedNotificationCenter.default().addObserver(forName: Self.showName, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self, !self.model.isOpen { self.show() } }
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(press)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        window = PanelWindow(PanelStage(model: model) { [weak self] in self?.close() })
        noteWindow = NoteWindow(NoteView(model: note) { [weak self] in self?.show() })
        window.keys = { [weak self] in self?.key($0) ?? false }
        window.swiped = { [weak self] in self?.model.swipe($0, began: $1, ended: $2) ?? false }
        model.follow = { [weak self] url in
            NSWorkspace.shared.open(url)
            self?.close()
        }
        model.options = { [weak self] in self?.menu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil) }
        model.wantsDay = { [weak self] in self?.refresh("day") }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.awake = Date(); self?.rest(false) }
        }
        for (name, off) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.rest(off) } }
        }
        model.changed = { [weak self] in self?.drawIcon() }
        drawIcon()
        watcher = Watcher(Watcher.claudeFolders()) { [weak self] files in Task { @MainActor in self?.touch(files); self?.refresh("sessions") } }
        codexWatcher = Watcher(Watcher.codexFolders()) { [weak self] _ in Task { @MainActor in self?.refresh("codex") } }
        refreshAll()
        tick()
        if debug { listen() }
    }

    // MARK: Reading

    /// Changes arrive by themselves. This catches the slow ones: waits growing, notes edited, processes gone.
    /// The closed panel shows only a number, so once a minute is enough for it.
    private func tick() {
        clock?.invalidate()
        beats = 0
        guard !resting else { return }
        let open = model.isOpen
        clock = .scheduledTimer(withTimeInterval: open ? 10 : 60, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                beats += 1
                let minute = !open || beats.isMultiple(of: 6)
                if minute { touched = nil }
                refresh("sessions")
                refresh("codex")
                if open { refresh("devices") }
                if open ? minute : beats.isMultiple(of: 10) { refresh("notes") }
                if model.today { refresh("day") }
            }
        }
        clock?.tolerance = open ? 2 : 10
    }
    private var clock: Timer?
    private var beats = 0

    private func rest(_ off: Bool) {
        guard off != resting else { return }
        resting = off
        tick()
        if !off { refreshAll() }
    }

    private func touch(_ files: Set<String>?) {
        if let files { touched?.formUnion(files) } else { touched = nil }
    }

    private let debug = CommandLine.arguments.contains("--debug")
    /// Counts openings and closings, so an old closing can't hide a new panel.
    private var folding = 0
    private var iconRun: Task<Void, Never>?
    private var iconShown: (count: String, level: CGFloat, working: Bool, lit: Bool)?

    private func refreshAll() {
        touched = nil
        for s in Self.sources + ["devices"] { refresh(s) }
    }

    private var dayAt = Date.distantPast

    /// One read of a source at a time. A change during a read asks for one more.
    private func refresh(_ source: String) {
        guard !resting else { return }
        guard reading.insert(source).inserted else { again.insert(source); return }
        let steps = model.isOpen, awake = awake, changed = touched
        if source == "sessions" { touched = [] }
        Task {
            switch source {
            case "notes": readings[source] = await notes.read()
            case "codex": readings[source] = await codex.read(awake: awake)
            case "devices": seen = await devices.read()
            case "day": model.day(await day.read(), at: Date()); dayAt = Date()
            default: readings[source] = await sessions.read(steps: steps, awake: awake, changed: changed)
                // A few seconds are less than the width of a line there.
                if model.today, Date().timeIntervalSince(dayAt) > 5 { refresh("day") }
            }
            // Wait for Claude's sessions, so the first list isn't missing the most important part.
            if readings["sessions"] != nil { model.show(Snapshot(Self.sources.compactMap { readings[$0] }, devices: seen), at: Date()) }
            if model.loaded, showsWhenReady { showsWhenReady = false; if !model.isOpen { show() } }
            // Busy sessions write often. Half a second between reads is still quick.
            try? await Task.sleep(for: .milliseconds(400))
            reading.remove(source)
            if again.remove(source) != nil { refresh(source) }
        }
    }

    private func drawIcon() {
        let (n, cantTell, working) = model.badge, count = n > 0 ? "\(n)" : cantTell ? "?" : ""
        let new = (count: count, level: CGFloat(count.isEmpty ? 7 : 0), working: working, lit: lit)
        let old = iconShown
        guard old == nil || old! != new else { return }
        iconShown = new
        item.button?.setAccessibilityLabel("Next Up, " + (n > 0 ? "\(n) stopped" : cantTell ? "can’t read Claude sessions" : "no agent stopped"))
        iconRun?.cancel()
        guard Motion.on, let old, old.count != new.count else { item.button?.image = StatusIcon.image(count: new.count, level: new.level, lit: lit); return }
        // The water settles and the icon gives a small jump. Then it rests, because a menu bar icon that never stops
        // moving costs battery all day.
        iconRun = frames(1.4) { [self] t, part in
            let p = min(1, Elastic.progress(t, response: 0.7))
            let jump = t < 0.46 ? 0.16 * sin(t / 0.46 * .pi) : 0
            let level = old.level + (new.level - old.level) * p
            return StatusIcon.image(count: level < 1 ? new.count : "", level: max(0, level), phase: (1 - pow(1 - part, 2)) * 1.5, scale: 1 + jump, lit: lit)
        }
    }

    /// Two hops, so that the eye finds the tab.
    private func hop() {
        guard Motion.on, let now = iconShown else { return }
        iconRun?.cancel()
        iconRun = frames(0.92) { [self] t, _ in
            let k = t.truncatingRemainder(dividingBy: 0.46) / 0.46, up = sin(k * .pi)
            return StatusIcon.image(count: now.count, level: now.level, scale: 1 + 0.12 * up, lit: lit, drop: 3 * sin(k * 2 * .pi) * (1 - k * 0.5))
        }
    }

    /// Redraws the icon for a while, then leaves it as it should be.
    private func frames(_ length: Double, _ draw: @escaping (Double, Double) -> NSImage) -> Task<Void, Never> {
        Task {
            let from = Date()
            while !Task.isCancelled {
                let t = Date().timeIntervalSince(from)
                guard t < length else { break }
                item.button?.image = draw(t, t / length)
                try? await Task.sleep(for: .milliseconds(33))
            }
            if !Task.isCancelled, let i = iconShown { item.button?.image = StatusIcon.image(count: i.count, level: i.level, lit: i.lit) }
        }
    }

    /// For testing without a mouse: commands from scripts/poke.swift, only when started with --debug.
    private func listen() {
        DistributedNotificationCenter.default().addObserver(forName: .init("nextup.debug"), object: nil, queue: .main) { [weak self] n in
            let words = (n.object as? String ?? "").split(separator: " ").map(String.init)
            MainActor.assumeIsolated { self?.obey(words) }
        }
    }

    private func obey(_ words: [String]) {
        guard let first = words.first else { return }
        switch first {
        case "toggle": press()
        case "pick": Place(rawValue: words[1]).map(model.pick)
        case "down": model.moveOpen(1)
        case "later": model.putOffOpen()
        case "undo": model.undo()
        case "today": model.flip()
        case "teach": teachAgain()
        case "close": close()
        case "noteshot": Render.picture(of: noteWindow.contentView!, to: words[1])
        case "notefilm": Render.film(noteWindow.contentView!, to: words[1], seconds: Double(words[2]) ?? 1) { [weak self] in self?.obey(Array(words.dropFirst(3))) }
        case "iconshot": try? item.button?.image?.tiffRepresentation?.write(to: URL(filePath: words[1]))
        case "note": note.isUp ? show() : ()
        // What macOS says when the screen goes off and on.
        case "screen": NSWorkspace.shared.notificationCenter.post(name: words.last == "off" ? NSWorkspace.screensDidSleepNotification : NSWorkspace.screensDidWakeNotification, object: nil)
        case "look": model.look(words.count > 1 ? CGPoint(x: Double(words[1]) ?? 0, y: 200) : nil)
        case "kick": model.kick(480, at: Date())
        case "key", "click", "drag", "scroll", "move":
            if first == "scroll" { model.hovered = model.mine.first?.id }
            Hands.act(words, in: window)
        case "state": print("open row \(model.mine.firstIndex { $0.id == model.open }.map { $0 + 1 } ?? 0) of \(model.mine.count) | later \(model.laterCount) | \(model.today ? "today, \(model.lanes.count) lanes, look \(model.look.map { Times.at($0, $0) } ?? "-"), picked \(model.lanes.firstIndex { $0.id == model.picked } ?? -1)" : "\(model.place)") | \(model.isOpen ? "shown" : "closed") | lesson \(model.lessonIsOn ? "on" : "over"), \(model.teaching ? "teaching" : "-"), lit \(lit), note \(noteWindow.isVisible && note.isUp) | tab in menu bar \(item.isVisible) seen \(item.button?.window?.occlusionState.contains(.visible) ?? false)")
        case "pull": model.pull(model.mine[0].id, CGFloat(Double(words[1]) ?? 0))
        case "release": model.release()
        case "swipe":
            // The way a hand does it: 30 small steps, then let go.
            for i in 0...30 { DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.012) { [self] in i < 30 ? model.pull(model.mine[0].id, CGFloat(i) / 29 * CGFloat(Double(words[1]) ?? 0)) : model.release() } }
        case "shot": Render.picture(of: window.contentView!, to: words[1])
        case "film": Render.film(window.contentView!, to: words[1], seconds: Double(words[2]) ?? 1) { [weak self] in self?.obey(Array(words.dropFirst(3))) }
        case "cross", "clear", "stop":
            // Pretends that agents got their answers, or that one stopped. The next real reading puts it back.
            var s = model.shown
            if first == "stop", !s.working.isEmpty {
                let w = s.working.removeFirst()
                s.items.insert(TurnItem(id: "claude:\(w.session):test", kind: .agent, place: .mac, project: w.project, ask: "Is this the right way round?", detail: "A test.", since: Date(), opens: nil, session: w.session), at: s.items.filter { $0.kind == .agent }.count)
            }
            while first != "stop", let i = s.items.firstIndex(where: { $0.kind == .agent }), let id = s.items[i].session {
                let was = s.items.remove(at: i)
                s.working.append(WorkingAgent(session: id, project: was.project, doing: "Going on with your answer", since: Date(), opens: nil))
                if first == "cross" { break }
            }
            model.show(s, at: Date())
        default: break
        }
        print("\(first) window \(window.windowNumber) frame \(window.frame) icon \(item.button?.window?.frame ?? .zero) stops \(model.stops) \(model.place) badge \(model.badge.stops)")
        fflush(stdout)
    }

    // MARK: Opening and closing

    @objc private func press() {
        if NSApp.currentEvent?.type == .rightMouseDown, let b = item.button {
            close(quietly: true)
            menu().popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.maxY + 6), in: b)
            return
        }
        model.foundTab()
        model.isOpen ? close() : show()
    }

    private func menu() -> NSMenu {
        let m = NSMenu()
        let login = m.addItem(withTitle: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        m.addItem(withTitle: "Show Me Where It Lives", action: #selector(teachAgain), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Quit Next Up", action: #selector(quit), keyEquivalent: "q")
        for i in m.items { i.target = self }
        return m
    }

    @objc private func toggleLogin() {
        let s = SMAppService.mainApp
        do { try s.status == .enabled ? s.unregister() : s.register() } catch {
            let a = NSAlert()
            a.messageText = "macOS didn’t change that"
            a.informativeText = "\(error.localizedDescription) You can also add Next Up in System Settings, under General, Login Items."
            a.runModal()
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    /// Where the panel and the note hang from. Without a place in the menu bar, that is the top right corner.
    private func anchor() -> (icon: NSRect, screen: NSScreen, hasRoom: Bool)? {
        guard let screen = item.button?.window?.screen ?? NSScreen.main else { return nil }
        let corner = NSRect(x: screen.visibleFrame.maxX - 60, y: screen.visibleFrame.maxY, width: 40, height: 24)
        guard let icon = item.button?.window?.frame, icon.width > 0, screen.frame.intersects(icon), !CommandLine.arguments.contains("--no-room") else { return (corner, screen, false) }
        // A full menu bar pushes tabs under the notch, where nobody can see them.
        if let right = screen.auxiliaryTopRightArea, icon.midX < right.minX, screen.auxiliaryTopLeftArea.map({ icon.midX > $0.maxX }) ?? true { return (corner, screen, false) }
        return (icon, screen, true)
    }

    /// Tests run beside the screen and leave the keyboard alone.
    private let aside = CommandLine.arguments.contains("--aside")

    private func show() {
        guard let (icon, screen, hasRoom) = anchor() else { return }
        rest(false)
        hideNote(now: true)
        let area = screen.visibleFrame, m = PanelStage.margin, w = PanelView.width
        let x = min(max(icon.midX - w / 2, area.minX + 8), area.maxX - w - 8)
        let top = min(icon.minY, area.maxY)
        window.setFrame(NSRect(x: aside ? -6000 : x - m, y: area.minY, width: w + 2 * m, height: top - area.minY), display: false)
        model.icon = CGRect(x: icon.minX - x, y: 0, width: icon.width, height: 18)
        model.hasRoom = hasRoom
        model.opening(maxHeight: top - area.minY - PanelStage.gap - 16)
        tick()
        lit = model.teaching
        folding += 1
        if Motion.on {
            // Caught while still folding, it turns round where it is.
            if !window.isVisible { model.unfolded = 0 }
            aside ? window.orderFrontRegardless() : window.makeKeyAndOrderFront(nil)
            DispatchQueue.main.async { [self] in
                withAnimation(.spring(response: 0.49, dampingFraction: 0.76)) { model.unfolded = 1 }
                model.kick(300, at: Date().addingTimeInterval(0.15))
            }
        } else {
            model.unfolded = 1
            aside ? window.orderFrontRegardless() : window.makeKeyAndOrderFront(nil)
        }
        if !aside, !lit { item.button?.highlight(true) }
        DispatchQueue.main.async { [weak self] in if let self, !aside, !lit, model.isOpen { item.button?.highlight(true) } }
        if !aside, outside == nil { outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        } }
        refreshAll()
        // The first read of the day takes a moment, so it is done before you ask for it.
        refresh("day")
    }

    /// `again` shows where the app lives, whether or not you know. `quietly` never does.
    private func close(again: Bool = false, quietly: Bool = false) {
        guard model.isOpen else { return }
        let teach = again || (model.lessonIsOn && !quietly)
        model.closing()
        tick()
        folding += 1
        if teach { lit = true }
        let mine = folding
        let gone = { [weak self] in
            guard let self, folding == mine else { return }
            window.orderOut(nil)
            model.hidden()
            if teach { point(counts: !again) } else { lit = false }
        }
        if Motion.on {
            // Slow enough for the eye to follow it up into the tab.
            withAnimation(teach ? .timingCurve(0.45, 0, 0.25, 1, duration: 0.7) : .timingCurve(0.5, 0, 0.85, 0.5, duration: 0.23)) { model.unfolded = 0 } completion: { gone() }
        } else { gone() }
        item.button?.highlight(false)
        if let outside { NSEvent.removeMonitor(outside) }
        outside = nil
    }

    // MARK: Showing where it lives

    @objc private func teachAgain() { if model.isOpen { close(again: true) } else { point(counts: false) } }

    /// The tab hops on yellow, and a note under it says that the app is here.
    private func point(counts: Bool) {
        guard let (icon, screen, hasRoom) = anchor() else { return }
        if counts { model.taught() }
        noteRun?.cancel()
        lit = true
        hop()
        let w = NoteView.size.width, m = NoteView.margin
        let x = min(max(icon.midX - w / 2, screen.visibleFrame.minX + 8), screen.visibleFrame.maxX - w - 8)
        let height = NoteView.arrow + NoteView.size.height + m
        note.hasRoom = hasRoom
        note.tip = icon.midX - x
        noteWindow.setFrame(NSRect(x: aside ? -6000 : x - m, y: min(icon.minY, screen.visibleFrame.maxY) - 1 - height, width: w + 2 * m, height: height), display: false)
        noteWindow.orderFrontRegardless()
        DispatchQueue.main.async { [note] in withAnimation(Motion.on ? .spring(response: 0.38, dampingFraction: 0.7) : nil) { note.isUp = true } }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: hasRoom ? "Next Up is up here, in the menu bar." : "There is no room for Next Up in the menu bar. Open it with Command Space.", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        noteRun = Task {
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { hideNote() }
        }
    }

    private func hideNote(now: Bool = false) {
        noteRun?.cancel()
        noteRun = nil
        guard noteWindow.isVisible else { return }
        lit = false
        guard Motion.on, !now else { note.isUp = false; noteWindow.orderOut(nil); return }
        withAnimation(.easeOut(duration: 0.25)) { note.isUp = false } completion: { [weak self] in
            if let self, !note.isUp { noteWindow.orderOut(nil) }
        }
    }

    private func key(_ e: NSEvent) -> Bool {
        let cmd = e.modifierFlags.contains(.command)
        switch e.specialKey {
        case .downArrow: model.moveOpen(1)
        case .upArrow: model.moveOpen(-1)
        case .leftArrow: model.today ? model.lookOn(-1) : model.step(-1)
        case .rightArrow: model.today ? model.lookOn(1) : model.step(1)
        case .carriageReturn, .enter: model.goOpen()
        default:
            switch e.charactersIgnoringModifiers {
            case "\u{1b}": model.today ? model.flip() : close()
            case "d" where !cmd: model.flip()
            case "1" where !cmd: model.pick(.mac)
            case "2" where !cmd: model.pick(.headset)
            case "3" where !cmd: model.pick(.phone)
            case "t" where !cmd: model.putOffOpen()
            case "z": model.undo()
            default: return false
            }
        }
        return true
    }
}
