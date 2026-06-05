import Foundation

/// Input/control message sent over the WebRTC data channel.
///
/// Viewer -> Host: pointer/keyboard events (move/down/up/click/scroll/key).
/// Host -> Viewer: `screenInfo` carrying the display aspect ratio so the
/// viewer can map touches onto the letterboxed video correctly.
struct InputEvent: Codable {
    enum Kind: String, Codable {
        // move        : absolute pointer (x,y normalized)
        // moveBy      : relative pointer delta (dx,dy in points) — trackpad
        // down/up/click/rightClick : act at the current cursor position
        // swipe       : 3-finger horizontal swipe -> switch desktop/Space (dx sign = direction)
        // quality     : video quality settings (shared both ways)
        case move, moveBy, down, up, click, rightClick, scroll, key, swipe, screenInfo, quality
    }

    var kind: Kind

    // Pointer position, normalized 0...1 within the screen content.
    var x: Double?
    var y: Double?

    // Scroll deltas (in points).
    var dx: Double?
    var dy: Double?

    // Keyboard: literal text to type, or a special key.
    var text: String?
    var special: Special?
    enum Special: String, Codable { case delete, `return` }

    // screenInfo: display width / height.
    var aspect: Double?

    // quality: shared video settings.
    var quality: QualitySettings?

    init(kind: Kind, x: Double? = nil, y: Double? = nil,
         dx: Double? = nil, dy: Double? = nil,
         text: String? = nil, special: Special? = nil, aspect: Double? = nil,
         quality: QualitySettings? = nil) {
        self.kind = kind
        self.x = x; self.y = y
        self.dx = dx; self.dy = dy
        self.text = text; self.special = special
        self.aspect = aspect
        self.quality = quality
    }

    var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }
    static func decode(_ data: Data) -> InputEvent? {
        try? JSONDecoder().decode(InputEvent.self, from: data)
    }
}
