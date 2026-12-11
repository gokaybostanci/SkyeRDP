// A whole PC keyboard on the screen, as a Turkish Q (or US) desktop keyboard: Esc and the F-keys, the main block with
// Ğ Ü Ş İ Ö Ç and AltGr, Print Screen and Scroll Lock, the Insert/Home/Page block, the arrows, and the number pad with
// Num Lock. Keys send the PC's own scan codes, so Windows' keyboard layout makes the characters (set the PC to
// Turkish Q for Turkish letters). Views: Full, Split (the main block in two halves at the screen's sides, one per
// thumb; on the open Duo one per screen), Main (no number pad) and Number Pad. Linked only with DUO_RDP.
#if DUO_RDP
import SwiftUI

/// One key: its set-1 scan code, its faces on a Turkish Q and a US keyboard, and its width in key units.
struct PCKey: Identifiable, Hashable {
    enum Kind: Hashable { case key, modifier, gap }
    let id: String
    let scan: UInt8
    let extended: Bool
    let tr: String
    let us: String
    var width: CGFloat = 1
    var kind: Kind = .key
    /// Held down, it keeps sending (letters, space, ⌫, arrows), as a real key's auto-repeat.
    var repeats = true

    func face(_ layout: PCKeyboardLayout) -> String { layout == .turkish ? tr : us }

    static func key(_ id: String, _ scan: UInt8, ext: Bool = false, _ tr: String, _ us: String? = nil,
                    width: CGFloat = 1, repeats: Bool = true) -> PCKey {
        PCKey(id: id, scan: scan, extended: ext, tr: tr, us: us ?? tr, width: width, repeats: repeats)
    }
    static func mod(_ id: String, _ scan: UInt8, ext: Bool = false, _ face: String, width: CGFloat) -> PCKey {
        PCKey(id: id, scan: scan, extended: ext, tr: face, us: face, width: width, kind: .modifier, repeats: false)
    }
    static func gap(_ id: String, _ width: CGFloat) -> PCKey {
        PCKey(id: id, scan: 0, extended: false, tr: "", us: "", width: width, kind: .gap, repeats: false)
    }
}

enum PCKeyboardLayout: String, CaseIterable, Identifiable {
    case turkish, us
    var id: String { rawValue }
    var label: String { self == .turkish ? "Türkçe Q" : "US" }
    static let standard = PCKeyboardLayout.turkish
}

enum PCKeyboardView: String, CaseIterable, Identifiable {
    case full, split, main, numpad
    var id: String { rawValue }
    var label: String {
        switch self {
        case .full: "Full"
        case .split: "Split"
        case .main: "Main"
        case .numpad: "Number Pad"
        }
    }
}

/// The key rows. Each block's rows are the same width in key units, so blocks line up side by side.
enum PCKeys {
    static let functionRow: [PCKey] = [
        .key("esc", 0x01, "Esc", repeats: false), .gap("g0", 1),
        .key("f1", 0x3B, "F1", repeats: false), .key("f2", 0x3C, "F2", repeats: false),
        .key("f3", 0x3D, "F3", repeats: false), .key("f4", 0x3E, "F4", repeats: false), .gap("g1", 0.5),
        .key("f5", 0x3F, "F5", repeats: false), .key("f6", 0x40, "F6", repeats: false),
        .key("f7", 0x41, "F7", repeats: false), .key("f8", 0x42, "F8", repeats: false), .gap("g2", 0.5),
        .key("f9", 0x43, "F9", repeats: false), .key("f10", 0x44, "F10", repeats: false),
        .key("f11", 0x57, "F11", repeats: false), .key("f12", 0x58, "F12", repeats: false),
    ]

