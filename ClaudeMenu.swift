import Cocoa

let root = NSHomeDirectory() + "/ClaudeAccounts"
let script = root + "/claude-accounts.sh"

@discardableResult
func run(_ args: [String]) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/bash")
    p.arguments = [script] + args
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return "" }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(data: data, encoding: .utf8) ?? ""
}

struct Acct { let idx: Int; let name: String; let pid: Int; let mem: Int; let up: String; let l5: Int; let lw: Int }

func status(light: Bool = false) -> ([Acct], Int) {
    var accts = [Acct]()
    var def = 0
    for line in run(light ? ["status", "light"] : ["status"]).split(separator: "\n") {
        let f = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        if f.count == 7, let i = Int(f[0]) {
            accts.append(Acct(idx: i, name: f[1], pid: Int(f[2]) ?? 0, mem: Int(f[3]) ?? 0, up: f[4], l5: Int(f[5]) ?? 0, lw: Int(f[6]) ?? 0))
        } else if f.count == 2, f[0] == "default" { def = Int(f[1]) ?? 0 }
    }
    return (accts, def)
}

func confirm(_ title: String, _ info: String, _ ok: String) -> Bool {
    NSApp.activate(ignoringOtherApps: true)
    let al = NSAlert()
    al.alertStyle = .warning
    al.messageText = title
    al.informativeText = info
    al.addButton(withTitle: ok)
    al.addButton(withTitle: "Cancel")
    return al.runModal() == .alertFirstButtonReturn
}

func ask(_ title: String, _ info: String, _ initial: String, _ ok: String) -> String? {
    NSApp.activate(ignoringOtherApps: true)
    let al = NSAlert()
    al.messageText = title
    al.informativeText = info
    let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
    tf.stringValue = initial
    al.accessoryView = tf
    al.addButton(withTitle: ok)
    al.addButton(withTitle: "Cancel")
    al.window.initialFirstResponder = tf
    if al.runModal() == .alertFirstButtonReturn {
        let s = tf.stringValue.trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? nil : s
    }
    return nil
}

func memText(_ mb: Int) -> String {
    return mb >= 1024 ? String(format: "%.1f GB", Double(mb) / 1024) : "\(mb) MB"
}

func humanTime(_ s: Int) -> String {
    if s >= 86400 { return "\(s / 86400)d\((s % 86400) / 3600)h" }
    if s >= 3600 { return String(format: "%dh%02dm", s / 3600, (s % 3600) / 60) }
    return "\(max(1, (s + 59) / 60))m"
}

func limitText(_ a: Acct) -> String {
    var parts = [String]()
    if a.l5 > 0 { parts.append("5h ⏳\(humanTime(a.l5))") }
    if a.lw > 0 { parts.append("wk ⏳\(humanTime(a.lw))") }
    return parts.joined(separator: " · ")
}

