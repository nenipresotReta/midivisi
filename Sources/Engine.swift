// Midivisi — control your Mac from a MIDI keyboard (menu bar app)
import SwiftUI
import AppKit
import CoreMIDI
import ServiceManagement
import ApplicationServices

// MARK: - Configuration

struct Mapping: Codable, Identifiable, Equatable {
    var id = UUID()
    var type: String = "note"     // note | cc
    var number: Int = -1
    var channel: Int?
    var action: String = "media"  // media | key | shell | shortcut | app | volume | brightness | displaysleep
    var key: String?
    var command: String?
    var name: String?
    var label: String?
    var sleepBelow: Int?          // brightness faders: sleep displays below this percent (nil/0 = off)

    enum CodingKeys: String, CodingKey { case type, number, channel, action, key, command, name, label, sleepBelow }
}

struct Config: Codable, Equatable {
    var source: String = ""                 // empty = listen to every MIDI source
    var toggleChord: [Int]?                 // holding these notes together cycles the mode; recorded in Settings
    var startMode: String?                  // play | hybrid | control
    var language: String?                   // nil = follow the system, "en", "zh"
    var mappings: [Mapping] = []
}

// MARK: - Language

enum Lang: String, CaseIterable {
    case system, en, zh
    /// Each option is named in its own language
    var label: String { ["system": tr("System", "跟随系统"), "en": "English", "zh": "中文"][rawValue]! }
}

/// Resolved interface language; updated whenever the config changes
var currentLang: Lang = .en

/// Set by the --lang debug flag; wins over the saved setting
var langOverride: Lang?

func resolveLang(_ setting: String?) -> Lang {
    if let o = langOverride { return o }
    switch Lang(rawValue: setting ?? "system") ?? .system {
    case .en: return .en
    case .zh: return .zh
    case .system: return (Locale.preferredLanguages.first ?? "en").hasPrefix("zh") ? .zh : .en
    }
}

/// Pick the English or Chinese string for the current interface language
func tr(_ en: String, _ zh: String) -> String { currentLang == .zh ? zh : en }

// MARK: - Fast-path routing (MIDI thread)

/// What the MIDI thread needs to route a message without waiting for the main thread.
/// The main thread publishes a new snapshot whenever the mode, bindings or learning state change.
struct RouteSnapshot {
    var mode: Mode = .play
    var learning = false
    var chord: Set<Int> = []
    var bound: Set<Int> = []        // routeKey(type:number:) of every bound control
}

func routeKey(cc: Bool, _ number: Int) -> Int { (cc ? 1 << 8 : 0) | number }

final class RouteState: @unchecked Sendable {
    private let lock = NSLock()
    private var snap = RouteSnapshot()
    private var forwarded = Set<Int>()   // (channel<<8 | note) of note-ons already sent to the DAW

    var snapshot: RouteSnapshot { lock.lock(); defer { lock.unlock() }; return snap }
    func update(_ s: RouteSnapshot) { lock.lock(); snap = s; lock.unlock() }
    func markForwarded(_ k: Int) { lock.lock(); forwarded.insert(k); lock.unlock() }
    /// Removes the note and reports whether its note-on had been forwarded
    func takeForwarded(_ k: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return forwarded.remove(k) != nil }
    func takeAllForwarded() -> Set<Int> { lock.lock(); defer { lock.unlock() }; let f = forwarded; forwarded = []; return f }
}

let routeState = RouteState()
/// Virtual source the DAW listens to; created once in setupMIDI before any input arrives
var dawPort = MIDIEndpointRef()

func sendToDAW(_ words: [UInt32]) {
    var list = MIDIEventList()
    let pkt = MIDIEventListInit(&list, ._1_0)
    _ = words.withUnsafeBufferPointer { buf in
        MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, pkt, 0, words.count, buf.baseAddress!)
    }
    MIDIReceivedEventList(dawPort, &list)
}

