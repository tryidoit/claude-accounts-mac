import Cocoa
import ApplicationServices

private let home = NSHomeDirectory() + "/ClaudeAccounts"

private func ax(_ e: AXUIElement, _ a: String) -> AnyObject? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? (v as AnyObject?) : nil
}
private func axKids(_ e: AXUIElement) -> [AXUIElement] { (ax(e, kAXChildrenAttribute as String) as? [AXUIElement]) ?? [] }
private func axClasses(_ e: AXUIElement) -> String { ((ax(e, "AXDOMClassList") as? [String]) ?? []).joined(separator: " ") }
private func axRole(_ e: AXUIElement) -> String { (ax(e, kAXRoleAttribute as String) as? String) ?? "" }
private func axText(_ e: AXUIElement) -> String {
    for a in [kAXValueAttribute as String, kAXTitleAttribute as String, kAXDescriptionAttribute as String] {
        if let s = ax(e, a) as? String, !s.isEmpty { return s }
    }
    return ""
}

struct UsageCfg {
    var charsPerToken = 3.6
    var overhead = 2500.0
    var thinkTokPerSec = 40.0
    var seedMessages = 25.0
    static func load() -> UsageCfg {
        var c = UsageCfg()
        guard let s = try? String(contentsOfFile: home + "/usage.conf", encoding: .utf8) else { return c }
        for line in s.split(separator: "\n") {
            let p = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard p.count == 2, let v = Double(p[1]), v > 0 else { continue }
            switch p[0] {
            case "charsPerToken": c.charsPerToken = v
            case "overheadTokens": c.overhead = v
            case "thinkTokensPerSec": c.thinkTokPerSec = v
            case "seedMessages": c.seedMessages = v
            default: break
            }
        }
        return c
    }
}

private let thoughtRe = try! NSRegularExpression(pattern: #"thought for (?:(\d+)\s*m(?:in(?:ute)?s?)?)?\s*(?:(\d+)\s*s(?:ec(?:ond)?s?)?)?"#, options: [.caseInsensitive])

func thinkSeconds(_ s: String) -> Int {
    let ns = s as NSString
    guard let m = thoughtRe.firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)) else { return 0 }
    func g(_ i: Int) -> Int {
        let r = m.range(at: i)
        return r.location == NSNotFound ? 0 : (Int(ns.substring(with: r)) ?? 0)
    }
    return g(1) * 60 + g(2)
}

enum Banner: String { case session, weekly, approaching }

