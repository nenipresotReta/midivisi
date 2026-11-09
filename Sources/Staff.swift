// Staff: the keys being held, drawn on a grand staff, with a chord name and the role of each note
import SwiftUI

// MARK: - Spelling

let letterNames = ["C", "D", "E", "F", "G", "A", "B"]
let naturalPC = [0, 2, 4, 5, 7, 9, 11]

func accidentalText(_ a: Int) -> String { ["𝄫", "♭", "", "♯", "𝄪"][a + 2] }

/// A MIDI note written as a letter plus accidental, e.g. 61 as C♯4 or D♭4
struct SpelledNote: Hashable {
    let midi: Int
    let letter: Int        // 0 = C … 6 = B
    let accidental: Int    // −2 … +2
    var octave: Int { (midi - accidental - naturalPC[letter] + 12) / 12 - 2 }
    /// Position on the staff in diatonic steps: C0 = 0, D0 = 1 …, middle C (C4) = 28
    var step: Int { octave * 7 + letter }
    var name: String { letterNames[letter] + accidentalText(accidental) }
    var fullName: String { name + "\(octave)" }
}

/// Default spelling when there is no chord to decide: C♯ E♭ F♯ G♯ B♭
private let defaultSpelling: [(Int, Int)] = [(0, 0), (0, 1), (1, 0), (2, -1), (2, 0), (3, 0), (3, 1), (4, 0), (4, 1), (5, 0), (6, -1), (6, 0)]

func spell(_ midi: Int) -> SpelledNote {
    let (l, a) = defaultSpelling[midi % 12]
    return SpelledNote(midi: midi, letter: l, accidental: a)
}

/// Spell on a given letter (C♯ vs D♭ depends on the chord); falls back to the default if that needs more than a double accidental
func spell(_ midi: Int, letter: Int) -> SpelledNote {
    let a = ((midi % 12 - naturalPC[letter]) % 12 + 18) % 12 - 6
    return abs(a) <= 2 ? SpelledNote(midi: midi, letter: letter, accidental: a) : spell(midi)
}

// MARK: - Chords

struct ChordType {
    let suffix: String
    let en: String
    let zh: String
    let tones: [(semitones: Int, degree: Int)]
    var minor: Bool { tones.contains { $0.semitones == 3 && $0.degree == 3 } }
}

/// Checked in this order; earlier entries win when two readings are equally good
let chordTypes: [ChordType] = [
    ChordType(suffix: "", en: "major triad", zh: "大三和弦", tones: [(0, 1), (4, 3), (7, 5)]),
    ChordType(suffix: "m", en: "minor triad", zh: "小三和弦", tones: [(0, 1), (3, 3), (7, 5)]),
    ChordType(suffix: "dim", en: "diminished triad", zh: "减三和弦", tones: [(0, 1), (3, 3), (6, 5)]),
    ChordType(suffix: "aug", en: "augmented triad", zh: "增三和弦", tones: [(0, 1), (4, 3), (8, 5)]),
    ChordType(suffix: "sus4", en: "suspended fourth", zh: "挂四和弦", tones: [(0, 1), (5, 4), (7, 5)]),
    ChordType(suffix: "sus2", en: "suspended second", zh: "挂二和弦", tones: [(0, 1), (2, 2), (7, 5)]),
    ChordType(suffix: "7", en: "dominant seventh", zh: "属七和弦", tones: [(0, 1), (4, 3), (7, 5), (10, 7)]),
    ChordType(suffix: "maj7", en: "major seventh", zh: "大七和弦", tones: [(0, 1), (4, 3), (7, 5), (11, 7)]),
    ChordType(suffix: "m7", en: "minor seventh", zh: "小七和弦", tones: [(0, 1), (3, 3), (7, 5), (10, 7)]),
    ChordType(suffix: "m7♭5", en: "half-diminished seventh", zh: "半减七和弦", tones: [(0, 1), (3, 3), (6, 5), (10, 7)]),
    ChordType(suffix: "dim7", en: "diminished seventh", zh: "减七和弦", tones: [(0, 1), (3, 3), (6, 5), (9, 7)]),
    ChordType(suffix: "m(maj7)", en: "minor-major seventh", zh: "小大七和弦", tones: [(0, 1), (3, 3), (7, 5), (11, 7)]),
    ChordType(suffix: "7sus4", en: "dominant seventh, suspended fourth", zh: "属七挂四和弦", tones: [(0, 1), (5, 4), (7, 5), (10, 7)]),
    ChordType(suffix: "6", en: "major sixth", zh: "大六和弦", tones: [(0, 1), (4, 3), (7, 5), (9, 6)]),
    ChordType(suffix: "m6", en: "minor sixth", zh: "小六和弦", tones: [(0, 1), (3, 3), (7, 5), (9, 6)]),
    ChordType(suffix: "add9", en: "major triad with added ninth", zh: "加九和弦", tones: [(0, 1), (2, 9), (4, 3), (7, 5)]),
    ChordType(suffix: "m(add9)", en: "minor triad with added ninth", zh: "小三加九和弦", tones: [(0, 1), (2, 9), (3, 3), (7, 5)]),
    ChordType(suffix: "9", en: "dominant ninth", zh: "属九和弦", tones: [(0, 1), (2, 9), (4, 3), (7, 5), (10, 7)]),
    ChordType(suffix: "maj9", en: "major ninth", zh: "大九和弦", tones: [(0, 1), (2, 9), (4, 3), (7, 5), (11, 7)]),
    ChordType(suffix: "m9", en: "minor ninth", zh: "小九和弦", tones: [(0, 1), (2, 9), (3, 3), (7, 5), (10, 7)]),
]