/// Runs on the MIDI thread. Sends messages that need no decision straight to the DAW and returns true;
/// returns false when the main thread must decide (bound controls, the toggle chord, learning, Control mode).
func routeFast(_ words: [UInt32]) -> Bool {
    let s = routeState.snapshot
    if s.learning || s.mode == .control { return false }
    let w = words[0]
    guard w >> 28 == 0x2 else { sendToDAW(words); return true }      // SysEx, clock and other system messages
    let status = Int((w >> 16) & 0xFF), kind = status & 0xF0
    let number = Int((w >> 8) & 0x7F), value = Int(w & 0x7F)
    let noteKey = (status & 0x0F) << 8 | number
    let isNote = kind == 0x80 || kind == 0x90
    let isNoteOff = kind == 0x80 || (kind == 0x90 && value == 0)
    if isNote && s.chord.count >= 2 && s.chord.contains(number) { return false }
    if s.mode == .hybrid && (isNote || kind == 0xB0) && s.bound.contains(routeKey(cc: kind == 0xB0, number)) {
        // A bound control belongs to the Mac, except the release of a note that was sent before switching modes
        if isNoteOff && routeState.takeForwarded(noteKey) { sendToDAW(words); return true }
        return false
    }
    if isNoteOff {
        if routeState.takeForwarded(noteKey) { sendToDAW(words) }
        return true
    }
    if kind == 0x90 { routeState.markForwarded(noteKey) }
    sendToDAW(words)
    return true
}

let configDir = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/Midivisi")
let configURL = configDir.appendingPathComponent("config.json")

func noteName(_ n: Int) -> String {
    guard n >= 0 else { return "—" }
    let names = ["C","C#","D","D#","E","F","F#","G","G#","A","A#","B"]
    return "\(names[n % 12])\(n / 12 - 1)"
}

func triggerText(_ m: Mapping) -> String {
    if m.number < 0 { return tr("Not set", "未设置") }
    return m.type == "note" ? tr("Key", "琴键") + " \(noteName(m.number))" : "CC \(m.number)"
}

var actionNames: [(String, String)] { [
    ("media", tr("Media key", "媒体键")), ("key", tr("Keyboard shortcut", "快捷键")), ("shell", tr("Shell command", "Shell 命令")),
    ("shortcut", tr("Run shortcut", "运行快捷指令")), ("app", tr("Open app", "打开 App")), ("volume", tr("System volume", "系统音量")),
    ("brightness", tr("Display brightness", "屏幕亮度")),
    ("displaysleep", tr("Display sleep / wake", "息屏 / 唤醒")),
] }
var mediaNames: [(String, String)] { [
    ("playpause", tr("Play / pause", "播放 / 暂停")), ("prev", tr("Previous track", "上一首")), ("next", tr("Next track", "下一首")),
    ("volup", tr("Volume up", "音量 +")), ("voldown", tr("Volume down", "音量 −")), ("mute", tr("Mute", "静音")),
    ("brightup", tr("Brightness up", "亮度 +")), ("brightdown", tr("Brightness down", "亮度 −")),
] }
let nxKeys: [String: Int32] = [
    "volup": 0, "voldown": 1, "brightup": 2, "brightdown": 3, "mute": 7,
    "playpause": 16, "next": 17, "prev": 18,
]
let keyCodes: [String: CGKeyCode] = [
    "a":0,"s":1,"d":2,"f":3,"h":4,"g":5,"z":6,"x":7,"c":8,"v":9,"b":11,"q":12,"w":13,"e":14,"r":15,
    "y":16,"t":17,"1":18,"2":19,"3":20,"4":21,"6":22,"5":23,"=":24,"9":25,"7":26,"-":27,"8":28,"0":29,
    "]":30,"o":31,"u":32,"[":33,"i":34,"p":35,"return":36,"enter":36,"l":37,"j":38,"'":39,"k":40,";":41,
    "\\":42,",":43,"/":44,"n":45,"m":46,".":47,"tab":48,"space":49,"`":50,"delete":51,"backspace":51,
    "esc":53,"escape":53,"f1":122,"f2":120,"f3":99,"f4":118,"f5":96,"f6":97,"f7":98,"f8":100,"f9":101,
    "f10":109,"f11":103,"f12":111,"home":115,"pageup":116,"forwarddelete":117,"end":119,"pagedown":121,
    "left":123,"right":124,"down":125,"up":126,
]

