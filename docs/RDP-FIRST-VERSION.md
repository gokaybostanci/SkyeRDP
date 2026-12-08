# RDP first version: implementation and validation

Implemented on top of `8249be0f46b4e914dadad48126223792400c837a`.

## Behavior

- Server pixel-buffer dimensions update the picture, direct-touch engine and trackpad together. A resize releases held input before changing its coordinate system. Late frames and cursor reports from a replaced session are ignored.
- Paints skipped during main-queue delivery retain a dirty flag. The session thread delivers the newest framebuffer even if the desktop stops changing.
- The picture's controls menu switches between direct touch and trackpad, shows/hides the keyboard, resets zoom, and selects a resolution. Hiding the upright keyboard expands the picture; trackpad mode retains a pad below it.
- Direct touch: tap to click (successive taps produce double-clicks), hold and lift for right-click, hold and move to drag, one-finger swipe to scroll Windows. Pinch zooms between fit and 4×; two-finger movement pans the local picture. This is mouse emulation, not Windows multitouch.
- Automatic resolution follows the picture view's point size and screen scale, debounced by 500 ms. It is capped to a QHD pixel budget and a 4096-pixel edge. The existing 1080p default remains compatible with saved settings. Select Automatic in settings or the session menu to enable it.
- The FreeRDP Display Control bridge waits for server capabilities before sending a single-monitor layout. Unsupported/rejected layouts keep the current desktop. The picture uses the dimensions actually received, not the requested ones. DPI remains a connection setting.
- Existing certificate validation, app lock, password storage and NLA/TLS settings are retained.

## Build on a Mac

The new C bridge is included only by `project-rdp.yml`. Regenerate the project; opening an old generated project alone will not include the bridge.

From `app/`, after installing the prerequisites in `docs/INSTALL.md`:

```sh
scripts/fetch-glassact.sh
scripts/build-freerdp.sh
DUO_RDP=YES xcodegen generate
xcodebuild test -project DuoDesktop.xcodeproj -scheme DuoDesktop \
  -destination 'platform=iOS Simulator,name=iPhone Duo' \
  -only-testing:DuoDesktopTests/RDPViewportTests \
  -only-testing:DuoDesktopTests/RDPDirectControlTests \
  -only-testing:DuoDesktopTests/RemoteDesktopM1Tests \
  -only-testing:DuoDesktopTests/RemoteDesktopM2Tests \
  CODE_SIGNING_ALLOWED=NO
```

Then run `scripts/test.sh` for the repository's build-switch matrix and full unit suite. Use an available simulator name if the installed runtime differs.

## Validation performed in this workspace

Windows has no Xcode, Swift compiler or iOS SDK. Swift and C files were parsed with Tree-sitter, project YAML was parsed, and whitespace/diff checks were performed. These are syntax/configuration checks, **not compilation or passing XCTest results**. FreeRDP bridge declarations and lifecycle were checked against the pinned 3.33.1 source.

New XCTest cases cover letterboxing, zoom/pan coordinate mapping, drag edge clamping, automatic resolution limits/rotation, saved Automatic settings, resize during drag, and cancellation without an accidental right-click. They still require execution on the Mac.

## Real-device acceptance

1. Connect to Windows with 1080p, then request 1440p. Click all four corners and select text after each resize.
2. Select Automatic. Rotate and hide/show the keyboard. After the layout settles, verify the server changes resolution without reconnecting. A server without Display Control must remain usable at its current size.
3. Test taps, double-clicks, long-press right-click, hold/drag, one-finger scrolling, pinch and two-finger pan at each resolution. Black bars must not send clicks.
4. During a drag, rotate, resize, switch control mode or lock the phone. No mouse button or modifier may remain held.
5. Switch away/back, reconnect, and move the server's pointer. Frames or pointer events from the old session must not overwrite the new one.
6. Make a final small visual update while the UI is busy, then leave Windows idle: the last update must still appear.
7. Check keyboard visibility and controls in upright and sideways layouts; verify trackpad remains available when its mode is selected and keyboard is hidden.

Outside this change: folded outer-screen session continuity, RDPGFX/H.264 enablement, 4K, clipboard and server cursor shapes. Performance and gesture feel have not been measured on a device.
