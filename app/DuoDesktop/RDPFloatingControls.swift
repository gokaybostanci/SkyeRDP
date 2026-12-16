import SwiftUI

enum RDPPanelPlacement {
    static func centre(in size: CGSize, panel: CGSize, right: Bool, fraction: Double) -> CGPoint {
        let x = right ? size.width - panel.width / 2 - 8 : panel.width / 2 + 8
        let y = CGFloat(min(1, max(0, fraction))) * size.height
        return CGPoint(x: min(max(panel.width / 2, x), max(panel.width / 2, size.width - panel.width / 2)),
                       y: min(max(panel.height / 2 + 8, y), max(panel.height / 2 + 8, size.height - panel.height / 2 - 8)))
    }
}

/// The panel's buttons. Folded, the panel shows only the ones the person chose to keep out (`pinned`); a tap on the
/// handle opens all of them.
enum RDPPanelItem: String, CaseIterable, Identifiable {
    case keyboard, pcKeyboard, pointer, scroll, paste, copyPC, fit, tv, more
    var id: String { rawValue }
    var label: String {
        switch self {
        case .keyboard: "Keyboard"
        case .pcKeyboard: "PC Keyboard"
        case .pointer: "Touch / Trackpad"
        case .scroll: "Scroll Mode"
        case .paste: "iPhone → PC Clipboard"
        case .copyPC: "PC → iPhone Clipboard"
        case .fit: "Fit Screen"
        case .tv: "Show on TV (AirPlay)"
        case .more: "Quick Settings"
        }
    }
    /// What the button does, for the Panel Buttons list.
    var detail: String {
        switch self {
        case .keyboard: "The iPhone keyboard, with your shortcuts above it."
        case .pcKeyboard: "Opens the full PC keyboard directly. It is also the PC key on the iPhone keyboard."
        case .pointer: "Switch between touching the screen and a trackpad."
        case .scroll: "Drag with one finger to scroll."
        case .paste: "Sends what you copied on the iPhone to the PC. Then paste on the PC."
        case .copyPC: "Copies what is selected on the PC and brings it to the iPhone. Then paste in any app."
        case .fit: "Resizes the Windows desktop to the area you see now, above the keyboard if one is open."
        case .tv: "Shows the desktop on an Apple TV or AirPlay TV; this iPhone becomes the trackpad."
        case .more: "Settings, special keys, disconnect."
        }
    }
    var symbol: String {
        switch self {
        case .keyboard: "keyboard"
        case .pcKeyboard: "keyboard.badge.ellipsis"
        case .pointer: "cursorarrow"
        case .scroll: "arrow.up.and.down"
        case .paste: "arrow.up.doc.on.clipboard"
        case .copyPC: "arrow.down.doc"
        case .fit: "arrow.down.right.and.arrow.up.left"
        case .tv: "tv"
        case .more: "ellipsis"
        }
    }
    /// One keyboard button: the PC keyboard is its other face (the PC key on the keyboard's top row, or "…").
    static let defaultPinned = "keyboard,paste,copyPC,fit,tv,more"
    static func pinned(_ raw: String) -> Set<RDPPanelItem> {
        Set(raw.split(separator: ",").compactMap { RDPPanelItem(rawValue: String($0)) })
    }
    static func raw(_ items: Set<RDPPanelItem>) -> String {
        allCases.filter(items.contains).map(\.rawValue).joined(separator: ",")
    }
    /// What the panel shows: everything open, else the pinned ones, in the panel's own order.
    static func shown(open: Bool, pinned: Set<RDPPanelItem>) -> [RDPPanelItem] {
        open ? allCases : allCases.filter(pinned.contains)
    }
}

/// One of the person's key shortcuts, as the panel shows it.
struct RDPPanelShortcut: Identifiable {
    let id: String
    let title: String
}