// MARK: - Actions

enum Actions {
    static func media(_ code: Int32) {
        for down in [true, false] {
            let flags = down ? 0xa00 : 0xb00
            let ev = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                        modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(flags)),
                                        timestamp: 0, windowNumber: 0, context: nil,
                                        subtype: 8, data1: (Int(code) << 16) | flags, data2: -1)
            ev?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    static func combo(_ combo: String) -> Bool {
        var flags: CGEventFlags = []
        var code: CGKeyCode?
        for part in combo.lowercased().replacingOccurrences(of: " ", with: "").split(separator: "+").map(String.init) {
            switch part {
            case "cmd", "command", "⌘": flags.insert(.maskCommand)
            case "shift", "⇧": flags.insert(.maskShift)
            case "opt", "option", "alt", "⌥": flags.insert(.maskAlternate)
            case "ctrl", "control", "⌃": flags.insert(.maskControl)
            case "fn": flags.insert(.maskSecondaryFn)
            default: code = keyCodes[part]
            }
        }
        guard let k = code else { return false }
        // Match real hardware: arrows carry numericPad+fn; F-keys, Home, End, PgUp, PgDn and ⌦ carry fn.
        // Without these flags apps read arrows as the control characters 0x1C–0x1F and type them.
        if (123...126).contains(k) { flags.formUnion([.maskNumericPad, .maskSecondaryFn]) }
        else if [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 115, 116, 117, 119, 121].contains(k) { flags.insert(.maskSecondaryFn) }
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let ev = CGEvent(keyboardEventSource: src, virtualKey: k, keyDown: down)
            ev?.flags = flags
            ev?.post(tap: .cghidEventTap)
        }
        return true
    }

    static func run(_ path: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        try? p.run()
    }
}

enum Mode: String, CaseIterable {
    case play, hybrid, control
    var title: String {
        switch self {
        case .play: tr("Play mode", "演奏模式")
        case .hybrid: tr("Hybrid mode", "混合模式")
        case .control: tr("Control mode", "控制模式")
        }
    }
    var short: String {
        switch self {
        case .play: tr("Play", "演奏")
        case .hybrid: tr("Hybrid", "混合")
        case .control: tr("Control", "控制")
        }
    }
    var icon: String { ["play": "pianokeys", "hybrid": "slider.vertical.3", "control": "slider.horizontal.3"][rawValue]! }
    var sound: String { ["play": "Pop", "hybrid": "Bottle", "control": "Tink"][rawValue]! }
    var hint: String {
        switch self {
        case .play: tr("Everything goes to the DAW; bindings paused", "所有信号进 DAW，绑定暂停")
        case .hybrid: tr("Bindings to the Mac, the rest to the DAW", "绑定进 Mac，其余进 DAW")
        case .control: tr("Bindings active; nothing reaches the DAW", "绑定全部生效，DAW 收不到信号")
        }
    }
    var next: Mode { self == .play ? .hybrid : self == .hybrid ? .control : .play }
}

// MARK: - BetterDisplay (distributed notifications)

enum BetterDisplay {
    static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "pro.betterdisplay.BetterDisplay").isEmpty
    }
    static func set(name: String?, _ param: String, _ value: String) {
        var params: [String: String] = [param: value]
        if let n = name, !n.isEmpty { params["name"] = n }
        let body: [String: Any] = ["uuid": UUID().uuidString, "commands": ["set"], "parameters": params]
        guard let d = try? JSONSerialization.data(withJSONObject: body), let json = String(data: d, encoding: .utf8) else { return }
        DistributedNotificationCenter.default().postNotificationName(
            .init("pro.betterdisplay.BetterDisplay.request"), object: json, userInfo: nil, deliverImmediately: true)
    }
}

/// Keeps only the latest value per target and sends at most every 30 ms
final class Throttle {
    private var pending: [String: Double] = [:]
    private var scheduled = false
    let send: (String, Double) -> Void
    init(send: @escaping (String, Double) -> Void) { self.send = send }
    func push(_ key: String, _ v: Double) {
        pending[key] = v
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
            let p = self.pending; self.pending = [:]; self.scheduled = false
            for (k, v) in p { self.send(k, v) }
        }
    }
}