/// Root names: flats for major-type chords (D♭, A♭), sharps for minor ones (C♯m, G♯m)
private let majorRoots: [(Int, Int)] = [(0, 0), (1, -1), (1, 0), (2, -1), (2, 0), (3, 0), (3, 1), (4, 0), (5, -1), (5, 0), (6, -1), (6, 0)]
private let minorRoots: [(Int, Int)] = [(0, 0), (0, 1), (1, 0), (2, -1), (2, 0), (3, 0), (3, 1), (4, 0), (4, 1), (5, 0), (6, -1), (6, 0)]

func degreeName(_ d: Int) -> String {
    switch d {
    case 1: tr("root", "根音")
    case 2: tr("2nd", "二音")
    case 3: tr("3rd", "三音")
    case 4: tr("4th", "四音")
    case 5: tr("5th", "五音")
    case 6: tr("6th", "六音")
    case 7: tr("7th", "七音")
    case 9: tr("9th", "九音")
    default: ""
    }
}

let intervalNames: [(en: String, zh: String)] = [
    ("Octave", "纯八度"), ("Minor second", "小二度"), ("Major second", "大二度"), ("Minor third", "小三度"),
    ("Major third", "大三度"), ("Perfect fourth", "纯四度"), ("Tritone", "三全音"), ("Perfect fifth", "纯五度"),
    ("Minor sixth", "小六度"), ("Major sixth", "大六度"), ("Minor seventh", "小七度"), ("Major seventh", "大七度"),
]
/// Letter distance used to spell the upper note of each interval (the tritone is written as an augmented fourth)
private let intervalLetters = [0, 1, 1, 2, 2, 3, 3, 4, 5, 5, 6, 6]

/// What the held keys are: a title (chord symbol, interval or note), a line explaining it, and each note spelled with its role
struct NotesReading {
    var title = ""
    var detail = ""
    var notes: [SpelledNote] = []
    var roles: [Int: String] = [:]     // by MIDI number
}

