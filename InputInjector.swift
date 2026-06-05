import Foundation
import CoreGraphics
import ApplicationServices

/// Injects pointer/keyboard events received from the viewer into macOS using
/// CGEvent. Requires Accessibility permission and a NON-sandboxed app.
///
/// Supports both absolute pointing (`move`) and trackpad-style relative motion
/// (`moveBy`). Clicks act at the maintained cursor position.
final class InputInjector {

    private let source = CGEventSource(stateID: .hidSystemState)
    private var isDown = false
    private var cursor: CGPoint?

    /// Trackpad sensitivity (finger points -> screen points).
    var sensitivity: CGFloat = 2.2

    @discardableResult
    func ensureAccessibilityPermission(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    func handle(_ e: InputEvent) {
        switch e.kind {
        case .move:
            let p = absolutePoint(e); cursor = p
            post(isDown ? .leftMouseDragged : .mouseMoved, at: p, button: .left)

        case .moveBy:
            let b = bounds
            var p = currentCursor()
            p.x = clamp(p.x + (e.dx ?? 0) * sensitivity, b.minX, b.maxX - 1)
            p.y = clamp(p.y + (e.dy ?? 0) * sensitivity, b.minY, b.maxY - 1)
            cursor = p
            post(isDown ? .leftMouseDragged : .mouseMoved, at: p, button: .left)

        case .down:
            isDown = true
            post(.leftMouseDown, at: currentCursor(), button: .left)

        case .up:
            isDown = false
            post(.leftMouseUp, at: currentCursor(), button: .left)

        case .click:
            let p = currentCursor()
            post(.leftMouseDown, at: p, button: .left)
            post(.leftMouseUp, at: p, button: .left)

        case .rightClick:
            let p = currentCursor()
            post(.rightMouseDown, at: p, button: .right)
            post(.rightMouseUp, at: p, button: .right)

        case .scroll:
            postScroll(dx: e.dx ?? 0, dy: e.dy ?? 0)

        case .swipe:
            // 3-finger horizontal swipe -> switch desktop/Space (Ctrl + arrow).
            // Swipe right -> previous (left) desktop; swipe left -> next (right).
            let vk: CGKeyCode = (e.dx ?? 0) > 0 ? 123 : 124  // left / right arrow
            postKeyCombo(vk, flags: .maskControl)

        case .key:
            postKey(e)

        case .screenInfo, .quality:
            break
        }
    }

    // MARK: - Geometry

    private var bounds: CGRect { CGDisplayBounds(CGMainDisplayID()) }

    private func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
        min(max(v, lo), hi)
    }

    private func currentCursor() -> CGPoint {
        if let c = cursor { return c }
        let c = CGEvent(source: nil)?.location ?? CGPoint(x: bounds.midX, y: bounds.midY)
        cursor = c
        return c
    }

    private func absolutePoint(_ e: InputEvent) -> CGPoint {
        let b = bounds
        let nx = clamp(CGFloat(e.x ?? 0), 0, 1)
        let ny = clamp(CGFloat(e.y ?? 0), 0, 1)
        return CGPoint(x: b.minX + nx * b.width, y: b.minY + ny * b.height)
    }

    // MARK: - Posting

    private func post(_ type: CGEventType, at p: CGPoint, button: CGMouseButton) {
        guard let ev = CGEvent(mouseEventSource: source, mouseType: type,
                               mouseCursorPosition: p, mouseButton: button) else { return }
        ev.post(tap: .cghidEventTap)
    }

    private func postScroll(dx: Double, dy: Double) {
        guard let ev = CGEvent(scrollWheelEvent2Source: source, units: .pixel,
                               wheelCount: 2,
                               wheel1: Int32(-dy), wheel2: Int32(-dx), wheel3: 0) else { return }
        ev.post(tap: .cghidEventTap)
    }

    private func postKeyCombo(_ vk: CGKeyCode, flags: CGEventFlags) {
        if let down = CGEvent(keyboardEventSource: source, virtualKey: vk, keyDown: true) {
            down.flags = flags
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(keyboardEventSource: source, virtualKey: vk, keyDown: false) {
            up.flags = flags
            up.post(tap: .cghidEventTap)
        }
    }

    private func postKey(_ e: InputEvent) {
        if let special = e.special {
            let vk: CGKeyCode = special == .delete ? 51 : 36 // delete / return
            CGEvent(keyboardEventSource: source, virtualKey: vk, keyDown: true)?
                .post(tap: .cghidEventTap)
            CGEvent(keyboardEventSource: source, virtualKey: vk, keyDown: false)?
                .post(tap: .cghidEventTap)
            return
        }
        guard let text = e.text, !text.isEmpty else { return }
        var chars = Array(text.utf16)
        if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) {
            down.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: &chars)
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
            up.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: &chars)
            up.post(tap: .cghidEventTap)
        }
    }
}
