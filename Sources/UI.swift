// Midivisi interface: routing strip (where signals go), bindings list, settings column
import SwiftUI
import AppKit

// MARK: - Colors: teal = to the Mac, amber = to the DAW, everywhere

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    static func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { ap in
            ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
        })
    }
}

enum Palette {
    static let mac = Color.dyn(0x1F8A84, 0x4CC9BF)
    static let daw = Color.dyn(0xB06F0A, 0xF0B03C)
    static let strip = Color.dyn(0xE7EAED, 0x232629)
    static let node = Color(nsColor: .controlBackgroundColor)
    static let rule = Color(nsColor: .separatorColor)
}

// MARK: - Shortcut recorder

/// Click, then press a key combination on the Mac keyboard
struct ShortcutRecorder: View {
    @Binding var value: String?
    final class St: ObservableObject { @Published var recording = false; var monitor: Any? }
    @StateObject private var st = St()
    var recording: Bool { st.recording }

    static let names: [CGKeyCode: String] = Dictionary(keyCodes.map { ($0.value, $0.key) }, uniquingKeysWith: { a, b in a.count <= b.count ? a : b })

    var body: some View {
        Button {
            recording ? stop() : start()
        } label: {
            Text(recording ? tr("Press keys… (Esc cancels)", "按下组合键…（Esc 取消）") : (value?.isEmpty == false ? pretty(value!) : tr("Record shortcut", "录制快捷键")))
                .frame(minWidth: 120)
        }
        .tint(recording ? .orange : nil)
        .onDisappear { stop() }
    }

    func start() {
        st.recording = true
        st.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { ev in
            if ev.keyCode == 53 && ev.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty {
                stop(); return nil
            }
            var parts: [String] = []
            let f = ev.modifierFlags
            if f.contains(.control) { parts.append("ctrl") }
            if f.contains(.option) { parts.append("opt") }
            if f.contains(.shift) { parts.append("shift") }
            if f.contains(.command) { parts.append("cmd") }
            if let n = Self.names[CGKeyCode(ev.keyCode)] { parts.append(n) } else { return nil }
            value = parts.joined(separator: "+")
            stop()
            return nil
        }
    }
    func stop() {
        st.recording = false
        if let m = st.monitor { NSEvent.removeMonitor(m); st.monitor = nil }
    }
    func pretty(_ s: String) -> String {
        s.split(separator: "+").map { p -> String in
            switch p { case "cmd": "⌘"; case "shift": "⇧"; case "opt": "⌥"; case "ctrl": "⌃"
            case "left": "←"; case "right": "→"; case "up": "↑"; case "down": "↓"; case "space": "Space"
            default: p.uppercased() }
        }.joined()
    }
}

/// Presets: choosing one adds a binding and starts learning its control
var presets: [(String, Mapping)] { [
    (tr("Play / pause", "播放 / 暂停"), Mapping(action: "media", key: "playpause", label: tr("Play / pause", "播放 / 暂停"))),
    (tr("Previous track", "上一首"), Mapping(action: "media", key: "prev", label: tr("Previous track", "上一首"))),
    (tr("Next track", "下一首"), Mapping(action: "media", key: "next", label: tr("Next track", "下一首"))),
    (tr("Volume up", "音量 +"), Mapping(action: "media", key: "volup", label: tr("Volume up", "音量 +"))),
    (tr("Volume down", "音量 −"), Mapping(action: "media", key: "voldown", label: tr("Volume down", "音量 −"))),
    (tr("Mute", "静音"), Mapping(action: "media", key: "mute", label: tr("Mute", "静音"))),
    (tr("Volume fader or knob", "音量推子或旋钮"), Mapping(type: "cc", action: "volume", label: tr("Volume", "音量"))),
    (tr("Brightness fader (pick a display)", "亮度推子（选显示器）"), Mapping(type: "cc", action: "brightness", name: "", label: tr("Brightness", "亮度"))),
    (tr("Screenshot (area)", "截图（区域）"), Mapping(action: "key", key: "cmd+shift+4", label: tr("Screenshot", "截图"))),
    (tr("Mission Control", "调度中心"), Mapping(action: "key", key: "ctrl+up", label: tr("Mission Control", "调度中心"))),
    (tr("Desktop to the left", "左边的桌面"), Mapping(action: "key", key: "ctrl+left", label: tr("Desktop left", "左桌面"))),
    (tr("Desktop to the right", "右边的桌面"), Mapping(action: "key", key: "ctrl+right", label: tr("Desktop right", "右桌面"))),
    (tr("Switch app", "切换 App"), Mapping(action: "key", key: "cmd+tab", label: tr("Switch app", "切换 App"))),
    ("Spotlight", Mapping(action: "key", key: "cmd+space", label: "Spotlight")),
    (tr("Lock screen", "锁屏"), Mapping(action: "key", key: "ctrl+cmd+q", label: tr("Lock screen", "锁屏"))),
    (tr("Display sleep / wake (one key)", "息屏 / 唤醒（同一个键）"), Mapping(action: "displaysleep", label: tr("Display sleep", "息屏"))),
] }

