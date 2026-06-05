import Foundation
import Network

/// Embedded signaling relay so the Mac app does not need a separate terminal
/// process. Same protocol as the standalone SignalingServer: relays offer /
/// answer / candidate between peers in the same room.
///
/// If the port is already taken (e.g. an external server is running), the
/// listener simply fails and the host still connects to that existing server.
final class SignalingServer {

    private let port: NWEndpoint.Port
    private var listener: NWListener?
    private let hub = RoomHub()
    var onLog: ((String) -> Void)?

    init(port: UInt16 = 8888) {
        self.port = NWEndpoint.Port(rawValue: port)!
    }

    var isRunning: Bool { listener != nil }

    func start() {
        guard listener == nil else { return }
        let params = NWParameters.tcp
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)

        do {
            let listener = try NWListener(using: params, on: port)
            listener.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.log("listening on ws://0.0.0.0:\(self.port.rawValue)")
                case .failed(let error):
                    self.log("listener failed (外部サーバー使用?): \(error)")
                    self.listener = nil
                default:
                    break
                }
            }
            listener.start(queue: .global())
            self.listener = listener
        } catch {
            log("could not start: \(error)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func accept(_ conn: NWConnection) {
        let peer = PeerConn(conn)
        Task { await hub.add(peer) }
        conn.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.log("peer \(peer.shortID) connected")
                self.receive(on: conn, peer: peer)
            case .failed, .cancelled:
                Task { await self.hub.remove(peer) }
                conn.cancel()
            default:
                break
            }
        }
        conn.start(queue: .global())
    }

    private func receive(on conn: NWConnection, peer: PeerConn) {
        conn.receiveMessage { [weak self] data, context, _, error in
            guard let self else { return }
            if error != nil { Task { await self.hub.remove(peer) }; conn.cancel(); return }
            if let md = context?.protocolMetadata.first as? NWProtocolWebSocket.Metadata,
               md.opcode == .close {
                Task { await self.hub.remove(peer) }; conn.cancel(); return
            }
            if let data, let text = String(data: data, encoding: .utf8) {
                self.handle(text, peer: peer)
            }
            self.receive(on: conn, peer: peer)
        }
    }

    private func handle(_ text: String, peer: PeerConn) {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else { return }
        if type == "join" {
            let room = (obj["room"] as? String) ?? "default"
            let role = (obj["role"] as? String) ?? "viewer"
            self.log("peer \(peer.shortID) joined room \(room) as \(role)")
            Task { await hub.join(peer, room: room) }
        } else {
            Task { await hub.relay(from: peer, raw: text) }
        }
    }

    private func log(_ m: String) {
        onLog?(m)
        print("[signaling] \(m)")
    }
}

private final class PeerConn {
    let id = UUID()
    let connection: NWConnection
    var room: String?
    var shortID: String { String(id.uuidString.prefix(8)) }
    init(_ connection: NWConnection) { self.connection = connection }

    func send(_ text: String) {
        let md = NWProtocolWebSocket.Metadata(opcode: .text)
        let ctx = NWConnection.ContentContext(identifier: "send", metadata: [md])
        connection.send(content: text.data(using: .utf8), contentContext: ctx,
                        isComplete: true, completion: .contentProcessed { _ in })
    }
}

private actor RoomHub {
    private var peers: [UUID: PeerConn] = [:]

    func add(_ peer: PeerConn) { peers[peer.id] = peer }

    func remove(_ peer: PeerConn) {
        peers[peer.id] = nil
        if let room = peer.room {
            broadcast(to: room, except: peer.id, text: #"{"type":"peer-left"}"#)
        }
    }

    func join(_ peer: PeerConn, room: String) {
        peer.room = room
        broadcast(to: room, except: peer.id, text: #"{"type":"peer-joined"}"#)
    }

    func relay(from peer: PeerConn, raw: String) {
        guard let room = peer.room else { return }
        broadcast(to: room, except: peer.id, text: raw)
    }

    private func broadcast(to room: String, except: UUID, text: String) {
        for p in peers.values where p.room == room && p.id != except {
            p.send(text)
        }
    }
}
