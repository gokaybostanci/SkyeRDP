import GameController
import Observation
import UIKit

/// Physical mouse input; button releases also run when focus, connection or app activity is lost.
@MainActor @Observable
final class RDPNativeMouse {
    private(set) var connected = false
    var enabled = false { didSet { if !enabled { release() } } }
    var overDesktop = false { didSet { if !overDesktop { release() } } }
    @ObservationIgnored var engine: TrackpadEngine?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var devices: [GCMouse] = []
    @ObservationIgnored private var lastMove = CACurrentMediaTime()

    func start() {
        guard observers.isEmpty else { return }
        for name in [Notification.Name.GCMouseDidConnect, .GCMouseDidDisconnect] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        refresh()
    }
    func stop() {
        enabled = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        unbind()
    }
    private func unbind() {
        release()
        for device in devices {
            device.mouseInput?.mouseMovedHandler = nil
            device.mouseInput?.leftButton.pressedChangedHandler = nil
            device.mouseInput?.rightButton?.pressedChangedHandler = nil
            device.mouseInput?.middleButton?.pressedChangedHandler = nil
            device.mouseInput?.scroll.valueChangedHandler = nil
        }
        devices.removeAll()
        connected = false
        overDesktop = false
    }
    private func refresh() {
        unbind()
        devices = GCMouse.mice()
        connected = !devices.isEmpty
        for device in devices {
            device.handlerQueue = .main
            guard let input = device.mouseInput else { continue }
            input.mouseMovedHandler = { [weak self] _, dx, dy in
                MainActor.assumeIsolated { self?.move(dx: Double(dx), dy: Double(dy), now: CACurrentMediaTime()) }
            }
            input.leftButton.pressedChangedHandler = { [weak self] _, _, down in
                MainActor.assumeIsolated { self?.button(0, down: down) }
            }
            input.rightButton?.pressedChangedHandler = { [weak self] _, _, down in
                MainActor.assumeIsolated { self?.button(1, down: down) }
            }
            input.middleButton?.pressedChangedHandler = { [weak self] _, _, down in
                MainActor.assumeIsolated { self?.button(2, down: down) }
            }
            input.scroll.valueChangedHandler = { [weak self] _, x, y in
                MainActor.assumeIsolated { self?.wheel(x: Double(x), y: Double(y)) }
            }
        }
    }
    func move(dx: Double, dy: Double, now: TimeInterval) {
        defer { lastMove = now }
        guard enabled, overDesktop, dx.isFinite, dy.isFinite else { return }
        engine?.move(dx: CGFloat(dx), dy: CGFloat(-dy), dt: max(0.001, min(0.1, now - lastMove)))
    }
    func button(_ button: Int, down: Bool) {
        guard enabled, overDesktop else { if !down { engine?.releaseButton(button) }; return }
        if down { engine?.pressButton(button, time: CACurrentMediaTime()) }
        else { engine?.releaseButton(button) }
    }
    func wheel(x: Double, y: Double) {
        guard enabled, overDesktop, x.isFinite, y.isFinite else { return }
        engine?.scroll(dx: CGFloat(-x * RDPInput.pointsPerNotch), dy: CGFloat(y * RDPInput.pointsPerNotch))
    }
    func release() {
        for button in 0...2 { engine?.releaseButton(button) }
        engine?.resetScroll()
    }
}