// MARK: - Routing strip

/// From the keyboard, straight through Midivisi, then curving to the Mac or the DAW
struct RouteWire: Shape {
    var a: CGPoint, b: CGPoint, c: CGPoint
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        let mx = (b.x + c.x) / 2
        p.addCurve(to: c, control1: CGPoint(x: mx, y: b.y), control2: CGPoint(x: mx, y: c.y))
        return p
    }
}

/// A dot that travels the wire once; t animates from 0 to 1
struct RouteDot: Shape {
    var a: CGPoint, b: CGPoint, c: CGPoint, t: CGFloat
    var animatableData: CGFloat { get { t } set { t = newValue } }
    func path(in r: CGRect) -> Path {
        guard t > 0.001, t < 0.999,
              let pt = RouteWire(a: a, b: b, c: c).path(in: r).trimmedPath(from: 0, to: t).currentPoint
        else { return Path() }
        return Path(ellipseIn: CGRect(x: pt.x - 4, y: pt.y - 4, width: 8, height: 8))
    }
}

struct Node<Content: View>: View {
    var active = true
    var tint: Color? = nil
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Palette.node))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(active && tint != nil ? tint!.opacity(0.7) : Palette.rule, lineWidth: 1))
            .opacity(active ? 1 : 0.55)
    }
}

struct RoutingStrip: View {
    @ObservedObject var engine: Engine
    static let height: CGFloat = 178

    var macOn: Bool { engine.mode != .play }
    var dawOn: Bool { engine.mode != .control }
    var bound: Int { engine.config.mappings.filter { $0.number >= 0 }.count }