    /// The main block, 15 units a row (ISO, as a Turkish keyboard: the < key by left Shift, Enter two rows high is
    /// drawn as two keys that both send Enter).
    static let main: [[PCKey]] = [
        [.key("grave", 0x29, "\"", "`"), .key("1", 0x02, "1"), .key("2", 0x03, "2"), .key("3", 0x04, "3"),
         .key("4", 0x05, "4"), .key("5", 0x06, "5"), .key("6", 0x07, "6"), .key("7", 0x08, "7"),
         .key("8", 0x09, "8"), .key("9", 0x0A, "9"), .key("0", 0x0B, "0"), .key("minus", 0x0C, "*", "-"),
         .key("equal", 0x0D, "-", "="), .key("backspace", 0x0E, "⌫", width: 2)],
        [.key("tab", 0x0F, "Tab", width: 1.5, repeats: false), .key("q", 0x10, "Q"), .key("w", 0x11, "W"),
         .key("e", 0x12, "E"), .key("r", 0x13, "R"), .key("t", 0x14, "T"), .key("y", 0x15, "Y"),
         .key("u", 0x16, "U"), .key("i", 0x17, "I"), .key("o", 0x18, "O"), .key("p", 0x19, "P"),
         .key("lbracket", 0x1A, "Ğ", "["), .key("rbracket", 0x1B, "Ü", "]"),
         .key("enter", 0x1C, "Enter", width: 1.5, repeats: false)],
        [.key("caps", 0x3A, "Caps", width: 1.75, repeats: false), .key("a", 0x1E, "A"), .key("s", 0x1F, "S"),
         .key("d", 0x20, "D"), .key("f", 0x21, "F"), .key("g", 0x22, "G"), .key("h", 0x23, "H"),
         .key("j", 0x24, "J"), .key("k", 0x25, "K"), .key("l", 0x26, "L"), .key("semicolon", 0x27, "Ş", ";"),
         .key("quote", 0x28, "İ", "'"), .key("backslash", 0x2B, ",", "\\"),
         .key("enter2", 0x1C, "↵", width: 1.25, repeats: false)],
        [.mod("lshift", 0x2A, "Shift", width: 1.25), .key("iso", 0x56, "<", "<"), .key("z", 0x2C, "Z"),
         .key("x", 0x2D, "X"), .key("c", 0x2E, "C"), .key("v", 0x2F, "V"), .key("b", 0x30, "B"),
         .key("n", 0x31, "N"), .key("m", 0x32, "M"), .key("comma", 0x33, "Ö", ","), .key("period", 0x34, "Ç", "."),
         .key("slash", 0x35, ".", "/"), .mod("rshift", 0x36, "Shift", width: 2.75)],
        [.mod("lctrl", 0x1D, "Ctrl", width: 1.5), .mod("lwin", 0x5B, ext: true, "⊞", width: 1.25),
         .mod("lalt", 0x38, "Alt", width: 1.25), .key("space", 0x39, "", width: 5.5),
         .mod("altgr", 0x38, ext: true, "AltGr", width: 1.25), .key("menu", 0x5D, ext: true, "☰", repeats: false),
         .mod("rwin", 0x5C, ext: true, "⊞", width: 1), .mod("rctrl", 0x1D, ext: true, "Ctrl", width: 2.25)],
    ]

    /// Where each main row splits into a left and a right half (Split view): the index of the right half's first key.
    static let splitAt = [6, 6, 6, 7, 3]

    /// Print Screen, Scroll Lock; Insert/Home/Page Up; Delete/End/Page Down; the arrows. Three units wide.
    static let navigation: [[PCKey]] = [
        [.key("ins", 0x52, ext: true, "Ins", repeats: false), .key("home", 0x47, ext: true, "Home", repeats: false),
         .key("pgup", 0x49, ext: true, "PgUp")],
        [.key("del", 0x53, ext: true, "Del"), .key("end", 0x4F, ext: true, "End", repeats: false),
         .key("pgdn", 0x51, ext: true, "PgDn")],
        [.gap("n0", 1), .key("up", 0x48, ext: true, "↑"), .gap("n1", 1)],
        [.key("left", 0x4B, ext: true, "←"), .key("down", 0x50, ext: true, "↓"), .key("right", 0x4D, ext: true, "→")],
    ]
    static let systemRow: [PCKey] = [
        .key("prtsc", 0x37, ext: true, "PrtSc", repeats: false), .key("scrlk", 0x46, "ScrLk", repeats: false),
        .gap("n2", 1),
    ]