func readNotes(_ midis: [Int]) -> NotesReading {
    let midis = midis.sorted()
    guard let bass = midis.first else { return NotesReading() }
    var pcs: [Int] = []
    for m in midis where !pcs.contains(m % 12) { pcs.append(m % 12) }   // pitch classes, lowest first

    // One pitch class: a note, or the same note in several octaves
    if pcs.count == 1 {
        let n = midis.map { spell($0) }
        var r = NotesReading(title: n.count == 1 ? n[0].fullName : n[0].name, notes: n)
        if n.count > 1 {
            r.detail = tr("The same note in \(n.count) octaves", "同一个音，\(n.count) 个八度")
        } else if bass == 60 {
            r.detail = tr("Middle C", "中央 C")
        } else if n[0].accidental != 0 {
            let other = n[0].accidental > 0 ? SpelledNote(midi: bass, letter: n[0].letter + 1, accidental: -1)
                                            : SpelledNote(midi: bass, letter: n[0].letter - 1, accidental: 1)
            r.detail = tr("Black key, also written \(other.fullName)", "黑键，也可以写作 \(other.fullName)")
        } else {
            r.detail = tr("A single note", "单音")
        }
        return r
    }

    // Two pitch classes: an interval, measured from the lowest note up to the lowest note of the other pitch class
    if pcs.count == 2 {
        let low = spell(bass)
        let upperMidi = midis.first { $0 % 12 == pcs[1] }!
        let semis = upperMidi - bass
        let upperLetter = (low.letter + intervalLetters[semis % 12]) % 7
        var notes: [SpelledNote] = []
        for m in midis { notes.append(m % 12 == pcs[0] ? spell(m, letter: low.letter) : spell(m, letter: upperLetter)) }
        let name = intervalNames[semis % 12]
        var r = NotesReading(title: notes.first!.name + " – " + notes.first { $0.midi == upperMidi }!.name, notes: notes)
        let compound = semis > 12 ? tr(" plus \(semis / 12) octave\(semis / 12 > 1 ? "s" : "")", "加 \(semis / 12) 个八度") : ""
        r.detail = tr("\(name.en)\(compound) · \(semis) semitones", "\(name.zh)\(compound) · \(semis) 个半音")
        return r
    }

    // Three or more: try every pitch class as the root against every chord type
    var best: (score: Int, root: Int, type: ChordType)?
    for (ti, t) in chordTypes.enumerated() {
        let full = Set(t.tones.map(\.semitones))
        for root in pcs {
            let iv = Set(pcs.map { ($0 - root + 12) % 12 })
            var score: Int
            if iv == full { score = 0 }
            else if t.tones.count >= 4 && full.contains(7) && iv == full.subtracting([7]) { score = 1000 }   // fifth left out, common on piano
            else { continue }
            score += (root == bass % 12 ? 0 : 100) + ti
            if best == nil || score < best!.score { best = (score, root, t) }
        }
    }
    guard let found = best else {
        let notes = midis.map { spell($0) }
        var seen: [String] = []
        for n in notes where !seen.contains(n.name) { seen.append(n.name) }
        return NotesReading(title: seen.joined(separator: " "), detail: tr("No common chord name", "不是常见的和弦"), notes: notes)
    }

    let root = found.root, type = found.type
    let (rootLetter, rootAcc) = (type.minor ? minorRoots : majorRoots)[root]
    let rootName = letterNames[rootLetter] + accidentalText(rootAcc)
    var r = NotesReading()
    var bassDegree = 1
    for m in midis {
        let iv = (m % 12 - root + 12) % 12
        let degree = type.tones.first { $0.semitones == iv }!.degree
        let n = spell(m, letter: (rootLetter + degree - 1) % 7)
        r.notes.append(n)
        r.roles[m] = degreeName(degree)
        if m == bass { bassDegree = degree }
    }
    let bassName = r.notes[0].name
    r.title = rootName + type.suffix + (bassDegree == 1 ? "" : "/" + bassName)
    var detail = tr("\(rootName) \(type.en)", "\(rootName) \(type.zh)")
    if pcs.count < type.tones.count { detail += tr(", without the 5th", "，省略五音") }
    switch bassDegree {
    case 1: break
    case 3: detail += tr(" · first inversion (\(bassName) in the bass)", " · 第一转位（最低音是 \(bassName)）")
    case 5: detail += tr(" · second inversion (\(bassName) in the bass)", " · 第二转位（最低音是 \(bassName)）")
    case 7: detail += tr(" · third inversion (\(bassName) in the bass)", " · 第三转位（最低音是 \(bassName)）")
    default: detail += tr(" · \(bassName) in the bass", " · 最低音是 \(bassName)")
    }
    r.detail = detail
    return r
}

// MARK: - Grand staff

struct GrandStaff: View {
    let notes: [SpelledNote]
    let held: Set<Int>

    static let gap: CGFloat = 8                  // distance between staff lines
    static let width: CGFloat = 250
    static let height: CGFloat = 14 + 29 * gap / 2 + 4.5 * gap + 22
    private let half = gap / 2
    private let top: CGFloat = 14                // room for 8va marks