    var body: some View {
        GeometryReader { g in
            let W = g.size.width, H = Self.height
            let top: CGFloat = 30                       // room for the traffic lights
            let cy = top + (H - top - 26) / 2
            let leftW: CGFloat = 176, centerW: CGFloat = 288, rightW: CGFloat = 236
            let leftX: CGFloat = 20 + leftW / 2, centerX = W / 2, rightX = W - 20 - rightW / 2
            let macY = cy - 36, dawY = cy + 36
            let a = CGPoint(x: leftX + leftW / 2, y: cy)
            let b = CGPoint(x: centerX + centerW / 2, y: cy)
            let toMac = CGPoint(x: rightX - rightW / 2, y: macY)
            let toDaw = CGPoint(x: rightX - rightW / 2, y: dawY)

            ZStack {
                // Wires: the input segment is neutral, branches take their destination's color
                Path { p in p.move(to: a); p.addLine(to: b) }
                    .stroke(Color.secondary.opacity(engine.connected.isEmpty ? 0.25 : 0.45 + 0.4 * max(engine.macGlow, engine.dawGlow)),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: engine.connected.isEmpty ? [4, 5] : []))
                wire(b, b, toDaw, on: dawOn, color: Palette.daw, glow: engine.dawGlow)
                wire(b, b, toMac, on: macOn, color: Palette.mac, glow: engine.macGlow)
                RouteDot(a: a, b: b, c: toDaw, t: engine.dawDot).fill(Palette.daw)
                RouteDot(a: a, b: b, c: toMac, t: engine.macDot).fill(Palette.mac)

                // Keyboard
                Node(active: !engine.connected.isEmpty) {
                    HStack(spacing: 10) {
                        Image(systemName: "pianokeys").font(.system(size: 18)).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(engine.connected.first ?? tr("No keyboard", "键盘未连接"))
                                .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Text(engine.connected.isEmpty ? tr("Choose a device on the right", "在右侧选择设备") : (engine.lastShort.isEmpty ? tr("Waiting for input", "等待信号") : engine.lastShort))
                                .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .frame(width: leftW, height: 54).position(x: leftX, y: cy)

                // Midivisi: mode switch
                Node {
                    VStack(spacing: 7) {
                        Picker("", selection: Binding(get: { engine.mode }, set: { engine.setMode($0) })) {
                            ForEach(Mode.allCases, id: \.self) { Text($0.short).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden()
                        Text(engine.mode.hint).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
                .frame(width: centerW, height: 64).position(x: centerX, y: cy)

                Text((engine.config.toggleChord ?? []).isEmpty ? tr("Record a toggle chord on the right to switch modes from the keyboard", "在右侧录制一个切换和弦，就能在琴上切模式")
                     : tr("Hold ", "同时按 ") + (engine.config.toggleChord ?? []).map(noteName).joined(separator: " + ") + tr(" to cycle modes", " 依次切换"))
                    .font(.system(size: 11)).foregroundStyle(.tertiary)
                    .position(x: centerX, y: cy + 32 + 15)

                // Mac
                Node(active: macOn, tint: Palette.mac) {
                    dest("desktopcomputer", "Mac", color: Palette.mac,
                         sub: !macOn ? tr("Bindings paused", "绑定暂停") : (engine.lastAction == "—" ? "\(bound) " + tr("bindings active", "个绑定生效") : engine.lastAction))
                }
                .frame(width: rightW, height: 48).position(x: rightX, y: macY)

                // DAW
                Node(active: dawOn, tint: Palette.daw) {
                    dest("waveform", "DAW", color: Palette.daw,
                         sub: dawOn ? (engine.mode == .hybrid ? tr("The rest, via Midivisi", "其余信号，经 Midivisi") : tr("Everything, via Midivisi", "全部信号，经 Midivisi")) : tr("Nothing sent", "不发送"))
                }
                .frame(width: rightW, height: 48).position(x: rightX, y: dawY)
            }
        }
        .frame(height: Self.height)
    }

    func wire(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, on: Bool, color: Color, glow: Double) -> some View {
        RouteWire(a: a, b: b, c: c)
            .stroke(on ? color.opacity(0.45 + 0.55 * glow) : Palette.rule,
                    style: StrokeStyle(lineWidth: on ? 2 + 1.5 * glow : 1.5, lineCap: .round, dash: on ? [] : [4, 5]))
    }

    func dest(_ icon: String, _ title: String, color: Color, sub: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 15)).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(sub).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

// MARK: - Bindings list

struct LevelMeter: View {
    var level: Double?
    var threshold: Int?
    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Palette.rule)
            Capsule().fill(Palette.mac).frame(width: 72 * CGFloat(level ?? 0))
            if let t = threshold, t > 0 {
                Rectangle().fill(Color.primary.opacity(0.75)).frame(width: 1.5, height: 10)
                    .offset(x: 72 * CGFloat(t) / 100 - 0.75)
            }
        }
        .frame(width: 72, height: 4)
        .help(level == nil ? tr("Move this control to see its position", "动一下这个控件就能看到位置") : tr("Now at ", "当前 ") + "\(Int(level! * 100))%")
    }
}

struct TriggerChip: View {
    @Binding var m: Mapping
    @ObservedObject var engine: Engine
    var learning: Bool { engine.learning == .mapping(m.id) }
    var live: Bool { engine.mode != .play }
    var text: String { m.number < 0 ? tr("Unbound", "未绑定") : m.type == "note" ? noteName(m.number) : "CC \(m.number)" }
    var icon: String { m.number < 0 ? "questionmark" : m.type == "note" ? "pianokeys" : "slider.vertical.3" }

    var body: some View {
        let tint: Color = learning ? .orange : (live ? Palette.mac : .secondary)
        Button {
            engine.learning = learning ? .none : .mapping(m.id)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 10, weight: .semibold))
                Text(learning ? tr("Move it…", "动一下…") : text).font(.system(size: 12, weight: .medium)).monospacedDigit()
            }
            .foregroundStyle(tint)
            .frame(width: 96, height: 24)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(tint.opacity(0.10 + 0.35 * (engine.flash[m.id] ?? 0))))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(tint.opacity(learning ? 0.9 : 0.35), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(learning ? tr("Press a key, turn a knob or move a fader. Click again to cancel.", "在键盘上按键、拧旋钮或推推子；再点一次取消") : tr("Click to bind a different control", "点一下重新绑定"))
    }
}