struct RDPFloatingControls<Extra: View>: View {
    let size: CGSize
    @Binding var keyboard: Bool
    @Binding var pcKeyboard: Bool
    @Binding var directTouch: Bool
    @Binding var scroll: Bool
    let clipboardReady: Bool
    /// Sends what the phone's clipboard holds (text or a picture) to the PC's clipboard.
    let sendClipboard: () -> Void
    /// Copies the PC's selection and brings it to the phone's clipboard.
    var copyFromPC: () -> Void = {}
    /// Resizes the Windows desktop to the area in view now (above a keyboard, if one is up).
    var fitDesktop: () -> Void = {}
    /// A TV is connected (Screen Mirroring), and the desktop is on it.
    var tvConnected = false
    var onTV = false
    var toggleTV: () -> Void = {}
    /// The person's own key shortcuts (id, title), which can be put on the panel too.
    var shortcuts: [RDPPanelShortcut] = []
    var runShortcut: (String) -> Void = { _ in }
    let fit: () -> Void
    let back: () -> Void
    let release: () -> Void
    @ViewBuilder let extra: () -> Extra
    @AppStorage("rdp.panel.right") private var right = false
    @AppStorage("rdp.panel.height") private var fraction = 0.5
    /// Folded by default: only the pinned buttons and the handle, faint, so the desktop stays in view.
    @AppStorage("rdp.panel.open") private var open = false
    @AppStorage("rdp.panel.pinned.v5") private var pinnedRaw = RDPPanelItem.defaultPinned
    /// Ids of the key shortcuts shown on the panel, comma-separated.
    @AppStorage("rdp.panel.shortcuts") private var panelShortcutsRaw = ""
    @State private var editingButtons = false
    @GestureState private var translation = CGSize.zero
    @State private var showingKeys = false

    private var pinned: Set<RDPPanelItem> { RDPPanelItem.pinned(pinnedRaw) }
    private var panelShortcutIDs: Set<String> { Set(panelShortcutsRaw.split(separator: ",").map(String.init)) }
    private var panelShortcuts: [RDPPanelShortcut] { shortcuts.filter { panelShortcutIDs.contains($0.id) } }

