import Cocoa
import ServiceManagement

// The `slot` CLI ships inside the app bundle; fall back to a copy installed in ~/.slotd/bin.
let slotBin: String = {
    if let p = Bundle.main.path(forResource: "slot", ofType: nil) { return p }
    return NSString(string: "~/.slotd/bin/slot").expandingTildeInPath
}()
let cliLink = NSString(string: "~/.local/bin/slot").expandingTildeInPath

func slot(_ args: [String]) -> Data {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = ["python3", slotBin] + args
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = "/usr/bin:/usr/local/bin:/opt/homebrew/bin:" + (env["PATH"] ?? "")
    p.environment = env
    let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
    try? p.run(); let d = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); return d
}

func ago(_ t: Double, _ now: Double) -> String {
    let m = Int((now - t) / 60); return m < 60 ? "\(m)m" : "\(m/60)h\(m%60)m"
}

class App: NSObject, NSApplicationDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var state: [String: Any] = [:]

    func applicationDidFinishLaunching(_ n: Notification) {
        refresh()
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in self.refresh() }
    }

    func refresh() {
        DispatchQueue.global().async {
            let d = slot(["status", "--json"])
            let s = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
            DispatchQueue.main.async { self.state = s; self.render() }
        }
    }

    func color(_ k: String) -> NSColor {
        guard let slots = state["slots"] as? [String: Any], let l = slots[k] as? [String: Any] else {
            return state.isEmpty ? .systemGray : .systemGreen }
        if isDraining(k) { return .systemPurple }
        let now = state["now"] as? Double ?? 0
        if (state["paused"] as? Bool) == true { return .systemGray }
        if let e = l["expires_at"] as? Double, e - now < 300 { return .systemOrange }
        return .systemRed
    }

    func render() {
        let t = NSMutableAttributedString()
        let font = NSFont.monospacedSystemFont(ofSize: 14, weight: .heavy)
        for (i, k) in keys().enumerated() {
            if i > 0 { t.append(NSAttributedString(string: " ", attributes: [.font: font])) }
            t.append(NSAttributedString(string: k, attributes: [.foregroundColor: color(k), .font: font]))
        }
        let q = (state["queue"] as? [[String: Any]])?.count ?? 0
        if q > 0 { t.append(NSAttributedString(string: " +\(q)", attributes: [.foregroundColor: NSColor.systemYellow, .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .bold)])) }
        item.button?.attributedTitle = t
        let m = NSMenu()
        let now = state["now"] as? Double ?? Date().timeIntervalSince1970
        let slots = state["slots"] as? [String: Any] ?? [:]
        for k in keys() {
            if let l = slots[k] as? [String: Any] {
                let h = NSMenuItem(title: "Slot \(k) — \(l["session"] as? String ?? "?")  (\(ago(l["granted_at"] as? Double ?? now, now)))", action: nil, keyEquivalent: "")
                h.attributedTitle = NSAttributedString(string: h.title, attributes: [.font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: color(k)])
                m.addItem(h)
                m.addItem(info("   for: \(l["what"] as? String ?? "")"))
                if let w = l["worktree"] as? String, !w.isEmpty { m.addItem(info("   at: \(w)")) }
                let exp = Int(((l["expires_at"] as? Double ?? now) - now) / 60)
                m.addItem(info("   lease expires in \(exp)m" + ((l["pid"] as? Int) != nil ? " · pid \(l["pid"]!)" : "")))
                let r = NSMenuItem(title: "   Force release \(k)", action: #selector(release(_:)), keyEquivalent: ""); r.target = self; r.representedObject = l["id"]; m.addItem(r)
            } else { m.addItem(info("Slot \(k) — free")) }
            if isDraining(k) { m.addItem(info("   (draining: disappears when released)")) }
            m.addItem(.separator())
        }
        if let g = state["gate"] as? String { m.addItem(info("⚠︎ grants gated: \(g)")); m.addItem(.separator()) }
        let queue = state["queue"] as? [[String: Any]] ?? []
        m.addItem(info(queue.isEmpty ? "Queue empty" : "Queue (highest priority first)"))
        for q in queue {
            let it = NSMenuItem(title: "\(q["session"] as? String ?? "?") — \(q["what"] as? String ?? "") [prio \(q["eff"] ?? 0)]", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for (title, sel) in [("Boost +10", #selector(boost(_:))), ("Lower −10", #selector(lower(_:))), ("Cancel request", #selector(release(_:)))] {
                let s = NSMenuItem(title: title, action: sel, keyEquivalent: ""); s.target = self; s.representedObject = q["id"]; sub.addItem(s)
            }
            it.submenu = sub; m.addItem(it)
        }
        m.addItem(.separator())
        let n = state["n"] as? Int ?? 2
        let add = NSMenuItem(title: "Add slot (now \(n) → \(n + 1))", action: #selector(addSlot), keyEquivalent: ""); add.target = self; m.addItem(add)
        let rem = NSMenuItem(title: "Remove slot (now \(n) → \(max(1, n - 1)))", action: #selector(removeSlot), keyEquivalent: ""); rem.target = self; m.addItem(rem)
        m.addItem(.separator())
        let paused = (state["paused"] as? Bool) == true
        let p = NSMenuItem(title: paused ? "Resume granting" : "Pause granting", action: #selector(togglePause), keyEquivalent: ""); p.target = self; m.addItem(p)
        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: ""); login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off; m.addItem(login)
        let installed = FileManager.default.fileExists(atPath: cliLink)
        let cli = NSMenuItem(title: installed ? "Command-line tool installed (~/.local/bin/slot)" : "Install command-line tool (~/.local/bin/slot)", action: installed ? nil : #selector(installCLI), keyEquivalent: ""); cli.target = self; m.addItem(cli)
        let q2 = NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); m.addItem(q2)
        item.menu = m
    }

    func keys() -> [String] { ((state["slots"] as? [String: Any]) ?? [:]).keys.sorted() }
    func isDraining(_ k: String) -> Bool { let n = state["n"] as? Int ?? 2; return (Array("ABCDEFGH").firstIndex(of: Character(k)) ?? 0) >= n }
    @objc func addSlot() { _ = slot(["add-slot"]); refresh() }
    @objc func removeSlot() { _ = slot(["remove-slot"]); refresh() }
    @objc func toggleLogin() {
        do { if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() } } catch { NSSound.beep() }
        refresh()
    }
    @objc func installCLI() {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: (cliLink as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? fm.removeItem(atPath: cliLink)
        do { try fm.createSymbolicLink(atPath: cliLink, withDestinationPath: slotBin) } catch { NSSound.beep() }
        let a = NSAlert(); a.messageText = "Installed `slot`"; a.informativeText = "Linked at \(cliLink). Make sure ~/.local/bin is on your PATH. Run `slot status` to try it."; a.runModal(); refresh()
    }
    func info(_ s: String) -> NSMenuItem { let i = NSMenuItem(title: s, action: nil, keyEquivalent: ""); i.isEnabled = false; i.attributedTitle = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]); return i }
    @objc func release(_ s: NSMenuItem) { _ = slot(["release", s.representedObject as? String ?? ""]); refresh() }
    @objc func boost(_ s: NSMenuItem) { bump(s, 10) }
    @objc func lower(_ s: NSMenuItem) { bump(s, -10) }
    func bump(_ s: NSMenuItem, _ d: Int) {
        let id = s.representedObject as? String ?? ""
        let cur = ((state["queue"] as? [[String: Any]])?.first { $0["id"] as? String == id }?["prio"] as? Int) ?? 0
        _ = slot(["prio", id, String(cur + d), "--req"]); refresh()
    }
    @objc func togglePause() { _ = slot([(state["paused"] as? Bool) == true ? "resume" : "pause"]); refresh() }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let del = App(); app.delegate = del
app.run()