struct MappingRow: View {
    @Binding var m: Mapping
    @ObservedObject var engine: Engine
    var onDelete: () -> Void
    var continuous: Bool { m.action == "volume" || m.action == "brightness" }

    var body: some View {
        HStack(spacing: 12) {
            TriggerChip(m: $m, engine: engine)

            TextField(tr("Name", "名称"), text: Binding(get: { m.label ?? "" }, set: { m.label = $0 }))
                .textFieldStyle(.plain).font(.system(size: 13, weight: .medium))
                .frame(width: 100)

            Picker("", selection: $m.action) {
                ForEach(actionNames, id: \.0) { Text($0.1).tag($0.0) }
            }
            .labelsHidden().frame(width: 150)

            detail

            Spacer(minLength: 0)

            Button(action: { engine.perform(m, value: 127) }) { Image(systemName: "play.fill") }
                .buttonStyle(.borderless).foregroundStyle(.secondary).help(tr("Try it", "试一下"))
                .opacity(continuous ? 0 : 1).disabled(continuous)
            Button(action: onDelete) { Image(systemName: "trash") }
                .buttonStyle(.borderless).foregroundStyle(.secondary).help(tr("Delete binding", "删除绑定"))
        }
        .textFieldStyle(.roundedBorder)
        .padding(.horizontal, 20).padding(.vertical, 9)
    }

    @ViewBuilder var detail: some View {
        switch m.action {
        case "media":
            Picker("", selection: Binding(get: { m.key ?? "playpause" }, set: { m.key = $0 })) {
                ForEach(mediaNames, id: \.0) { Text($0.1).tag($0.0) }
            }.labelsHidden().frame(width: 130, alignment: .leading)
        case "key":
            ShortcutRecorder(value: $m.key)
        case "shell":
            TextField(tr("Command, e.g. open -a Music", "命令，例如 open -a Music"), text: Binding(get: { m.command ?? "" }, set: { m.command = $0 }))
                .frame(minWidth: 180)
        case "shortcut":
            TextField(tr("Shortcut name", "快捷指令名称"), text: Binding(get: { m.name ?? "" }, set: { m.name = $0 })).frame(minWidth: 180)
        case "app":
            TextField(tr("App name, e.g. Safari", "App 名称，例如 Safari"), text: Binding(get: { m.name ?? "" }, set: { m.name = $0 })).frame(minWidth: 180)
        case "volume":
            LevelMeter(level: engine.levels[m.id], threshold: nil)
        case "brightness":
            Picker("", selection: Binding(get: { m.name ?? "" }, set: { m.name = $0 })) {
                Text(tr("All displays", "所有显示器")).tag("")
                ForEach(engine.displayNames, id: \.self) { Text($0).tag($0) }
                if let n = m.name, !n.isEmpty, !engine.displayNames.contains(n) { Text(n + tr(" (disconnected)", "（未连接）")).tag(n) }
            }.labelsHidden().frame(width: 130, alignment: .leading)
            LevelMeter(level: engine.levels[m.id], threshold: m.sleepBelow)
            Stepper(value: Binding(get: { m.sleepBelow ?? 0 }, set: { m.sleepBelow = $0 == 0 ? nil : $0 }), in: 0...30) {
                Text((m.sleepBelow ?? 0) == 0 ? tr("Never sleeps", "不关屏") : tr("Sleeps below ", "低于 ") + "\(m.sleepBelow!)%" + tr("", " 关屏"))
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 104, alignment: .trailing)
            }
            .fixedSize()
            .help(tr("Below this position the display sleeps while the Mac keeps running. 0 turns it off.", "推子低于这个位置时关显示器，电脑不睡眠；0 = 不关屏"))
        case "displaysleep":
            Text(tr("Press once to sleep the displays, again to wake them", "按一下关屏，再按一下点亮")).font(.system(size: 12)).foregroundStyle(.secondary)
        default:
            EmptyView()
        }
    }
}