// MARK: - Engine

enum LearnTarget: Equatable { case none, chord, mapping(UUID) }

@MainActor
final class Engine: ObservableObject {
    static let shared = Engine()

    @Published var config = Config() {
        didSet {
            currentLang = resolveLang(config.language)
            if config != oldValue { scheduleSave(); syncRoute() }
        }
    }
    @Published var mode: Mode = .play { didSet { syncRoute() } }

    /// Hand the MIDI thread what it needs to route without us
    private func syncRoute() {
        routeState.update(RouteSnapshot(
            mode: mode,
            learning: learning != .none,
            chord: Set(config.toggleChord ?? []),
            bound: Set(config.mappings.filter { $0.number >= 0 }.map { routeKey(cc: $0.type == "cc", $0.number) })))
    }

    /// True while the settings window is on screen; live feedback (animations, last message) is skipped otherwise
    var uiActive = false { didSet { if uiActive { publishHeld(grew: false) } } }
    /// Notes held at the latest key press (what the staff shows) and the ones still down
    @Published var staffNotes: [Int] = []
    @Published var staffHeld: Set<Int> = []
    private func publishHeld(grew: Bool) {
        guard uiActive else { return }
        if grew { staffNotes = held.sorted() }
        if staffHeld != held { staffHeld = held }
    }
    var controlMode: Bool { mode == .control }
    @Published var connected: [String] = []
    @Published var allSources: [String] = []
    @Published var lastAction = "—"
    @Published var lastShort = ""                 // compact last message for the routing strip
    // Routing strip animation: wire glow (0–1) and a dot that travels the wire once (0→1)
    @Published var macGlow: Double = 0
    @Published var dawGlow: Double = 0
    @Published var macDot: CGFloat = 1
    @Published var dawDot: CGFloat = 1
    @Published var levels: [UUID: Double] = [:]   // current position of volume/brightness faders
    @Published var flash: [UUID: Double] = [:]    // brief highlight when a binding fires
    private var fadeWork: [String: DispatchWorkItem] = [:]
    private var dotAt: [Bool: Date] = [:]