    /// The number pad, four units wide; Num Lock switches its keys between numbers and moving (on the PC).
    static let numpad: [[PCKey]] = [
        [.key("numlock", 0x45, "Num", repeats: false), .key("kpdiv", 0x35, ext: true, "/"),
         .key("kpmul", 0x37, "*"), .key("kpminus", 0x4A, "-")],
        [.key("kp7", 0x47, "7"), .key("kp8", 0x48, "8"), .key("kp9", 0x49, "9"), .key("kpplus", 0x4E, "+")],
        [.key("kp4", 0x4B, "4"), .key("kp5", 0x4C, "5"), .key("kp6", 0x4D, "6"), .key("kpplus2", 0x4E, "+")],
        [.key("kp1", 0x4F, "1"), .key("kp2", 0x50, "2"), .key("kp3", 0x51, "3"),
         .key("kpenter", 0x1C, ext: true, "Enter", repeats: false)],
        [.key("kp0", 0x52, "0", width: 2), .key("kpdot", 0x53, ",", "."),
         .key("kpenter2", 0x1C, ext: true, "↵", repeats: false)],
    ]

    static var all: [PCKey] { (functionRow + main.joined() + navigation.joined() + systemRow + numpad.joined()) }

    /// Units across: main 15, then a half-unit gap, navigation 3, a half-unit gap, number pad 4.
    static func units(_ view: PCKeyboardView) -> CGFloat {
        switch view {
        case .full: 15 + 0.5 + 3 + 0.5 + 4
        case .main, .split: 15 + 0.5 + 3
        case .numpad: 3 + 0.5 + 4
        }
    }
    /// Rows down (the function row included).
    static let rows: CGFloat = 6
}

/// The keyboard's state: which modifiers are on for the next key (a tap) or locked (a double tap), and which keys are
/// down on the PC now, so nothing is left held.
@MainActor
final class PCKeyboardModel: ObservableObject {
    @Published private(set) var latched: Set<String> = []
    @Published private(set) var locked: Set<String> = []
    /// Sends one scan code (down or up).
    var send: (UInt8, Bool, Bool) -> Void = { _, _, _ in }
    private var down: [String: PCKey] = [:]
    private var lastModifierTap: (id: String, at: TimeInterval)?
    private var repeatTimer: Timer?

    func isOn(_ key: PCKey) -> Bool { latched.contains(key.id) || locked.contains(key.id) }

    /// A modifier: one tap holds it for the next key, a second tap soon after locks it, another tap lets it go.
    func tapModifier(_ key: PCKey) {
        let now = ProcessInfo.processInfo.systemUptime
        if locked.contains(key.id) {
            locked.remove(key.id)
            release(key)
        } else if latched.contains(key.id) {
            if let last = lastModifierTap, last.id == key.id, now - last.at < 0.4 {
                latched.remove(key.id); locked.insert(key.id)
            } else {
                latched.remove(key.id); release(key)
            }
        } else {
            latched.insert(key.id)
            press(key)
        }
        lastModifierTap = (key.id, now)
    }

