// Key shortcuts of the person's own: a named row of keys sent one after another with one tap (Tab then Enter, say),
// each key with Ctrl, Alt, Shift or ⊞ held if wanted. Kept on this phone, shown at the start of the row above the
// keyboard and under Special Keys, and made in Settings → Key Shortcuts. Linked only with DUO_RDP.
#if DUO_RDP
import Foundation
import GlassActSession
import SwiftUI

/// One key of a shortcut, with the modifiers held around it.
struct KeyStep: Codable, Hashable {
    var key: String
    var ctrl = false
    var alt = false
    var shift = false
    var win = false

    var modifiers: KeyMap.Modifier {
        var m: KeyMap.Modifier = []
        if ctrl { m.insert(.control) }
        if alt { m.insert(.option) }
        if shift { m.insert(.shift) }
        if win { m.insert(.command) }
        return m
    }

    /// "Ctrl+Shift+Esc", "Tab", "Enter".
    var label: String {
        var parts: [String] = []
        if ctrl { parts.append("Ctrl") }
        if alt { parts.append("Alt") }
        if shift { parts.append("Shift") }
        if win { parts.append("⊞") }
        parts.append(KeySequences.name(of: key))
        return parts.joined(separator: "+")
    }
}

struct KeySequence: Codable, Hashable, Identifiable {
    var id = Foundation.UUID()
    var name: String
    var steps: [KeyStep]

    /// The name shown on its button: its own, or its keys ("Tab › Enter").
    var title: String {
        let n = name.trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? steps.map(\.label).joined(separator: " › ") : n
    }
}

enum KeySequences {
    static let storageKey = "rdp.keySequences"
    /// Between keys, so the PC has acted on one (moved the focus, say) before the next arrives.
    static let gap: TimeInterval = 0.06

    /// A first one to start from: Tab then Enter.
    static let starter = [KeySequence(name: "Tab ⏎", steps: [KeyStep(key: "tab"), KeyStep(key: "return")])]

    /// The saved list; nothing saved yet gives the starter.
    static func load(_ raw: String) -> [KeySequence] {
        guard !raw.isEmpty, let data = raw.data(using: .utf8),
              let list = try? JSONDecoder().decode([KeySequence].self, from: data) else { return raw.isEmpty ? starter : [] }
        return list
    }