struct MappingsPane: View {
    @ObservedObject var engine: Engine

    /// Grouped by control type; unbound rows first so the one being learned is visible
    struct Group { let title: String; let icon: String; let match: (Mapping) -> Bool }
    var groups: [Group] { [
        Group(title: tr("Waiting for a control", "等待绑定"), icon: "questionmark.circle", match: { $0.number < 0 }),
        Group(title: tr("Faders and knobs", "推子和旋钮"), icon: "slider.vertical.3", match: { $0.number >= 0 && $0.type == "cc" }),
        Group(title: tr("Keys and pads", "琴键和打击垫"), icon: "pianokeys", match: { $0.number >= 0 && $0.type == "note" }),
    ] }

    /// Within a group, sort by CC number or pitch; ties keep the order they were added
    func ids(in g: Group) -> [UUID] {
        engine.config.mappings.enumerated()
            .filter { g.match($0.element) }
            .sorted { ($0.element.number, $0.offset) < ($1.element.number, $1.offset) }
            .map(\.element.id)
    }

    /// Bind by id so deleting a row never leaves a stale index behind
    func binding(_ id: UUID) -> Binding<Mapping> {
        Binding(
            get: { engine.config.mappings.first { $0.id == id } ?? Mapping(id: id) },
            set: { v in
                if let i = engine.config.mappings.firstIndex(where: { $0.id == id }) { engine.config.mappings[i] = v }
            })
    }

    func add(_ preset: Mapping) {
        var m = preset
        m.id = UUID()
        m.number = -1
        engine.config.mappings.append(m)
        engine.learning = .mapping(m.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(tr("Bindings", "绑定")).font(.system(size: 15, weight: .semibold))
                Text("\(engine.config.mappings.count)").font(.system(size: 13)).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Menu {
                    ForEach(presets, id: \.0) { p in Button(p.0) { add(p.1) } }
                    Divider()
                    Button(tr("Custom shortcut…", "自定义快捷键…")) { add(Mapping(action: "key")) }
                    Button(tr("Shell command…", "Shell 命令…")) { add(Mapping(action: "shell")) }
                    Button(tr("Run shortcut…", "运行快捷指令…")) { add(Mapping(action: "shortcut")) }
                    Button(tr("Open app…", "打开 App…")) { add(Mapping(action: "app")) }
                } label: { Label(tr("Add binding", "添加绑定"), systemImage: "plus") }
                .fixedSize()
            }
            .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 8)

            if engine.config.mappings.isEmpty {
                VStack(spacing: 6) {
                    Text(tr("No bindings yet", "还没有绑定")).font(.system(size: 13, weight: .medium))
                    Text(tr("Choose Add binding, pick what it should do, then move the control on your keyboard.", "点「添加绑定」选一个功能，然后在键盘上动一下要用的控件"))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(groups, id: \.title) { g in
                            let ids = ids(in: g)
                            if !ids.isEmpty {
                                HStack(spacing: 6) {
                                    Image(systemName: g.icon).font(.system(size: 10, weight: .semibold))
                                    Text(g.title).font(.system(size: 12, weight: .semibold))
                                    Text("\(ids.count)").font(.system(size: 12)).monospacedDigit().foregroundStyle(.tertiary)
                                }
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 2)
                                ForEach(ids, id: \.self) { id in
                                    MappingRow(m: binding(id), engine: engine) {
                                        engine.config.mappings.removeAll { $0.id == id }
                                    }
                                    if id != ids.last { Divider().padding(.leading, 20) }
                                }
                            }
                        }
                    }
                    .padding(.bottom, 12)
                }
            }
        }
    }
}

