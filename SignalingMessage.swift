import Foundation

/// One signaling message exchanged over the WebSocket relay.
struct SignalingMessage: Codable {
    var type: String
    var room: String?
    var role: String?

    // offer / answer
    var sdp: String?

    // ICE candidate
    var candidate: String?
    var sdpMid: String?
    var sdpMLineIndex: Int32?

    init(type: String,
         room: String? = nil,
         role: String? = nil,
         sdp: String? = nil,
         candidate: String? = nil,
         sdpMid: String? = nil,
         sdpMLineIndex: Int32? = nil) {
        self.type = type
        self.room = room
        self.role = role
        self.sdp = sdp
        self.candidate = candidate
        self.sdpMid = sdpMid
        self.sdpMLineIndex = sdpMLineIndex
    }
}