func classifyBanner(_ text: String) -> Banner? {
    let l = text.lowercased()
    if l.count > 300 { return nil }
    if l.contains("approaching") && l.contains("limit") { return .approaching }
    if l.range(of: #"used \d+% of your"#, options: .regularExpression) != nil { return .approaching }
    if l.range(of: #"\d+ messages? (remaining|left)"#, options: .regularExpression) != nil { return .approaching }
    let hard = l.contains("reached") || l.contains("hit your") || l.contains("out of") || l.contains("exceeded") || l.contains("used all")
    if !hard { return nil }
    if l.contains("weekly") && l.contains("limit") { return .weekly }
    if l.contains("limit") || l.contains("messages") { return .session }
    return nil
}

func parseReset(_ text: String, now: Int) -> Int? {
    let t = text.lowercased()
    func num(_ pattern: String) -> Int? {
        guard let r = t.range(of: pattern, options: .regularExpression) else { return nil }
        return Int(t[r].filter { $0.isNumber })
    }
    if t.range(of: #"\bin \d+\s*(h|hr|hrs|hour|hours|m|min|mins|minute|minutes)\b"#, options: .regularExpression) != nil {
        let h = num(#"\d+\s*(?:h|hr|hrs|hours?)\b"#) ?? 0
        let m = num(#"\d+\s*(?:m|min|mins|minutes?)\b"#) ?? 0
        if h + m > 0 { return now + h * 3600 + m * 60 }
    }
    guard let r = t.range(of: #"(\d{1,2})(?::(\d{2}))?\s*(am|pm)"#, options: .regularExpression) else { return nil }
    let tok = String(t[r])
    let isPM = tok.contains("pm")
    let digits = tok.replacingOccurrences(of: "am", with: "").replacingOccurrences(of: "pm", with: "").trimmingCharacters(in: .whitespaces)
    let parts = digits.split(separator: ":")
    guard let first = parts.first, var h = Int(first) else { return nil }
    let mi = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
    if h == 12 { h = 0 }
    if isPM { h += 12 }
    var comps = DateComponents()
    comps.hour = h
    comps.minute = mi
    comps.second = 0
    let days = ["sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7]
    if let dr = t.range(of: #"\b(sun|mon|tue|wed|thu|fri|sat)(?:day|sday|nesday|rsday|urday)?\b"#, options: .regularExpression), let wd = days[String(t[dr].prefix(3))] {
        comps.weekday = wd
    }
    guard let d = Calendar.current.nextDate(after: Date(timeIntervalSince1970: TimeInterval(now)), matching: comps, matchingPolicy: .nextTime) else { return nil }
    var e = Int(d.timeIntervalSince1970)
    if t.contains("tomorrow") && Calendar.current.isDateInToday(d) { e += 86400 }
    return e
}

func fmtTok(_ t: Double) -> String {
    if t >= 1_000_000 { return String(format: "%.1fM", t / 1_000_000) }
    if t >= 1000 { return String(format: "%.0fk", t / 1000) }
    return String(format: "%.0f", t)
}

private var logged = Set<String>()
func dbg(_ s: String) {
    let line = "\(Int(Date().timeIntervalSince1970))\t\(s)\n"
    let p = home + "/usage-debug.log"
    if let h = FileHandle(forWritingAtPath: p) {
        h.seekToEndOfFile()
        h.write(line.data(using: .utf8)!)
        h.closeFile()
    } else { try? line.write(toFile: p, atomically: true, encoding: .utf8) }
    if let a = try? FileManager.default.attributesOfItem(atPath: p), (a[.size] as? Int ?? 0) > 100_000, let s = try? String(contentsOfFile: p, encoding: .utf8) {
        let tail = s.split(separator: "\n").suffix(200).joined(separator: "\n") + "\n"
        try? tail.write(toFile: p, atomically: true, encoding: .utf8)
    }
}

struct Msg { let user: Bool; let chars: Int; let think: Int; let sig: Int }
struct Snap { var msgs = [Msg](); var cands = [String]() }

private func scanMsg(_ root: AXUIElement) -> Msg {
    var chars = 0, think = 0
    var user = false
    var first = ""
    var stack = [root]
    while let x = stack.popLast() {
        if axClasses(x).contains("user-message") { user = true }
        if axRole(x) == "AXStaticText" {
            let t = axText(x)
            chars += t.count
            if first.isEmpty && t.count > 3 { first = t }
            think = max(think, thinkSeconds(t))
        }
        stack.append(contentsOf: axKids(x))
    }
    return Msg(user: user, chars: chars, think: think, sig: String(first.prefix(60)).hashValue)
}

final class UsageStore {
    struct Ev { let ts: Int; let name: String; let kind: String; let tok: Double }
    struct Cal { let ts: Int; let name: String; let tok: Double; let msgs: Int }
    let evFile = home + "/usage.tsv"
    let calFile = home + "/usage-cal.tsv"
    var events = [Ev]()
    var cals = [Cal]()
    var evStamp: Date?
    var calStamp: Date?

    init() { load() }

    func stamp(_ p: String) -> Date? { (try? FileManager.default.attributesOfItem(atPath: p))?[.modificationDate] as? Date }

    func load() {
        events = []
        cals = []
        let cutoff = Int(Date().timeIntervalSince1970) - 8 * 86400
        if let s = try? String(contentsOfFile: evFile, encoding: .utf8) {
            for line in s.split(separator: "\n") {
                let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                if f.count == 4, let ts = Int(f[0]), let tok = Double(f[3]), ts >= cutoff { events.append(Ev(ts: ts, name: f[1], kind: f[2], tok: tok)) }
            }
        }
        if let s = try? String(contentsOfFile: calFile, encoding: .utf8) {
            for line in s.split(separator: "\n") {
                let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                if f.count == 4, let ts = Int(f[0]), let tok = Double(f[2]), let m = Int(f[3]) { cals.append(Cal(ts: ts, name: f[1], tok: tok, msgs: m)) }
            }
        }
        evStamp = stamp(evFile)
        calStamp = stamp(calFile)
    }

    func reloadIfChanged() { if stamp(evFile) != evStamp || stamp(calFile) != calStamp { load() } }

    private func append(_ path: String, _ line: String) {
        if let h = FileHandle(forWritingAtPath: path) {
            h.seekToEndOfFile()
            h.write(line.data(using: .utf8)!)
            h.closeFile()
        } else { try? line.write(toFile: path, atomically: true, encoding: .utf8) }
    }

    func add(_ name: String, _ kind: String, _ tok: Double, _ ts: Int) {
        events.append(Ev(ts: ts, name: name, kind: kind, tok: tok))
        append(evFile, "\(ts)\t\(name)\t\(kind)\t\(Int(tok))\n")
        evStamp = stamp(evFile)
    }

    func addCal(_ name: String, _ tok: Double, _ msgs: Int, _ ts: Int) {
        cals.append(Cal(ts: ts, name: name, tok: tok, msgs: msgs))
        append(calFile, "\(ts)\t\(name)\t\(Int(tok))\t\(msgs)\n")
        calStamp = stamp(calFile)
    }

    func window(_ name: String, _ now: Int) -> (tok: Double, msgs: Int, end: Int)? {
        let mine = events.filter { $0.name == name }.sorted { $0.ts < $1.ts }
        var start: Int? = nil
        for e in mine where start == nil || e.ts >= start! + 18000 { start = e.ts }
        guard let s = start, now < s + 18000 else { return nil }
        let inWin = mine.filter { $0.ts >= s }
        return (inWin.reduce(0) { $0 + $1.tok }, inWin.filter { $0.kind == "msg" }.count, s + 18000)
    }

    func week(_ name: String, _ now: Int) -> Double {
        return events.filter { $0.name == name && $0.ts >= now - 7 * 86400 }.reduce(0) { $0 + $1.tok }
    }

    func budget(_ name: String) -> (tok: Double, n: Int)? {
        let mine = cals.filter { $0.name == name }.suffix(5).map { $0.tok }
        let src: [Double] = mine.isEmpty ? cals.suffix(5).map { $0.tok } : mine
        guard !src.isEmpty else { return nil }
        let s = src.sorted()
        return (s[s.count / 2], src.count)
    }
}

final class InstTracker {
    var convSig = 0
    var counted = [Int: Int]()
    var userDone = Set<Int>()
    var thinkDone = Set<Int>()
    var lastBanner = ""
    var warnAt = 0
    func reset(_ sig: Int) {
        convSig = sig
        counted = [:]
        userDone = []
        thinkDone = []
    }
}

final class UsageMonitor {
    struct Pub {
        var short = [String: String]()
        var long = [String: String]()
        var top: Int? = nil
        var trusted = true
    }
    private let lock = NSLock()
    private var _pub = Pub()
    var pub: Pub { lock.lock(); defer { lock.unlock() }; return _pub }
    var enabled = true
    var onUpdate: (() -> Void)?
    private let store = UsageStore()
    private var cfg = UsageCfg.load()
    private var trackers = [pid_t: InstTracker]()
    private var primed = Set<pid_t>()
    private let q = DispatchQueue(label: "claude.usage", qos: .utility)

    func start() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        schedule(3)
    }

    private func schedule(_ d: Double) { q.asyncAfter(deadline: .now() + d) { [weak self] in self?.tick() } }

    private func tick() {
        let t0 = Date()
        let trusted = AXIsProcessTrusted()
        let (accts, _) = status(light: true)
        if enabled && trusted { poll(accts) }
        publish(accts, trusted)
        let dt = Date().timeIntervalSince(t0)
        DispatchQueue.main.async { self.onUpdate?() }
        schedule(max(4.0, dt * 3))
    }

    private func tok(_ chars: Int) -> Double { Double(chars) / cfg.charsPerToken }

    private func snapshot(_ pid: pid_t) -> Snap? {
        let app = AXUIElementCreateApplication(pid)
        if !primed.contains(pid) {
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, true as CFTypeRef)
            primed.insert(pid)
            Thread.sleep(forTimeInterval: 1.5)
        }
        guard let wins = ax(app, kAXWindowsAttribute as String) as? [AXUIElement], !wins.isEmpty else { return nil }
        var snap = Snap()
        var budget = 80000
        func walk(_ e: AXUIElement, _ d: Int) {
            budget -= 1
            if budget < 0 || d > 70 { return }
            let role = axRole(e)
            if role == "AXTextArea" || role == "AXTextField" || role == "AXImage" { return }
            let cl = axClasses(e)
            if cl.contains("group/message-row") {
                snap.msgs.append(scanMsg(e))
                return
            }
            if cl.contains("group/bubble") {
                let m = scanMsg(e)
                if m.user { snap.msgs.append(m); return }
            }
            if role == "AXStaticText" {
                let t = axText(e)
                if t.count >= 8 && t.count <= 300 { snap.cands.append(t) }
                return
            }
            for k in axKids(e) { walk(k, d + 1) }
        }
        for w in wins { walk(w, 0) }
        return snap
    }

    private func poll(_ accts: [Acct]) {
        let now = Int(Date().timeIntervalSince1970)
        store.reloadIfChanged()
        cfg = UsageCfg.load()
        var alive = Set<pid_t>()
        for a in accts where a.pid > 0 {
            let pid = pid_t(a.pid)
            alive.insert(pid)
            let tr = trackers[pid] ?? InstTracker()
            trackers[pid] = tr
            guard let snap = snapshot(pid) else { continue }
            banners(snap.cands, tr, a, now)
            track(snap.msgs, tr, a, now)
        }
        trackers = trackers.filter { alive.contains($0.key) }
        primed = primed.intersection(alive)
    }

    private func banners(_ c: [String], _ tr: InstTracker, _ a: Acct, _ now: Int) {
        var hit: (Banner, Int?)? = nil
        for (i, t) in c.enumerated() {
            let l = t.lowercased()
            if l.contains("limit") || l.contains("remaining") || l.contains("messages left") {
                if !logged.contains(t) && logged.count < 300 {
                    logged.insert(t)
                    dbg("cand[\(a.name)]: \(t.prefix(140))")
                }
            }
            guard let k = classifyBanner(t) else { continue }
            if let h = hit, h.0 != .approaching { continue }
            let ctx = c[i..<min(i + 3, c.count)].joined(separator: " ")
            hit = (k, parseReset(ctx, now: now))
        }
        guard let (kind, epoch) = hit else {
            tr.lastBanner = ""
            return
        }
        if kind == .approaching {
            tr.warnAt = now
            return
        }
        if tr.lastBanner == kind.rawValue { return }
        tr.lastBanner = kind.rawValue
        if kind == .weekly ? a.lw > 0 : a.l5 > 0 { return }
        if kind == .session, let w = store.window(a.name, now), w.tok >= 1500 { store.addCal(a.name, w.tok, w.msgs, now) }
        let reset = epoch.map { "@\($0)" } ?? (kind == .weekly ? "7d" : "5h")
        _ = run(["limit", String(a.idx), kind == .weekly ? "week" : "5h", reset])
        dbg("applied \(kind.rawValue) limit for \(a.name) reset=\(reset)")
    }

    private func track(_ msgs: [Msg], _ tr: InstTracker, _ a: Acct, _ now: Int) {
        if msgs.isEmpty {
            tr.reset(0)
            return
        }
        if msgs[0].sig != tr.convSig {
            tr.reset(msgs[0].sig)
            if msgs.count >= 3 {
                for (i, m) in msgs.enumerated() {
                    tr.counted[i] = m.chars
                    if m.user { tr.userDone.insert(i) }
                    if m.think > 0 { tr.thinkDone.insert(i) }
                }
                return
            }
        }
        var prefix = 0.0
        for (i, m) in msgs.enumerated() {
            if m.user {
                if !tr.userDone.contains(i) {
                    tr.userDone.insert(i)
                    tr.counted[i] = m.chars
                    store.add(a.name, "in", cfg.overhead + prefix + tok(m.chars), now)
                    store.add(a.name, "msg", 0, now)
                }
            } else {
                let prev = tr.counted[i] ?? 0
                if m.chars > prev {
                    store.add(a.name, "out", tok(m.chars - prev), now)
                    tr.counted[i] = m.chars
                }
                if m.think > 0 && !tr.thinkDone.contains(i) {
                    tr.thinkDone.insert(i)
                    store.add(a.name, "think", Double(m.think) * cfg.thinkTokPerSec, now)
                }
            }
            prefix += tok(tr.counted[i] ?? m.chars)
        }
    }

    private func publish(_ accts: [Acct], _ trusted: Bool) {
        let now = Int(Date().timeIntervalSince1970)
        var s = [String: String](), l = [String: String]()
        var top: Int? = nil
        var lines = ["Accessibility: " + (trusted ? "granted" : "NOT granted (System Settings > Privacy and Security > Accessibility)"), "Monitor: " + (enabled ? "on" : "off")]
        for a in accts {
            var shortT = "", longT = ""
            if let win = store.window(a.name, now) {
                let wk = store.week(a.name, now)
                var p = 0
                if let b = store.budget(a.name) {
                    p = Int(win.tok / b.tok * 100)
                    shortT = "~\(p)%"
                    longT = "5h window: ~\(fmtTok(win.tok)) tokens, \(win.msgs) msgs, ~\(p)% of ~\(fmtTok(b.tok)) (from \(b.n) limit hit(s)); week ~\(fmtTok(wk))"
                } else {
                    p = Int(Double(win.msgs) / cfg.seedMessages * 100)
                    shortT = "~\(p)%?"
                    longT = "5h window: ~\(fmtTok(win.tok)) tokens, \(win.msgs) msgs, ~\(p)%? (no limit hit seen yet; free plan is about 15-40 msgs per 5h, unofficial); week ~\(fmtTok(wk))"
                }
                if a.pid > 0 { top = max(top ?? 0, p) }
            } else {
                longT = "5h window: no activity tracked"
            }
            if let tr = trackers[pid_t(a.pid)], tr.warnAt > now - 1800 { shortT = "⚠ " + shortT }
            s[a.name] = shortT
            l[a.name] = longT
            lines.append("\(a.name): \(longT)")
        }
        lock.lock()
        _pub = Pub(short: s, long: l, top: top, trusted: trusted)
        lock.unlock()
        try? (lines.joined(separator: "\n") + "\n").write(toFile: home + "/usage-summary.txt", atomically: true, encoding: .utf8)
    }
}

func selfTest() {
    let samples = ["5-hour limit reached - resets 3:40 PM", "You have reached your weekly limit. It resets Sat at 3:00 PM", "Approaching session limit", "You have 5 messages remaining until 3 PM", "You are out of free messages until 3:00 PM", "Usage limit reached. Resets in 2 hr 15 min", "Weekly limit - All models", "Resets in 3 hr 12 min", "Tell me about the limit of a function"]
    let now = Int(Date().timeIntervalSince1970)
    for s in samples {
        let k = classifyBanner(s)
        let e = parseReset(s, now: now)
        print("\(k?.rawValue ?? "-")\t\(e.map { String(($0 - now) / 60) + "min" } ?? "-")\t\(s)")
    }
    print("think:", thinkSeconds("Thought for 1m 5s"), thinkSeconds("Thought for 12 seconds"), thinkSeconds("hello"))
}
