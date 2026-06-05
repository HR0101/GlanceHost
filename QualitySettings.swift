import Foundation

/// Video quality settings, shared between host and viewer over the data
/// channel. The host applies them to the encoder; both UIs display them.
struct QualitySettings: Codable, Equatable {
    var maxWidth: Int      // long-side cap in px
    var fps: Int
    var bitrateMbps: Int

    static let widths    = [1280, 1600, 1920, 2560, 3008]
    static let fpsValues = [10, 15, 24, 30, 60]
    static let bitrates  = [4, 8, 12, 20, 30, 50]

    static let `default` = QualitySettings(maxWidth: 2560, fps: 15, bitrateMbps: 20)

    static func load() -> QualitySettings {
        if let data = UserDefaults.standard.data(forKey: "glance.quality"),
           let q = try? JSONDecoder().decode(QualitySettings.self, from: data) {
            return q
        }
        return .default
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: "glance.quality")
        }
    }
}
