import SwiftUI

enum RDPPanelPlacement {
    static func centre(in size: CGSize, panel: CGSize, right: Bool, fraction: Double) -> CGPoint {
        let x = right ? size.width - panel.width / 2 - 8 : panel.width / 2 + 8
        let y = CGFloat(min(1, max(0, fraction))) * size.height
        return CGPoint(x: min(max(panel.width / 2, x), max(panel.width / 2, size.width - panel.width / 2)),
                       y: min(max(panel.height / 2 + 8, y), max(panel.height / 2 + 8, size.height - panel.height / 2 - 8)))
    }
}

struct RDPFloatingControls<Extra: View>: View {
    let size: CGSize
    @Binding var keyboard: Bool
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
    @GestureState private var translation = CGSize.zero
    @State private var showingPaste = false
    @State private var showingKeys = false

    var body: some View {
        let compact = size.height < 330
        let panel = compact ? CGSize(width: 260, height: 56) : CGSize(width: 56, height: 260)
        let centre = RDPPanelPlacement.centre(in: size, panel: panel, right: right, fraction: fraction)
        let layout = compact ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            Image(systemName: compact ? "line.3.horizontal" : "line.3.horizontal.decrease")
                .font(.caption.weight(.bold)).foregroundStyle(.secondary)
                .frame(width: compact ? 32 : 48, height: compact ? 48 : 32)
                .contentShape(Rectangle())
                .accessibilityLabel("Move controls")
                .accessibilityIdentifier("rdpPanelHandle")
                // Global space: the panel follows the finger, so local translation would stay near zero.
                .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .updating($translation) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        right = centre.x + value.translation.width > size.width / 2
                        fraction = Double(min(1, max(0, (centre.y + value.translation.height) / max(1, size.height))))
                    })
                .accessibilityAction(named: "Move to other side") { right.toggle() }
            control(keyboard ? "keyboard.chevron.compact.down" : "keyboard",
                    label: keyboard ? "Hide Keyboard" : "Show Keyboard", id: "keyboardButton") {
                release(); keyboard.toggle()
            }
            control(directTouch ? "hand.point.up.left" : "cursorarrow",
                    label: directTouch ? "Switch to Trackpad" : "Switch to Direct Touch", id: "pointerModeButton") {
                release(); scroll = false; directTouch.toggle()
            }
            control("arrow.up.and.down", label: scroll ? "Stop Scrolling" : "Scroll Mode", id: "scrollModeButton", active: scroll) {
                release(); directTouch = false; scroll.toggle()
            }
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
            Menu {
                Button("Fit Screen", systemImage: "arrow.down.right.and.arrow.up.left", action: fit)
                Button("Move Controls to Other Side") { right.toggle() }
                Button("Special Keys", systemImage: "command") { release(); showingKeys = true }
                extra()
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
        .padding(4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.15), radius: 10, y: 3)
        .position(x: centre.x + translation.width, y: centre.y + translation.height)
        // A container's identifier would otherwise replace its buttons' own (keyboardButton, rdpControls…).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rdpFloatingPanel")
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