// MARK: - Settings column

struct SideSection<Content: View>: View {
    var title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            content
        }
    }
}

struct SidePane: View {
    @ObservedObject var engine: Engine

    var startMode: Binding<Mode> {
        Binding(get: { engine.config.startMode.flatMap(Mode.init(rawValue:)) ?? .play },
                set: { engine.config.startMode = $0.rawValue })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                SideSection(title: tr("Keyboard", "键盘")) {
                    Picker("", selection: Binding(
                        get: { engine.config.source },
                        set: { engine.config.source = $0; engine.connectSources() })) {
                        Text(tr("All devices", "全部设备")).tag("")
                        ForEach(engine.allSources, id: \.self) { Text($0).tag($0) }
                        if !engine.config.source.isEmpty && !engine.allSources.contains(engine.config.source) {
                            Text(engine.config.source + tr(" (not connected)", "（未接入）")).tag(engine.config.source)
                        }
                    }
                    .labelsHidden()
                    HStack(spacing: 6) {
                        Circle().fill(engine.connected.isEmpty ? Color.red : Color.green).frame(width: 7, height: 7)
                        Text(engine.connected.isEmpty ? tr("Not connected", "未连接") : tr("Connected", "已连接")).font(.system(size: 12))
                        Spacer()
                        Button(tr("Reconnect", "重新连接")) { engine.connectSources() }.controlSize(.small)
                    }
                    HStack {
                        Text(tr("Toggle chord", "切换和弦")).font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer()
                        Text((engine.config.toggleChord ?? []).isEmpty ? tr("Not set", "未设置") : (engine.config.toggleChord ?? []).map(noteName).joined(separator: " + "))
                            .font(.system(size: 12, weight: .medium)).monospacedDigit()
                    }
                    Button(engine.learning == .chord ? tr("Hold the keys together, then release…", "同时按住几个键，然后松开…") : tr("Record chord", "录制和弦")) {
                        engine.learning = engine.learning == .chord ? .none : .chord
                    }
                    .controlSize(.small)
                    .tint(engine.learning == .chord ? .orange : nil)
                }

                SideSection(title: tr("Startup", "启动")) {
                    Text(tr("Mode at launch", "打开时进入")).font(.system(size: 12)).foregroundStyle(.secondary)
                    Picker("", selection: startMode) {
                        ForEach(Mode.allCases, id: \.self) { Text($0.short).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    Toggle(tr("Open at login", "登录时自动打开"), isOn: Binding(get: { engine.launchAtLogin }, set: { engine.setLaunchAtLogin($0) }))
                        .toggleStyle(.switch).controlSize(.small).font(.system(size: 12))
                }

                SideSection(title: tr("System", "系统")) {
                    HStack {
                        Text(tr("Language", "语言")).font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer()
                        Picker("", selection: Binding(
                            get: { Lang(rawValue: engine.config.language ?? "system") ?? .system },
                            set: { engine.config.language = $0 == .system ? nil : $0.rawValue })) {
                            ForEach(Lang.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        .labelsHidden().fixedSize()
                    }
                    if engine.axTrusted {
                        Label(tr("Accessibility access granted", "辅助功能已授权"), systemImage: "checkmark.circle")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(tr("No Accessibility access, so shortcuts and media keys won't work", "没有辅助功能权限，快捷键和媒体键不会生效"), systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 12)).foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                            Button(tr("Open Privacy Settings", "打开隐私设置")) { engine.requestAccessibility() }.controlSize(.small)
                        }
                    }
                    Label(engine.usingBetterDisplay ? tr("Brightness via BetterDisplay", "亮度经 BetterDisplay") : tr("Brightness via DDC (BetterDisplay not running)", "亮度经 DDC（BetterDisplay 未运行）"),
                          systemImage: "sun.max")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                SideSection(title: tr("DAW setup", "DAW 设置")) {
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 1).fill(Palette.daw).frame(width: 2)
                        Text(tr("In your DAW's MIDI inputs, enable Midivisi and disable your keyboard's own input, or the DAW receives everything twice.", "在 DAW 的 MIDI 输入里勾选 Midivisi，并取消勾选键盘本身的输入，否则 DAW 会收到两份信号。"))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Window

struct SettingsView: View {
    @ObservedObject var engine = Engine.shared
    var body: some View {
        VStack(spacing: 0) {
            RoutingStrip(engine: engine).background(Palette.strip)
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    NowPlayingCard(engine: engine)
                    Divider()
                    MappingsPane(engine: engine).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Divider()
                SidePane(engine: engine).frame(width: 268)
            }
        }
        .frame(minWidth: 1080, minHeight: 600)
        .ignoresSafeArea(.container, edges: .top)
    }
}

struct MenuContent: View {
    @ObservedObject var engine = Engine.shared

    var body: some View {
        Text(engine.connected.isEmpty ? tr("No keyboard connected", "键盘未连接") : tr("Connected: ", "已连接：") + engine.connected.joined(separator: ", "))
        if !engine.axTrusted { Button(tr("Grant Accessibility Access…", "授权辅助功能…")) { engine.requestAccessibility() } }
        Divider()
        Picker(tr("Mode", "模式"), selection: Binding(get: { engine.mode }, set: { engine.setMode($0) })) {
            ForEach(Mode.allCases, id: \.self) { m in Label(m.title, systemImage: m.icon).tag(m) }
        }
        .pickerStyle(.inline)
        Text(engine.mode.hint)
        Divider()
        Button(tr("Settings…", "设置…")) { AppDelegate.shared.showSettings() }.keyboardShortcut(",")
        Divider()
        Button(tr("Quit Midivisi", "退出 Midivisi")) { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate!
    private var window: NSWindow?
    override init() { super.init(); AppDelegate.shared = self }

    func applicationDidFinishLaunching(_ n: Notification) {
        let args = CommandLine.arguments
        if args.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
        // Debug: --lang en|zh renders one language without changing the saved setting
        if let i = args.firstIndex(of: "--lang"), i + 1 < args.count {
            langOverride = Lang(rawValue: args[i + 1]); currentLang = resolveLang(nil)
        }
        if args.contains("--light") { NSApp.appearance = NSAppearance(named: .aqua) }
        if args.contains("--settings") { showSettings() }
        // Debug: --snapshot <path> renders the settings window to a PNG
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            let path = args[i + 1]
            showSettings()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                MainActor.assumeIsolated {
                    guard let v = self.window?.contentView?.superview ?? self.window?.contentView,
                          let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                }
            }
        }
        // Right after launch the system may briefly report "not trusted"; check again after 3 s to avoid a false prompt
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            MainActor.assumeIsolated {
                let e = Engine.shared
                e.axTrusted = AXIsProcessTrusted()
                if !e.axTrusted { e.requestAccessibility() }
            }
        }
    }

    /// Opening the app again from Finder or Launchpad shows the settings window
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings(); return true
    }

    func showSettings() {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView())
            host.sizingOptions = []
            let w = NSWindow(contentViewController: host)
            w.title = "Midivisi"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.contentMinSize = NSSize(width: 1080, height: 600)
            w.setContentSize(NSSize(width: 1120, height: 820))
            w.center()
            w.setFrameAutosaveName("MidivisiSettings")
            // Live feedback only while the window is actually visible
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { _ in
                MainActor.assumeIsolated { Engine.shared.uiActive = w.occlusionState.contains(.visible) }
            }
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(nil)   // don't focus the first text field automatically
    }
}

@main
struct MidivisiApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @ObservedObject var engine = Engine.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent()
        } label: {
            Image(systemName: engine.mode.icon)
        }
    }
}