let monitor = UsageMonitor()

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var item: NSStatusItem!
    let menu = NSMenu()

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let b = item.button {
            b.image = NSImage(systemSymbolName: "person.2.circle", accessibilityDescription: "Claude Accounts")
            b.imagePosition = .imageLeft
        }
        menu.delegate = self
        item.menu = menu
        monitor.onUpdate = { [weak self] in self?.refreshCount() }
        monitor.start()
        refreshCount()
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.refreshCount() }
    }

    func refreshCount() {
        DispatchQueue.global().async {
            let (a, d) = status(light: true)
            let n = a.filter { $0.pid > 0 }.count + (d > 0 ? 1 : 0)
            let limited = a.filter { $0.l5 > 0 || $0.lw > 0 }
            var t = n > 0 ? " \(n)" : ""
            if !limited.isEmpty {
                let until = limited.map { max($0.l5, $0.lw) }.min() ?? 0
                t += limited.count == a.count ? " ⏳\(humanTime(until))" : " ⏳\(limited.count)/\(a.count)"
            }
            if let p = monitor.pub.top { t += " · \(p)%" }
            let tip = limited.isEmpty ? "No usage limits marked" : limited.map { "\($0.name): \(limitText($0))" }.joined(separator: "\n")
            DispatchQueue.main.async {
                guard let b = self.item.button else { return }
                b.title = (t.isEmpty && b.image == nil) ? "C" : t
                b.toolTip = tip
            }
        }
    }

    func act(_ args: [String]) {
        DispatchQueue.global().async {
            run(args)
            Thread.sleep(forTimeInterval: 2)
            self.refreshCount()
        }
    }

    func mi(_ title: String, _ sel: Selector, _ tag: Int = 0, _ name: String = "") -> NSMenuItem {
        let it = NSMenuItem(title: title, action: sel, keyEquivalent: "")
        it.target = self
        it.tag = tag
        it.representedObject = name
        return it
    }

    func info(_ title: String) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        it.isEnabled = false
        return it
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        let (accts, def) = status()
        var anyRunning = def > 0
        for a in accts {
            let running = a.pid > 0
            if running { anyRunning = true }
            let sub = NSMenu()
            sub.autoenablesItems = false
            if running { sub.addItem(info("Running · \(memText(a.mem)) · up \(a.up)")) }
            if let u = monitor.pub.long[a.name] { sub.addItem(info(u)) }
            sub.addItem(mi(running ? "Focus" : "Open", #selector(launch(_:)), a.idx))
            sub.addItem(mi("Switch here (quit others)", #selector(switchOnly(_:)), a.idx))
            if running {
                sub.addItem(NSMenuItem.separator())
                sub.addItem(mi("Click its menu bar icon", #selector(tray(_:)), a.idx))
                sub.addItem(mi("Hide window", #selector(hide(_:)), a.idx))
                sub.addItem(mi("Quit", #selector(quit(_:)), a.idx))
            }
            sub.addItem(NSMenuItem.separator())
            sub.addItem(mi("5-hour limit hit…", #selector(hit5(_:)), a.idx, a.name))
            sub.addItem(mi("Weekly limit hit…", #selector(hitWeek(_:)), a.idx, a.name))
            if a.l5 > 0 || a.lw > 0 { sub.addItem(mi("Clear limits", #selector(clearLimits(_:)), a.idx, a.name)) }
            sub.addItem(NSMenuItem.separator())
            sub.addItem(mi("Rename…", #selector(rename(_:)), a.idx, a.name))
            sub.addItem(mi("Reset login…", #selector(resetLogin(_:)), a.idx, a.name))
            sub.addItem(mi("Remove…", #selector(remove(_:)), a.idx, a.name))
            let lt = [monitor.pub.short[a.name] ?? "", limitText(a)].filter { !$0.isEmpty }.joined(separator: " · ")
            let row = NSMenuItem(title: lt.isEmpty ? a.name : "\(a.name)  —  \(lt)", action: nil, keyEquivalent: "")
            row.submenu = sub
            row.state = running ? .on : .off
            m.addItem(row)
        }
        if accts.isEmpty { m.addItem(info("No instances yet")) }
        if def > 0 {
            let sub = NSMenu()
            sub.addItem(mi("Quit", #selector(quit(_:)), -1))
            let d = NSMenuItem(title: "Default Claude (unmanaged)", action: nil, keyEquivalent: "")
            d.submenu = sub
            d.state = .on
            m.addItem(d)
        }
        m.addItem(NSMenuItem.separator())
        m.addItem(mi("Open all instances", #selector(openAll)))
        let qa = mi("Quit all instances", #selector(quit(_:)), 0)
        qa.isEnabled = anyRunning
        m.addItem(qa)
        m.addItem(mi("New instance…", #selector(newInstance)))
        m.addItem(NSMenuItem.separator())
        let um = mi("Usage monitor", #selector(toggleMonitor))
        um.state = monitor.enabled ? .on : .off
        m.addItem(um)
        m.addItem(mi("Usage estimates…", #selector(showUsage)))
        m.addItem(mi("Usage limit history…", #selector(showHistory)))
        m.addItem(mi("Edit shared config", #selector(editConfig)))
        m.addItem(mi("Share another file…", #selector(shareFile)))
        m.addItem(mi("Open ClaudeAccounts folder", #selector(openFolder)))
        let lg = mi("Launch at login", #selector(toggleLogin))
        lg.state = run(["login"]).trimmingCharacters(in: .whitespacesAndNewlines) == "on" ? .on : .off
        m.addItem(lg)
        m.addItem(NSMenuItem.separator())
        m.addItem(NSMenuItem(title: "Quit menu", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc func launch(_ s: NSMenuItem) { act(["launch", String(s.tag)]) }
    @objc func switchOnly(_ s: NSMenuItem) { act(["switch", String(s.tag)]) }
    @objc func tray(_ s: NSMenuItem) { act(["tray", String(s.tag)]) }
    @objc func hide(_ s: NSMenuItem) { act(["hide", String(s.tag)]) }
    @objc func openAll() { act(["openall"]) }

    @objc func quit(_ s: NSMenuItem) {
        act(["quit", s.tag == 0 ? "all" : (s.tag < 0 ? "default" : String(s.tag))])
    }

    @objc func newInstance() {
        if let name = ask("New Claude instance", "Name for the new account slot:", "", "Create") { act(["new", name]) }
    }

    @objc func rename(_ s: NSMenuItem) {
        let old = s.representedObject as? String ?? ""
        if let n = ask("Rename instance", "New name for “\(old)”. If it is running it will restart.", old, "Rename"), n != old {
            act(["rename", String(s.tag), n])
        }
    }

    @objc func resetLogin(_ s: NSMenuItem) {
        let n = s.representedObject as? String ?? ""
        if confirm("Reset login for “\(n)”?", "Quits it and signs it out of this profile. Shared config is kept.", "Reset") { act(["reset", String(s.tag)]) }
    }

    @objc func remove(_ s: NSMenuItem) {
        let n = s.representedObject as? String ?? ""
        if confirm("Remove “\(n)”?", "Quits it and moves its profile to the Trash.", "Remove") { act(["remove", String(s.tag)]) }
    }

    @objc func toggleMonitor() { monitor.enabled.toggle() }

    @objc func showUsage() {
        NSApp.activate(ignoringOtherApps: true)
        let al = NSAlert()
        al.messageText = "Usage estimates"
        let p = monitor.pub
        var body = p.trusted ? "" : "Accessibility is not granted, so nothing is being read. Allow Claude Accounts in System Settings > Privacy and Security > Accessibility.\n\n"
        body += p.long.keys.sorted().map { "\($0): \(p.long[$0] ?? "")" }.joined(separator: "\n\n")
        body += "\n\nEstimates only: characters / 3.6 per token, the whole conversation counts again with each new message, thinking time x 40 tokens/s. Tools, attachments, model differences and caching are not modelled."
        al.informativeText = body
        al.addButton(withTitle: "OK")
        al.runModal()
    }

    func hit(_ s: NSMenuItem, _ kind: String, _ label: String, _ def: String) {
        let n = s.representedObject as? String ?? ""
        if let r = ask("\(label) hit: \(n)", "When does it reset? Examples: 5h, 2h30m, 90m, 3d, 3:40pm", def, "Save") { act(["limit", String(s.tag), kind, r]) }
    }

    @objc func hit5(_ s: NSMenuItem) { hit(s, "5h", "5-hour limit", "5h") }
    @objc func hitWeek(_ s: NSMenuItem) { hit(s, "week", "Weekly limit", "7d") }
    @objc func clearLimits(_ s: NSMenuItem) { act(["limit", String(s.tag), "clear"]) }

    @objc func showHistory() {
        NSApp.activate(ignoringOtherApps: true)
        let al = NSAlert()
        al.messageText = "Usage limit history"
        al.informativeText = run(["limits", "history", "15"]) + "\n" + run(["limits"])
        al.addButton(withTitle: "OK")
        al.runModal()
    }

    @objc func shareFile() {
        if let f = ask("Share a file between instances", "File name inside the Claude data folder (small config files only, never cookies or databases):", "", "Share") { act(["share", "add", f]) }
    }

    @objc func editConfig() { Process.launchedProcess(launchPath: "/usr/bin/open", arguments: ["-t", root + "/shared/claude_desktop_config.json"]) }
    @objc func openFolder() { NSWorkspace.shared.open(URL(fileURLWithPath: root)) }
    @objc func toggleLogin(_ s: NSMenuItem) { act(["login", s.state == .on ? "off" : "on"]) }
}

if CommandLine.arguments.contains("--selftest") { selfTest(); exit(0) }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