    /// A key touched down: down on the PC (the modifiers on are already down), repeating while held if it repeats.
    func keyDown(_ key: PCKey) {
        press(key)
        repeatTimer?.invalidate()
        guard key.repeats else { return }
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.down[key.id] != nil else { return }
                self.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                    Task { @MainActor in
                        guard let self, self.down[key.id] != nil else { return }
                        self.send(key.scan, key.extended, false)
                    }
                }
            }
        }
    }

    /// The key lifted: up on the PC, and the one-key modifiers let go.
    func keyUp(_ key: PCKey) {
        repeatTimer?.invalidate(); repeatTimer = nil
        release(key)
        for id in latched {
            if let m = PCKeys.all.first(where: { $0.id == id }) { release(m) }
        }
        latched.removeAll()
    }

    /// Everything up (the keyboard closing, the app leaving).
    func releaseAll() {
        repeatTimer?.invalidate(); repeatTimer = nil
        for key in Array(down.values) { release(key) }
        latched.removeAll(); locked.removeAll()
    }

    private func press(_ key: PCKey) {
        down[key.id] = key
        send(key.scan, key.extended, false)
    }

    private func release(_ key: PCKey) {
        guard down.removeValue(forKey: key.id) != nil else { return }
        send(key.scan, key.extended, true)
    }
}

/// The keyboard, sized to the width it is given.
struct PCKeyboardPanel: View {
    @ObservedObject var model: PCKeyboardModel
    let width: CGFloat
    let screenHeight: CGFloat
    /// The person's own shortcuts (Tab ⏎ …), shown in the bar.
    var shortcuts: AnyView? = nil
    /// Back to the iPhone keyboard.
    var switchToSystem: (() -> Void)? = nil
    let close: () -> Void
    @AppStorage("rdp.pcKeyboard.layout") private var layoutRaw = PCKeyboardLayout.standard.rawValue
    @AppStorage("rdp.pcKeyboard.view") private var viewRaw = PCKeyboardView.full.rawValue

    static let barHeight: CGFloat = 46
    /// The keyboard's height for a key size: the bar and six rows.
    static func height(unit: CGFloat) -> CGFloat { barHeight + PCKeys.rows * unit + 12 }
    /// The key size for a width and the screen's height (never more than 44% of it, nor under 26 pt).
    static func unit(width: CGFloat, screenHeight: CGFloat, view: PCKeyboardView) -> CGFloat {
        let byWidth = (width - 16) / PCKeys.units(view)
        let byHeight = (screenHeight * 0.44 - barHeight - 12) / PCKeys.rows
        return max(26, min(48, byWidth, byHeight))
    }

    private var layout: PCKeyboardLayout { PCKeyboardLayout(rawValue: layoutRaw) ?? .turkish }
    private var view: PCKeyboardView { PCKeyboardView(rawValue: viewRaw) ?? .full }

    var body: some View {
        let unit = Self.unit(width: width, screenHeight: screenHeight, view: view)
        VStack(spacing: 4) {
            bar
            if PCKeys.units(view) * unit + 16 <= width {
                keys(unit: unit).padding(.horizontal, 8).frame(width: width)
            } else {
                ScrollView(.horizontal, showsIndicators: false) { keys(unit: unit).padding(.horizontal, 8) }
            }
        }
        .padding(.bottom, 8)
        .frame(width: width)
        .background(KeyLook.panel)
        .accessibilityIdentifier("pcKeyboard")
    }

    private var bar: some View {
        HStack(spacing: 12) {
            if let switchToSystem {
                Button(action: switchToSystem) {
                    Text("ABC").font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 10).frame(minHeight: 32)
                        .background(Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Switch to iPhone Keyboard").accessibilityIdentifier("switchToSystemKeyboard")
            }
            Picker("View", selection: $viewRaw) {
                ForEach(PCKeyboardView.allCases) { Text($0.label).tag($0.rawValue) }
            }
            .pickerStyle(.menu)
            Picker("Layout", selection: $layoutRaw) {
                ForEach(PCKeyboardLayout.allCases) { Text($0.label).tag($0.rawValue) }
            }
            .pickerStyle(.menu)
            if let shortcuts {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) { shortcuts }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("pcKeyboardShortcuts")
            } else {
                Spacer(minLength: 0)
            }
            Button(action: close) { Image(systemName: "keyboard.chevron.compact.down") }
                .accessibilityLabel("Hide PC Keyboard")
                .accessibilityIdentifier("pcKeyboardClose")
        }
        .padding(.horizontal, 10)
        .frame(height: Self.barHeight)
    }

