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
    case keyboard, pcKeyboard, pointer, scroll, paste, more
    var id: String { rawValue }
    var label: String {
        switch self {
        case .keyboard: "Keyboard"
        case .pcKeyboard: "PC Keyboard"
        case .pointer: "Touch / Trackpad"
        case .scroll: "Scroll Mode"
        case .paste: "Paste from iPhone"
        case .more: "Quick Settings"
        }
    }
    static let defaultPinned = "keyboard,pcKeyboard,more"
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

struct RDPFloatingControls<Extra: View>: View {
    let size: CGSize
    @Binding var keyboard: Bool
    @Binding var pcKeyboard: Bool
    @Binding var directTouch: Bool
    @Binding var scroll: Bool
    let clipboardReady: Bool
    let paste: (String) -> Void
    let fit: () -> Void
    let back: () -> Void
    let release: () -> Void
    @ViewBuilder let extra: () -> Extra
    @AppStorage("rdp.panel.right") private var right = false
    @AppStorage("rdp.panel.height") private var fraction = 0.5
    /// Folded by default: only the pinned buttons and the handle, faint, so the desktop stays in view.
    @AppStorage("rdp.panel.open") private var open = false
    @AppStorage("rdp.panel.pinned") private var pinnedRaw = RDPPanelItem.defaultPinned
    @GestureState private var translation = CGSize.zero
    @State private var showingPaste = false
    @State private var showingKeys = false

    private var pinned: Set<RDPPanelItem> { RDPPanelItem.pinned(pinnedRaw) }

    var body: some View {
        let compact = size.height < 330
        let items = RDPPanelItem.shown(open: open, pinned: pinned)
        let length = 32 + CGFloat(items.count) * 44 + 8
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
            ForEach(items) { item($0) }
        }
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
            control("doc.on.clipboard", label: "Paste from iPhone", id: "rdpPaste", active: showingPaste) {
                release(); showingPaste = true
            }
            .disabled(!clipboardReady)
            .popover(isPresented: $showingPaste) {
                VStack(spacing: 10) {
                    Text("Paste text to PC").font(.headline)
                    PasteControl { text in showingPaste = false; paste(text) }
                        .frame(width: 160, height: 44)
                    Text("Text copied on the PC is also available on this iPhone.")
                        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: 220)
                }.padding().presentationCompactAdaptation(.popover)
            }
        case .more:
            Menu {
                Button("Fit Screen", systemImage: "arrow.down.right.and.arrow.up.left", action: fit)
                Button("Move Controls to Other Side") { right.toggle() }
                Button("Special Keys", systemImage: "command") { release(); showingKeys = true }
                // Settings in their own submenu, so the menu stays short and Disconnect stays on screen sideways.
                Menu("Settings", systemImage: "slider.horizontal.3") {
                    extra()
                    Menu("Always Show") {
                        ForEach(RDPPanelItem.allCases) { choice in
                            Toggle(choice.label, isOn: Binding(get: { pinned.contains(choice) }, set: { on in
                                var set = pinned
                                if on { set.insert(choice) } else { set.remove(choice) }
                                pinnedRaw = RDPPanelItem.raw(set)
                            }))
                        }
                    }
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

    private func control(_ symbol: String, label: String, id: String, active: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 19, weight: .medium))
                .frame(width: 44, height: 44)
                .background(active ? Color.accentColor.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label).accessibilityIdentifier(id)
    }
}