    /// A message went to the Mac or the DAW: keep the wire lit, fade 0.15 s after the last one; launch a dot at most every 0.4 s
    func signal(toMac: Bool) {
        guard uiActive else { return }
        if toMac { if macGlow != 1 { macGlow = 1 } } else { if dawGlow != 1 { dawGlow = 1 } }
        fade(toMac ? "mac" : "daw") { [weak self] in if toMac { self?.macGlow = 0 } else { self?.dawGlow = 0 } }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        if let t = dotAt[toMac], Date().timeIntervalSince(t) < 0.4 { return }
        dotAt[toMac] = Date()
        if toMac { macDot = 0 } else { dawDot = 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            MainActor.assumeIsolated {
                withAnimation(.easeIn(duration: 0.4)) { if toMac { self.macDot = 1 } else { self.dawDot = 1 } }
            }
        }
    }
    private func fade(_ key: String, _ body: @escaping () -> Void) {
        fadeWork[key]?.cancel()
        let w = DispatchWorkItem { MainActor.assumeIsolated { withAnimation(.easeOut(duration: 0.6)) { body() } } }
        fadeWork[key] = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: w)
    }
    @Published var axTrusted = AXIsProcessTrusted()
    @Published var learning: LearnTarget = .none { didSet { syncRoute() } }
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var displayNames: [String] = []
    private var displays: [DDCDisplay] = []
    @Published var usingBetterDisplay = BetterDisplay.isRunning
    private var faderLevel: [UUID: Double] = [:]   // last known position of each brightness fader (0–1)
    private var sleepWork: DispatchWorkItem?
    private var sleptByFader = false

    /// At or below the threshold. Faders jitter near the bottom, so raw values ≤ 2 count as fully down.
    private func isBelow(_ m: Mapping) -> Bool {
        guard let l = faderLevel[m.id] else { return false }
        return l * 127 <= 2.5 || l * 100 <= Double(m.sleepBelow ?? 0)
    }

    /// Decide between sleeping and waking the displays from every brightness fader that has a threshold
    private func evaluateFaderSleep() {
        let armed = config.mappings.filter { $0.action == "brightness" && ($0.sleepBelow ?? 0) > 0 }
        guard !armed.isEmpty else { return }
        // Only faders moved since launch count; an unmoved fader's position is unknown
        let known = armed.filter { faderLevel[$0.id] != nil }
        guard !known.isEmpty else { return }
        let allBelow = known.allSatisfy { isBelow($0) }
        let anyAboveWake = known.contains { faderLevel[$0.id]! * 100 >= Double($0.sleepBelow!) + 3 }

        if allBelow {
            guard sleepWork == nil, CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { return }
            let w = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.sleepWork = nil
                    let still = known.allSatisfy { self.isBelow($0) }
                    if still {
                        Actions.run("/usr/bin/pmset", ["displaysleepnow"])
                        self.sleptByFader = true
                        self.lastAction = tr("Faders below threshold → displays asleep", "推子低于阈值 → 显示器睡眠")
                    }
                }
            }
            sleepWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
        } else {
            sleepWork?.cancel(); sleepWork = nil
            if anyAboveWake && sleptByFader {
                sleptByFader = false
                if CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
                    Actions.run("/usr/bin/caffeinate", ["-u", "-t", "2"])
                    lastAction = tr("Fader raised → displays awake", "推子推高 → 显示器唤醒")
                }
                // After waking, resend each fader's brightness
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    MainActor.assumeIsolated {
                        for m in self.config.mappings where m.action == "brightness" {
                            if let l = self.faderLevel[m.id] { self.applyBrightness(m, l) }
                        }
                    }
                }
            }
        }
    }

    @discardableResult
    func applyBrightness(_ m: Mapping, _ frac: Double) -> String {
        let who = m.name?.isEmpty == false ? m.name! : tr("All displays", "所有显示器")
        usingBetterDisplay = BetterDisplay.isRunning
        if usingBetterDisplay {
            // Hand off to BetterDisplay: combined brightness (hardware backlight plus software dimming below it)
            bdThrottle.push(m.name ?? "", frac)
            return "\(who) " + tr("brightness", "亮度") + " \(Int(frac * 100))%"
        } else {
            let pct = Int(frac * 100)
            let targets = (m.name ?? "").isEmpty ? displays : displays.filter { $0.name == m.name }
            for d in targets { d.setPercentAsync(pct) }
            return targets.isEmpty ? tr("Display not found: ", "找不到显示器：") + who : "\(who) " + tr("backlight", "背光") + " \(pct)%"
        }
    }

    private let bdThrottle = Throttle { name, v in
        BetterDisplay.set(name: name, "brightness", String(format: "%.3f", v))
    }

    private var client = MIDIClientRef()
    private var port = MIDIPortRef()
    private var held = Set<Int>() { didSet { if held != oldValue { publishHeld(grew: held.count > oldValue.count) } } }
    private var chordLatched = false
    private var chordCapture = Set<Int>()
    private var saveWork: DispatchWorkItem?
    private var pendingVolume: Int?

    init() {
        load()
        currentLang = resolveLang(config.language)
        mode = config.startMode.flatMap(Mode.init(rawValue:)) ?? .play
        syncRoute()
        setupMIDI()
        refreshDisplays()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Engine.shared.refreshDisplays() }
        }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated {
                let t = AXIsProcessTrusted()
                if t != self.axTrusted { self.axTrusted = t }
                if self.connected.isEmpty { self.connectSources() }
            }
        }
    }

    // Loading and saving
    func load() {
        if let d = try? Data(contentsOf: configURL), var c = try? JSONDecoder().decode(Config.self, from: d) {
            c.source = c.source.filter { !$0.isASCII || ($0.asciiValue! >= 0x20 && $0.asciiValue! != 0x7F) }
            config = c
        }
    }
    private func scheduleSave() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }
    func save() {
        try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let d = try? enc.encode(config) { try? d.write(to: configURL) }
    }

    // Permissions and launch at login
    func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        axTrusted = AXIsProcessTrustedWithOptions(opts)
        if !axTrusted {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
    }
    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { lastAction = tr("Couldn't change launch at login: ", "无法更改登录时打开：") + error.localizedDescription }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func refreshDisplays() {
        DispatchQueue.global().async {
            let ds = DDCDisplay.all()
            for d in ds { _ = d.read() }   // one read to learn the maximum
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.displays = ds
                    var names = NSScreen.screens.map(\.localizedName)
                    for n in ds.map(\.name) where !names.contains(n) { names.append(n) }
                    self.displayNames = names
                }
            }
        }
    }

    func toggleMode() { setMode(mode.next) }

    func setMode(_ m: Mode) {
        guard m != mode else { return }
        mode = m
        if m == .control { releaseForwarded() }
        NSSound(named: m.sound)?.play()
        lastAction = tr("Switched to ", "已切换到") + m.title
    }

    // MIDI
    private func setupMIDI() {
        MIDIClientCreateWithBlock("Midivisi" as CFString, &client) { n in
            if n.pointee.messageID == .msgSetupChanged {
                DispatchQueue.main.async { MainActor.assumeIsolated { Engine.shared.connectSources() } }
            }
        }
        MIDIInputPortCreateWithProtocol(client, "in" as CFString, ._1_0, &port) { list, _ in
            for packet in list.unsafeSequence() {
                let words = withUnsafeBytes(of: packet.pointee.words) { raw in
                    Array(raw.bindMemory(to: UInt32.self).prefix(Int(packet.pointee.wordCount)))
                }
                var i = 0
                while i < words.count {
                    let mt = words[i] >> 28
                    let len: Int = [0, 1, 2]
                        .contains(mt) ? 1 : (mt == 3 || mt == 4) ? 2 : (mt == 5) ? 4 : 1
                    let msg = Array(words[i..<min(i + len, words.count)])
                    i += len
                    if routeFast(msg) {
                        DispatchQueue.main.async { MainActor.assumeIsolated { Engine.shared.observe(msg) } }
                    } else {
                        DispatchQueue.main.async { MainActor.assumeIsolated { Engine.shared.receive(msg) } }
                    }
                }
            }
        }
        // Virtual MIDI source: the DAW listens here, which enables passthrough and Hybrid mode
        MIDISourceCreateWithProtocol(client, "Midivisi" as CFString, ._1_0, &dawPort)
        MIDIObjectSetIntegerProperty(dawPort, kMIDIPropertyUniqueID, 0x4D44_5653)   // "MDVS", so DAWs remember the port
        MIDIObjectSetStringProperty(dawPort, kMIDIPropertyManufacturer, "Midivisi" as CFString)
        connectSources()
    }

    func connectSources() {
        var found: [String] = [], all: [String] = []
        for i in 0..<MIDIGetNumberOfSources() {
            let src = MIDIGetSource(i)
            if src == dawPort { continue }   // never listen to our own output
            var cf: Unmanaged<CFString>?
            MIDIObjectGetStringProperty(src, kMIDIPropertyDisplayName, &cf)
            let name = (cf?.takeRetainedValue() as String?) ?? "?"
            all.append(name)
            if config.source.isEmpty || name == config.source {
                MIDIPortDisconnectSource(port, src)
                MIDIPortConnectSource(port, src, nil)
                found.append(name)
            } else {
                MIDIPortDisconnectSource(port, src)   // drop the previous device when switching
            }
        }
        connected = found
        allSources = all
    }

    // MARK: Passthrough (slow path: messages the MIDI thread handed to us)
    private var pendingChord: [Int: [UInt32]] = [:]  // chord notes are held briefly until we know they are not the toggle chord
    private var chordTriggered = false

    private func forward(_ words: [UInt32]) { sendToDAW(words) }

    /// A held chord note is released as a normal key: run its binding if it has one, otherwise forward it
    private func releasePending(_ number: Int) {
        guard let pend = pendingChord.removeValue(forKey: number) else { return }
        let w = pend[0]
        let ch = Int((w >> 16) & 0x0F) + 1, vel = Int(w & 0x7F)
        if !runMappings(type: "note", number: number, channel: ch, value: vel) { forwardNoteOn(pend) }
    }

    private func forwardNoteOn(_ words: [UInt32]) {
        guard !controlMode else { return }
        signal(toMac: false)
        let w = words[0]
        routeState.markForwarded(Int((w >> 16) & 0x0F) << 8 | Int((w >> 8) & 0x7F))
        forward(words)
    }

    /// On entering Control mode, end notes already sent to the DAW so nothing hangs
    private func releaseForwarded() {
        var channels = Set<Int>([0])
        for key in routeState.takeAllForwarded() {
            let ch = key >> 8, note = key & 0x7F
            channels.insert(ch)
            forward([0x2080_0000 | UInt32(ch) << 16 | UInt32(note) << 8])
        }
        for ch in channels { forward([0x20B0_4000 | UInt32(ch) << 16]) }   // sustain pedal up
    }

    /// A message the MIDI thread already forwarded: only keep held notes and live feedback up to date
    func observe(_ words: [UInt32]) {
        let w = words[0]
        if w >> 28 == 0x2 {
            let status = UInt8((w >> 16) & 0xFF), number = Int((w >> 8) & 0x7F), value = Int(w & 0x7F)
            let kind = status & 0xF0
            if kind == 0x80 || (kind == 0x90 && value == 0) { held.remove(number) }
            else if kind == 0x90 { held.insert(number) }
            if kind == 0x90 || kind == 0xB0 { showLast(type: kind == 0x90 ? "note" : "cc", number: number, value: value) }
        }
        signal(toMac: false)
    }

    private func showLast(type: String, number: Int, value: Int) {
        guard uiActive else { return }
        lastShort = type == "note" ? "\(noteName(number))  " + tr("velocity", "力度") + " \(value)" : "CC \(number)  " + tr("value", "值") + " \(value)"
    }

    func receive(_ words: [UInt32]) {
        let w = words[0]
        guard w >> 28 == 0x2 else {          // SysEx and other non-channel messages: forward unless in Control mode
            if !controlMode { forward(words); signal(toMac: false) }
            return
        }
        let status = UInt8((w >> 16) & 0xFF), number = Int((w >> 8) & 0x7F), value = Int(w & 0x7F)
        let kind = status & 0xF0
        let noteKey = Int(status & 0x0F) << 8 | number
        let isNoteOff = kind == 0x80 || (kind == 0x90 && value == 0)
        let isNoteOn = kind == 0x90 && value > 0
        let chord = Set(config.toggleChord ?? [])

        if isNoteOff {
            // if the note-on is still held, release it before handling the note-off
            releasePending(number)
            _ = handle(status: status, number: number, value: value)
            if routeState.takeForwarded(noteKey) { forward(words) }
            return
        }

        if isNoteOn && chord.count >= 2 && chord.contains(number) && learning == .none {
            pendingChord[number] = words
            _ = handle(status: status, number: number, value: value)   // may trigger the toggle
            if chordTriggered {
                chordTriggered = false
                for n in chord { pendingChord.removeValue(forKey: n) }   // the toggle chord itself never reaches the DAW
            } else {
                // chord not completed within 150 ms → treat as a single key
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    MainActor.assumeIsolated { self.releasePending(number) }
                }
            }
            return
        }

        let consumed = handle(status: status, number: number, value: value)
        if consumed || controlMode { return }
        if isNoteOn { forwardNoteOn(words) } else { forward(words); signal(toMac: false) }
    }

    /// Handle one message; returns true when Midivisi consumed it and it must not reach the DAW
    @discardableResult
    func handle(status: UInt8, number: Int, value: Int) -> Bool {
        let kind = status & 0xF0
        let channel = Int(status & 0x0F) + 1
        let chord = Set(config.toggleChord ?? [])

        // note off
        if kind == 0x80 || (kind == 0x90 && value == 0) {
            held.remove(number)
            if chordLatched && held.isDisjoint(with: chord) { chordLatched = false }
            if learning == .chord && held.isEmpty && chordCapture.count >= 2 {
                config.toggleChord = chordCapture.sorted()
                chordCapture = []
                learning = .none
                chordLatched = false
            }
            return false
        }
        let type: String
        switch kind {
        case 0x90: type = "note"; held.insert(number)
        case 0xB0: type = "cc"
        default: return false
        }
        showLast(type: type, number: number, value: value)

        // Learning
        switch learning {
        case .chord:
            if type == "note" { chordCapture.formUnion(held) }
            return true
        case .mapping(let id):
            if type == "cc" && value == 0 { return true }
            if let i = config.mappings.firstIndex(where: { $0.id == id }) {
                config.mappings[i].type = type
                config.mappings[i].number = number
                if type == "cc" && config.mappings[i].action == "media" && config.mappings[i].key == nil {
                    config.mappings[i].key = "playpause"
                }
            }
            learning = .none
            return true
        case .none: break
        }

        // Toggle chord
        if type == "note" && chord.contains(number) && chord.count >= 2 {
            if !chordLatched && chord.isSubset(of: held) {
                chordLatched = true
                chordTriggered = true
                toggleMode()
            }
            return true
        }

        return runMappings(type: type, number: number, channel: channel, value: value)
    }

    /// Run matching bindings; returns whether the message was consumed
    func runMappings(type: String, number: Int, channel: Int, value: Int) -> Bool {
        var consumed = false
        for m in config.mappings where m.type == type && m.number == number && (m.channel == nil || m.channel == channel) {
            guard mode != .play else { continue }
            consumed = true
            if type == "cc" && !["volume", "brightness"].contains(m.action) && value == 0 { continue }
            perform(m, value: value)
            signal(toMac: true)
        }
        return consumed
    }

    func perform(_ m: Mapping, value: Int) {
        var desc = m.label?.isEmpty == false ? m.label! : (actionNames.first { $0.0 == m.action }?.1 ?? m.action)
        if uiActive {
            flash[m.id] = 1
            let id = m.id
            fade(id.uuidString) { [weak self] in self?.flash[id] = 0 }
        }
        if m.action == "volume" || m.action == "brightness" { levels[m.id] = Double(value) / 127 }
        switch m.action {
        case "media":
            if let k = m.key, let c = nxKeys[k] { Actions.media(c) }
        case "key":
            if let k = m.key, !Actions.combo(k) { desc = tr("Unknown key: ", "无法识别按键：") + k }
        case "shell":
            if let c = m.command, !c.isEmpty { Actions.run("/bin/zsh", ["-lc", c]) }
        case "shortcut":
            if let n = m.name, !n.isEmpty { Actions.run("/usr/bin/shortcuts", ["run", n]) }
        case "app":
            if let n = m.name, !n.isEmpty { Actions.run("/usr/bin/open", ["-a", n]) }
        case "displaysleep":
            if CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
                Actions.run("/usr/bin/caffeinate", ["-u", "-t", "2"])   // simulate user activity to wake the displays
                desc = tr("Displays awake", "显示器已唤醒")
            } else {
                Actions.run("/usr/bin/pmset", ["displaysleepnow"])      // displays only; the Mac keeps running
                desc = tr("Displays asleep", "显示器已睡眠")
            }
        case "volume":
            let v = value * 100 / 127
            let first = pendingVolume == nil
            pendingVolume = v
            if first {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    MainActor.assumeIsolated {
                        if let v = self.pendingVolume {
                            NSAppleScript(source: "set volume output volume \(v)")?.executeAndReturnError(nil)
                        }
                        self.pendingVolume = nil
                    }
                }
            }
            desc = tr("Volume", "音量") + " \(v)%"
        case "brightness":
            let frac = Double(value) / 127
            faderLevel[m.id] = frac
            defer { evaluateFaderSleep() }
            let who = m.name?.isEmpty == false ? m.name! : tr("All displays", "所有显示器")
            // While a fader has the displays asleep, send no brightness, or BetterDisplay/DDC may wake them
            if sleptByFader && CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
                desc = who + tr(" asleep (raise above the threshold to wake)", " 已睡眠（推到阈值以上唤醒）")
            } else {
                desc = applyBrightness(m, frac)
            }
        default: break
        }
        lastAction = desc
    }
}