    @ViewBuilder private func keys(unit: CGFloat) -> some View {
        switch view {
        case .full:
            HStack(alignment: .bottom, spacing: unit * 0.5) {
                block(mainRows, unit: unit)
                block([PCKeys.systemRow, []] + PCKeys.navigation, unit: unit)
                block([[]] + PCKeys.numpad, unit: unit)
            }
        case .main:
            HStack(alignment: .bottom, spacing: unit * 0.5) {
                block(mainRows, unit: unit)
                block([PCKeys.systemRow, []] + PCKeys.navigation, unit: unit)
            }
        case .numpad:
            HStack(alignment: .bottom, spacing: unit * 0.5) {
                block([PCKeys.systemRow, []] + PCKeys.navigation, unit: unit)
                block([[]] + PCKeys.numpad, unit: unit)
            }
        case .split:
            // Halves at the sides; the middle stays clear (the desktop, or the Duo's hinge).
            HStack(alignment: .bottom, spacing: 0) {
                block(half(left: true), unit: unit)
                Spacer(minLength: unit)
                block(half(left: false), unit: unit)
                block(PCKeys.navigation, unit: unit).padding(.leading, unit * 0.3)
            }
        }
    }

    private var mainRows: [[PCKey]] { [PCKeys.functionRow] + PCKeys.main }

    private func half(left: Bool) -> [[PCKey]] {
        let f = PCKeys.functionRow
        let fSplit = 7
        var rows = [left ? Array(f.prefix(fSplit)) : Array(f.dropFirst(fSplit))]
        for (row, at) in zip(PCKeys.main, PCKeys.splitAt) {
            rows.append(left ? Array(row.prefix(at)) : Array(row.dropFirst(at)))
        }
        // A space bar on the left half too, so either thumb has one.
        if left { rows[rows.count - 1].append(.key("spaceleft", 0x39, "", width: 2.5)) }
        return rows
    }

    private func block(_ rows: [[PCKey]], unit: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 0) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, key in
                        PCKeyCap(key: key, face: key.face(layout), model: model, unit: unit)
                    }
                }
                .frame(height: unit, alignment: .leading)
            }
        }
    }
}

/// One key: down on touch, up on lift (so holding repeats and Windows sees a real press); a modifier toggles.
struct PCKeyCap: View {
    let key: PCKey
    let face: String
    @ObservedObject var model: PCKeyboardModel
    let unit: CGFloat
    @State private var pressed = false

    var body: some View {
        let w = unit * key.width
        if key.kind == .gap {
            Color.clear.frame(width: w, height: unit)
        } else {
            let lit = key.kind == .modifier && model.isOn(key)
            Text(face)
                .font(.system(size: min(17, unit * 0.38), weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.5)
                .foregroundStyle(lit ? Color.white : Color.primary)
                .frame(width: w - 4, height: unit - 4)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(lit ? Color.accentColor : (pressed ? KeyLook.pressedFill : KeyLook.keyFill)))
                .overlay {
                    if key.kind == .modifier, model.locked.contains(key.id) {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white, lineWidth: 2)
                    }
                }
                .frame(width: w, height: unit)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !pressed else { return }
                        pressed = true
                        KeyFeedback.keyDown()
                        if key.kind == .modifier { model.tapModifier(key) } else { model.keyDown(key) }
                    }
                    .onEnded { _ in
                        pressed = false
                        if key.kind != .modifier { model.keyUp(key) }
                    })
                .onDisappear { if pressed, key.kind != .modifier { pressed = false; model.keyUp(key) } }
                .accessibilityLabel(face.isEmpty ? "Space" : face)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("pcKey-\(key.id)")
        }
    }
}
#endif