    /// Treble staff: steps 28 (middle C) up to 45 (F6); bass staff: below middle C down to 12 (A1)
    private func y(_ step: Int, treble: Bool) -> CGFloat {
        treble ? top + CGFloat(45 - step) * half
               : top + CGFloat(45 - 30) * half + 4.5 * Self.gap + CGFloat(26 - step) * half
    }

    /// Notes far above or below the staff move an octave (or two) toward it, marked 8va / 8vb
    private struct Placed { var note: SpelledNote; var step: Int; var treble: Bool; var shift: Int; var offset = false; var accColumn = 0 }

    private func place() -> [Placed] {
        var out: [Placed] = []
        for n in notes {
            let treble = n.step >= 28
            var s = n.step, shift = 0
            while treble && s > 45 { s -= 7; shift += 1 }
            while !treble && s < 12 { s += 7; shift -= 1 }
            out.append(Placed(note: n, step: s, treble: treble, shift: shift))
        }
        // Notes a step apart (seconds) cannot share a column: every other one moves to the right
        for treble in [true, false] {
            let idx = out.indices.filter { out[$0].treble == treble }.sorted { out[$0].step < out[$1].step }
            var prev: Int?
            for i in idx {
                if let p = prev, out[i].step - out[p].step <= 1, !out[p].offset { out[i].offset = true }
                prev = i
            }
            // Accidentals stack in columns, top to bottom, so they never collide
            var columns: [[CGFloat]] = []
            for i in idx.reversed() where out[i].note.accidental != 0 {
                let yy = y(out[i].step, treble: treble)
                var c = 0
                while c < columns.count && columns[c].contains(where: { abs($0 - yy) < 5.5 * half }) { c += 1 }
                if c == columns.count { columns.append([]) }
                columns[c].append(yy)
                out[i].accColumn = c
            }
        }
        return out
    }

    var body: some View {
        Canvas { ctx, size in
            let ink = GraphicsContext.Shading.color(.primary)
            let lineInk = GraphicsContext.Shading.color(.primary.opacity(0.55))
            let left: CGFloat = 4, right = size.width - 4
            // Staff lines and the system line joining the two staves
            for treble in [true, false] {
                for k in 0..<5 {
                    let yy = y((treble ? 30 : 18) + 2 * k, treble: treble)
                    ctx.stroke(Path { $0.move(to: CGPoint(x: left, y: yy)); $0.addLine(to: CGPoint(x: right, y: yy)) }, with: lineInk, lineWidth: 0.8)
                }
            }
            ctx.stroke(Path { $0.move(to: CGPoint(x: left, y: y(38, treble: true))); $0.addLine(to: CGPoint(x: left, y: y(18, treble: false))) }, with: lineInk, lineWidth: 1.2)
            // Clefs
            let g = Self.gap
            ctx.draw(Text("𝄞").font(.system(size: g * 8.6)).foregroundColor(.primary), at: CGPoint(x: left + g * 2.6, y: y(34, treble: true) - g * 0.1), anchor: .center)
            ctx.draw(Text("𝄢").font(.system(size: g * 5.2)).foregroundColor(.primary), at: CGPoint(x: left + g * 2.6, y: y(22, treble: false) - g * 0.55), anchor: .center)

            let nw: CGFloat = g * 1.55, nh: CGFloat = g   // whole-note head
            let cx = size.width * 0.6
            for p in place() {
                let yy = y(p.step, treble: p.treble)
                let x = cx + (p.offset ? nw - 0.6 : 0)
                let dim = !held.contains(p.note.midi)
                var c = ctx
                c.opacity = dim ? 0.38 : 1
                // Ledger lines between the note and the staff
                var ledgers: [Int] = []
                if p.treble {
                    if p.step <= 28 { ledgers = Array(stride(from: 28, through: p.step, by: -2)) }
                    if p.step >= 40 { ledgers = Array(stride(from: 40, through: p.step, by: 2)) }
                } else {
                    if p.step >= 28 { ledgers = [28] }
                    if p.step <= 16 { ledgers = Array(stride(from: 16, through: p.step, by: -2)) }
                }
                for l in ledgers {
                    let ly = y(l, treble: p.treble)
                    c.stroke(Path { $0.move(to: CGPoint(x: x - nw / 2 - g * 0.5, y: ly)); $0.addLine(to: CGPoint(x: x + nw / 2 + g * 0.5, y: ly)) }, with: ink, lineWidth: 1)
                }
                // Hollow, slightly tilted notehead
                let outer = CGRect(x: x - nw / 2, y: yy - nh / 2, width: nw, height: nh)
                var head = Path(ellipseIn: outer)
                let inner = Path(ellipseIn: CGRect(x: -nw * 0.24, y: -nh * 0.3, width: nw * 0.48, height: nh * 0.6))
                    .applying(CGAffineTransform(rotationAngle: -.pi / 3.2).concatenating(CGAffineTransform(translationX: x, y: yy)))
                head.addPath(inner)
                c.fill(head, with: ink, style: FillStyle(eoFill: true))
                // Accidental to the left of the column
                if p.note.accidental != 0 {
                    let ax = cx - nw / 2 - g * 1.1 - CGFloat(p.accColumn) * g * 1.4
                    let lift: CGFloat = p.note.accidental < 0 ? -g * 0.4 : 0     // a flat's bowl sits on the note's line
                    c.draw(Text(accidentalText(p.note.accidental)).font(.system(size: g * 2.5)).foregroundColor(.primary), at: CGPoint(x: ax, y: yy + lift), anchor: .center)
                }
                if p.shift != 0 {
                    let mark = p.shift > 0 ? (p.shift > 1 ? "15ma" : "8va") : (p.shift < -1 ? "15mb" : "8vb")
                    let my = p.shift > 0 ? yy - g * 1.1 : yy + g * 1.1
                    c.draw(Text(mark).font(.system(size: 10, weight: .medium).italic()).foregroundColor(.secondary), at: CGPoint(x: x + nw / 2 + g * 2, y: my), anchor: .center)
                }
            }
        }
        .frame(width: Self.width, height: Self.height)
        .accessibilityLabel(notes.map(\.fullName).joined(separator: ", "))
    }
}