    static func save(_ list: [KeySequence]) -> String {
        (try? JSONEncoder().encode(list)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    /// The keys a shortcut can use, as the editor shows them.
    static let palette: [MacKey] = {
        let named: [MacKey] = [MacKeyboardLayout.tab, MacKeyboardLayout.returnKey, MacKeyboardLayout.escape,
                               MacKeyboardLayout.space, MacKeyboardLayout.delete, SpecialKeysLayout.forwardDelete,
                               MacKeyboardLayout.left, MacKeyboardLayout.up, MacKeyboardLayout.down,
                               MacKeyboardLayout.right, SpecialKeysLayout.home, SpecialKeysLayout.end,
                               SpecialKeysLayout.pageUp, SpecialKeysLayout.pageDown]
        let chars = "abcdefghijklmnopqrstuvwxyz0123456789".compactMap { MacTyping.keys[$0] }
        return named + chars + MacKeyboardLayout.functionKeys
    }()

    static func key(_ id: String) -> MacKey? { palette.first { $0.id == id } }

    /// A key's name as Windows calls it.
    static func name(of id: String) -> String {
        switch id {
        case "tab": return "Tab"
        case "return": return "Enter"
        case "escape": return "Esc"
        case "space": return "Space"
        case "delete": return "Backspace"
        case SpecialKeysLayout.forwardDelete.id: return "Del"
        default: return key(id)?.label.uppercased() ?? id
        }
    }

    /// Sends the keys one after another, each with its modifiers held around it.
    @MainActor static func send(_ sequence: KeySequence, with engine: MacKeyboardEngine) {
        for (i, step) in sequence.steps.enumerated() {
            guard let key = key(step.key) else { continue }
            DispatchQueue.main.asyncAfter(deadline: .now() + gap * Double(i)) {
                engine.sendCombo(code: key.code, keyFlags: key.ownFlags, modifiers: step.modifiers)
            }
        }
    }
}

extension MacKeyboardEngine {
    /// One key with modifiers held around it, sent as a shortcut is (the latched modifiers added).
    func sendCombo(code: UInt16, keyFlags: UInt32, modifiers: KeyMap.Modifier) {
        sendShortcut(MacShortcut(id: "combo", title: "", symbol: nil, code: code, modifiers: modifiers,
                                 keyFlags: keyFlags))
    }
}

/// The shortcuts as keys, at the start of the row above the keyboard and under Special Keys.
struct KeySequenceButtons: View {
    let engine: MacKeyboardEngine
    @AppStorage(KeySequences.storageKey) private var raw = ""

    var body: some View {
        ForEach(KeySequences.load(raw)) { s in
            Button {
                KeyFeedback.tap()
                KeySequences.send(s, with: engine)
            } label: {
                Text(s.title)
                    .font(.system(size: 15, weight: .medium))
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(minWidth: 52, minHeight: KeyMetrics.height)
                    .background(RoundedRectangle(cornerRadius: KeyLook.cornerRadius).fill(Color.accentColor.opacity(0.85)))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Shortcut \(s.title)")
            .accessibilityIdentifier("keySequence-\(s.title)")
        }
    }
}

/// Settings → Key Shortcuts: the list, and making or changing one.
struct KeySequenceEditor: View {
    @AppStorage(KeySequences.storageKey) private var raw = ""
    @Environment(\.dismiss) private var dismiss
    @State private var list: [KeySequence] = []
    @State private var editing: KeySequence?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(list) { s in
                        Button { editing = s } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.title).foregroundStyle(.primary)
                                Text(s.steps.map(\.label).joined(separator: " › ")).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { list.remove(atOffsets: $0); store() }
                    .onMove { list.move(fromOffsets: $0, toOffset: $1); store() }
                    Button("New Shortcut", systemImage: "plus") { editing = KeySequence(name: "", steps: []) }
                } footer: {
                    Text("A shortcut sends its keys one after another with one tap, from the row above the keyboard or Special Keys.")
                }
            }
            .navigationTitle("Key Shortcuts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $editing) { s in
                KeySequenceForm(sequence: s) { saved in
                    if let i = list.firstIndex(where: { $0.id == saved.id }) { list[i] = saved } else { list.append(saved) }
                    store()
                }
            }
        }
        .onAppear { list = KeySequences.load(raw) }
    }

    private func store() { raw = KeySequences.save(list) }
}

/// One shortcut: its name and its keys, added by tapping keys (with the modifiers chosen above them).
struct KeySequenceForm: View {
    @State var sequence: KeySequence
    let save: (KeySequence) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var next = KeyStep(key: "")

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField(sequence.steps.isEmpty ? "e.g. Tab Enter" : sequence.title, text: $sequence.name)
                }
                Section("Keys, in order") {
                    if sequence.steps.isEmpty {
                        Text("Tap keys below to add them.").foregroundStyle(.secondary)
                    }
                    ForEach(Array(sequence.steps.enumerated()), id: \.offset) { i, step in
                        Text("\(i + 1). \(step.label)")
                    }
                    .onDelete { sequence.steps.remove(atOffsets: $0) }
                }
                Section {
                    HStack {
                        Toggle("Ctrl", isOn: $next.ctrl)
                        Toggle("Alt", isOn: $next.alt)
                        Toggle("Shift", isOn: $next.shift)
                        Toggle("⊞", isOn: $next.win)
                    }
                    .toggleStyle(.button)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], spacing: 8) {
                        ForEach(KeySequences.palette) { key in
                            Button(KeySequences.name(of: key.id)) {
                                var step = next
                                step.key = key.id
                                sequence.steps.append(step)
                                next = KeyStep(key: "")
                            }
                            .buttonStyle(.bordered)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        }
                    }
                } header: {
                    Text("Add a key")
                } footer: {
                    Text("Choose Ctrl, Alt, Shift or ⊞ first to hold them with the next key (Ctrl+C, Alt+Tab).")
                }
            }
            .navigationTitle(sequence.steps.isEmpty && sequence.name.isEmpty ? "New Shortcut" : sequence.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(sequence); dismiss() }.disabled(sequence.steps.isEmpty)
                }
            }
        }
    }
}
#endif