    var body: some View {
        let compact = size.height < 330
        let items = RDPPanelItem.shown(open: open, pinned: pinned)
        let keys = panelShortcuts
        let length = 32 + CGFloat(items.count + keys.count) * 44 + 8
        let panel = compact ? CGSize(width: length, height: 52) : CGSize(width: 52, height: length)
        let centre = RDPPanelPlacement.centre(in: size, panel: panel, right: right, fraction: fraction)
        let layout = compact ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        let dragging = translation != .zero
        layout {
            Image(systemName: open ? (compact ? "chevron.left" : "chevron.up") : "line.3.horizontal")
                .font(.caption.weight(.bold)).foregroundStyle(.secondary)
                .frame(width: compact ? 32 : 44, height: compact ? 44 : 32)
                .contentShape(Rectangle())
                .accessibilityLabel(open ? "Fold controls" : "Show all controls")
                .accessibilityIdentifier("rdpPanelHandle")
                .accessibilityAddTraits(.isButton)
                .onTapGesture { withAnimation(.snappy(duration: 0.2)) { open.toggle() } }
                // Global space: the panel follows the finger, so local translation would stay near zero.
                .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .updating($translation) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        right = centre.x + value.translation.width > size.width / 2
                        fraction = Double(min(1, max(0, (centre.y + value.translation.height) / max(1, size.height))))
                    })
                .accessibilityAction(named: "Move to other side") { right.toggle() }
            // "…" stays last: the person's shortcuts go before it.
            ForEach(items.filter { $0 != .more }) { item($0) }
            ForEach(keys) { key in
                Button { release(); runShortcut(key.id) } label: {
                    Text(key.title).font(.system(size: 11, weight: .semibold)).lineLimit(2)
                        .multilineTextAlignment(.center).minimumScaleFactor(0.6)
                        .frame(width: 40, height: 40)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Shortcut \(key.title)").accessibilityIdentifier("rdpPanelShortcut")
            }
            if items.contains(.more) { item(.more) }
        }
        .sheet(isPresented: $editingButtons) { buttonsEditor }
        .padding(4)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.08)))
        .shadow(color: .black.opacity(open ? 0.15 : 0.05), radius: 8, y: 2)
        // Faint while folded; fully visible while open or being moved.
        .opacity(open || dragging ? 1 : 0.55)
        .animation(.easeOut(duration: 0.15), value: open)
        .position(x: centre.x + translation.width, y: centre.y + translation.height)
        // A container's identifier would otherwise replace its buttons' own (keyboardButton, rdpControls…).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rdpFloatingPanel")
    }

    @ViewBuilder private func item(_ item: RDPPanelItem) -> some View {
        switch item {
        case .keyboard:
            control(keyboard ? "keyboard.chevron.compact.down" : "keyboard",
                    label: keyboard ? "Hide Keyboard" : "Show Keyboard", id: "keyboardButton") {
                release(); keyboard.toggle()
            }
        case .pcKeyboard:
            control("keyboard.badge.ellipsis", label: pcKeyboard ? "Hide PC Keyboard" : "Show PC Keyboard",
                    id: "pcKeyboardButton", active: pcKeyboard) {
                release(); pcKeyboard.toggle()
            }
        case .pointer:
            control(directTouch ? "hand.point.up.left" : "cursorarrow",
                    label: directTouch ? "Switch to Trackpad" : "Switch to Direct Touch", id: "pointerModeButton") {
                release(); scroll = false; directTouch.toggle()
            }
        case .scroll:
            control("arrow.up.and.down", label: scroll ? "Stop Scrolling" : "Scroll Mode", id: "scrollModeButton", active: scroll) {
                release(); directTouch = false; scroll.toggle()
            }
        case .paste:
            // One tap: the phone's text or picture goes to the PC's clipboard, to paste there (Ctrl+V, right-click).
            control(item.symbol, label: "Send iPhone Clipboard to PC", id: "rdpPaste", caption: "→ PC") {
                release(); sendClipboard()
            }
            .disabled(!clipboardReady)
        case .copyPC:
            // One tap: the PC's selection is copied there and comes to the phone's clipboard.
            control(item.symbol, label: "Copy from PC to iPhone", id: "rdpCopyFromPC", caption: "→ iPhone") {
                release(); copyFromPC()
            }
            .disabled(!clipboardReady)
        case .fit:
            control(item.symbol, label: "Fit Screen", id: "rdpFitScreen", caption: "Fit") {
                release(); fitDesktop()
            }
        case .tv:
            control(onTV ? "tv.fill" : "tv", label: onTV ? "Show on iPhone" : "Show on TV", id: "rdpTVButton",
                    active: onTV, caption: "TV") {
                release(); toggleTV()
            }
        case .more:
            Menu {
                Button("Fit Screen", systemImage: "arrow.down.right.and.arrow.up.left") { release(); fitDesktop() }
                Button("Reset Zoom", systemImage: "1.magnifyingglass", action: fit)
                Button("Panel Buttons…", systemImage: "square.grid.2x2") { release(); editingButtons = true }
                Button("Move Controls to Other Side") { right.toggle() }
                Button(pcKeyboard ? "Hide PC Keyboard" : "PC Keyboard (Tab, F-keys, Number Pad)",
                       systemImage: "keyboard.badge.ellipsis") { release(); pcKeyboard.toggle() }
                Button("Special Keys", systemImage: "command") { release(); showingKeys = true }
                // Settings in their own submenu, so the menu stays short and Disconnect stays on screen sideways.
                Menu("Settings", systemImage: "slider.horizontal.3") {
                    extra()
                }
                Button("Disconnect", systemImage: "arrow.backward", action: back)
            } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44)
            }
            .accessibilityIdentifier("rdpControls")
            .accessibilityLabel("Desktop controls")
            .popover(isPresented: $showingKeys) {
                extraKeys.padding().presentationCompactAdaptation(.popover)
            }
        }
    }

    // Supplied separately so the panel remains small when the system keyboard is hidden.
    var extraKeys: AnyView = AnyView(EmptyView())

    /// Which buttons stay on the folded panel, and which of the person's shortcuts sit there with them.
    private var buttonsEditor: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(RDPPanelItem.allCases.filter { $0 != .more }) { choice in
                        Toggle(isOn: Binding(get: { pinned.contains(choice) }, set: { on in
                            var set = pinned
                            if on { set.insert(choice) } else { set.remove(choice) }
                            pinnedRaw = RDPPanelItem.raw(set.union([.more]))
                        })) {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(choice.label)
                                    Text(choice.detail).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName: choice.symbol) }
                        }
                    }
                } header: { Text("Buttons") } footer: {
                    Text("Buttons that are off are still there: tap the handle at the top of the panel to see all of them.")
                }
                Section {
                    if shortcuts.isEmpty {
                        Text("No shortcuts yet. Make one under Settings → Key Shortcuts.").foregroundStyle(.secondary)
                    }
                    ForEach(shortcuts) { s in
                        Toggle(s.title, isOn: Binding(get: { panelShortcutIDs.contains(s.id) }, set: { on in
                            var set = panelShortcutIDs
                            if on { set.insert(s.id) } else { set.remove(s.id) }
                            panelShortcutsRaw = set.sorted().joined(separator: ",")
                        }))
                    }
                } header: { Text("My Shortcuts") } footer: {
                    Text("A shortcut on the panel sends its keys with one tap, without opening a keyboard.")
                }
            }
            .navigationTitle("Panel Buttons")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { editingButtons = false } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func control(_ symbol: String, label: String, id: String, active: Bool = false, caption: String? = nil,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Image(systemName: symbol).font(.system(size: caption == nil ? 19 : 16, weight: .medium))
                // A word under the picture where two buttons would otherwise look alike (the two clipboard ones).
                if let caption {
                    Text(caption).font(.system(size: 8.5, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
                .frame(width: 44, height: 44)
                .background(active ? Color.accentColor.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label).accessibilityIdentifier(id)
    }
}