// MARK: - Card

struct NowPlayingCard: View {
    @ObservedObject var engine: Engine
    @AppStorage("staffCollapsed") private var collapsed = false

    var body: some View {
        let reading = readNotes(engine.staffNotes)
        let live = !engine.staffHeld.isEmpty
        VStack(alignment: .leading, spacing: 0) {
            Button { collapsed.toggle() } label: {
                HStack(spacing: 8) {
                    Text(live || engine.staffNotes.isEmpty ? tr("Now playing", "正在弹") : tr("Last played", "刚才弹的"))
                        .font(.system(size: 15, weight: .semibold))
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(collapsed ? -90 : 0))
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, collapsed ? 12 : 4)

            if !collapsed {
                HStack(alignment: .top, spacing: 24) {
                    GrandStaff(notes: reading.notes, held: engine.staffHeld)
                    VStack(alignment: .leading, spacing: 6) {
                        if engine.staffNotes.isEmpty {
                            Text(tr("Play something", "弹几个音")).font(.system(size: 22, weight: .semibold))
                            Text(tr("Held keys appear on the staff, with the chord name.", "按住的琴键会显示在五线谱上，并给出和弦名。"))
                                .font(.system(size: 12.5)).foregroundStyle(.secondary)
                        } else {
                            Text(reading.title).font(.system(size: 26, weight: .semibold)).lineLimit(1).fixedSize()
                                .opacity(live ? 1 : 0.55)
                            Text(reading.detail).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(2)
                            noteChips(reading).padding(.top, 6)
                        }
                        Text(tr("Top staff: treble clef, usually the right hand. Bottom: bass clef, usually the left hand. The short line between them is middle C.",
                                "上面是高音谱表（一般右手），下面是低音谱表（一般左手），两者之间那条短横线是中央 C。"))
                            .font(.system(size: 11)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 560, alignment: .leading).padding(.top, 8)
                    }
                    .padding(.top, 10)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .padding(.horizontal, 20).padding(.bottom, 12)
            }
        }
    }

    /// One chip per note, lowest first: the spelled name and, inside a chord, what it does there
    func noteChips(_ r: NotesReading) -> some View {
        HStack(spacing: 6) {
            ForEach(r.notes, id: \.midi) { n in
                HStack(spacing: 5) {
                    Text(n.fullName).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    if let role = r.roles[n.midi] {
                        Text(role).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(Palette.strip))
                .opacity(engine.staffHeld.contains(n.midi) ? 1 : 0.5)
            }
        }
    }
}
