import Foundation
import Combine
import CoreGraphics
import WebRTC

/// Drives the host side: capture screen -> WebRTC video track, exchange
/// signaling, and offer to viewers that join the room.
///
/// Ordering note (Phase 1): start the Host first, then connect a Viewer.
/// When the viewer joins, the server sends us `peer-joined` and we create
/// the offer.
@MainActor
final class HostViewModel: ObservableObject {

    @Published var serverURL = "ws://127.0.0.1:8888"
    @Published var room = "1234"
    @Published var status = "停止中"
    @Published var isSharing = false
    @Published var quality = QualitySettings.load()

    /// Reachable URLs for the iPhone to connect to (LAN + Tailscale).
    struct HostAddress: Identifiable {
        let id = UUID()
        let label: String
        let url: String
        let isTailscale: Bool
    }
    @Published var addresses: [HostAddress] = []

    func refreshAddresses() {
        var list = NetworkInfo.ipv4Addresses().map { item -> HostAddress in
            let isTail = item.ip.hasPrefix("100.")
            let label = isTail ? "Tailscale（外出先から）"
                               : (item.name == "en0" ? "Wi-Fi / LAN" : item.name)
            return HostAddress(label: label, url: "ws://\(item.ip):8888", isTailscale: isTail)
        }
        list.sort { ($0.isTailscale ? 0 : 1) < ($1.isTailscale ? 0 : 1) }
        addresses = list
    }

    private var signaling: SignalingClient?
    private var webRTC: WebRTCClient?
    private let capture = ScreenCaptureManager()
    private let injector = InputInjector()
    private let server = SignalingServer()   // embedded: no terminal needed

    private let iceServers = ["stun:stun.l.google.com:19302"]

    func start() {
        guard let url = URL(string: serverURL) else {
            status = "URLが不正です"
            return
        }
        isSharing = true
        status = "画面キャプチャを準備中…"
        refreshAddresses()

        // Start the embedded signaling server (no-op if a server is already
        // running on the port).
        server.start()

        let webRTC = WebRTCClient(iceServers: iceServers)
        webRTC.delegate = self
        webRTC.addScreenTrack()
        webRTC.createDataChannel()   // control channel for remote input
        self.webRTC = webRTC

        // Prompt for Accessibility permission early (needed to inject events).
        _ = injector.ensureAccessibilityPermission(prompt: true)

        // Forward captured frames into the WebRTC track.
        capture.onFrame = { [weak webRTC] buffer in
            webRTC?.push(sampleBuffer: buffer)
        }
        capture.onStopped = { [weak self] error in
            Task { @MainActor in self?.status = "キャプチャ停止: \(error?.localizedDescription ?? "")" }
        }

        Task {
            do {
                try await capture.start()
                self.connectSignaling(url: url)
            } catch {
                self.status = "画面収録の許可が必要です: \(error.localizedDescription)"
                self.isSharing = false
            }
        }
    }

    func stop() {
        signaling?.disconnect()
        signaling = nil
        webRTC?.close()
        webRTC = nil
        Task { await capture.stop() }
        server.stop()
        isSharing = false
        status = "停止中"
    }

    private func connectSignaling(url: URL) {
        let signaling = SignalingClient(url: url)
        self.signaling = signaling
        signaling.onOpen = { [weak self] in
            guard let self else { return }
            self.status = "接続中。Viewerの参加を待っています…"
            self.signaling?.send(SignalingMessage(type: "join", room: self.room, role: "host"))
        }
        signaling.onMessage = { [weak self] message in
            self?.handle(message)
        }
        signaling.onClose = { [weak self] error in
            self?.status = "シグナリング切断: \(error?.localizedDescription ?? "")"
        }
        signaling.connect()
    }

    private func handle(_ message: SignalingMessage) {
        switch message.type {
        case "peer-joined":
            status = "Viewerが参加。オファーを送信します…"
            sendOffer()
        case "answer":
            guard let sdp = message.sdp else { return }
            webRTC?.set(remoteSdp: RTCSessionDescription(type: .answer, sdp: sdp)) { [weak self] in
                Task { @MainActor in self?.status = "ストリーミング中" }
            }
        case "candidate":
            guard let cand = message.candidate else { return }
            let candidate = RTCIceCandidate(sdp: cand,
                                            sdpMLineIndex: message.sdpMLineIndex ?? 0,
                                            sdpMid: message.sdpMid)
            webRTC?.add(remoteCandidate: candidate)
        case "peer-left":
            status = "Viewerが離脱しました"
        default:
            break
        }
    }

    private func sendOffer() {
        webRTC?.offer { [weak self] sdp in
            self?.signaling?.send(SignalingMessage(type: "offer", sdp: sdp.sdp))
        }
    }

    /// Apply quality (from host UI or from the viewer) and broadcast it so both
    /// sides stay in sync.
    func setQuality(_ q: QualitySettings) {
        quality = q
        q.save()
        webRTC?.applyQuality(q, aspect: displayAspect)
        webRTC?.send(InputEvent(kind: .quality, quality: q).data)
    }

    private var displayAspect: Double {
        let b = CGDisplayBounds(CGMainDisplayID())
        return b.height == 0 ? 16.0 / 10.0 : Double(b.width / b.height)
    }
}

extension HostViewModel: WebRTCClientDelegate {
    nonisolated func webRTCClient(_ client: WebRTCClient, didGenerate candidate: RTCIceCandidate) {
        Task { @MainActor in
            signaling?.send(SignalingMessage(type: "candidate",
                                             candidate: candidate.sdp,
                                             sdpMid: candidate.sdpMid,
                                             sdpMLineIndex: candidate.sdpMLineIndex))
        }
    }

    nonisolated func webRTCClient(_ client: WebRTCClient, didChange state: RTCIceConnectionState) {
        Task { @MainActor in
            switch state {
            case .connected, .completed:
                status = "ストリーミング中"
                client.applyQuality(quality, aspect: displayAspect)
                client.send(InputEvent(kind: .quality, quality: quality).data)
            case .disconnected: status = "接続が不安定です"
            case .failed: status = "接続失敗"
            default: break
            }
        }
    }

    nonisolated func webRTCClient(_ client: WebRTCClient, didReceiveRemote track: RTCVideoTrack) {
        // Host does not render remote video.
    }

    /// Inbound data from the viewer -> input injection or quality change.
    nonisolated func webRTCClient(_ client: WebRTCClient, didReceiveData data: Data) {
        guard let event = InputEvent.decode(data) else { return }
        Task { @MainActor in
            if event.kind == .quality, let q = event.quality {
                self.setQuality(q)
            } else {
                self.injector.handle(event)
            }
        }
    }

    /// Control channel is open: send the display aspect and reflect permission.
    nonisolated func webRTCClientDataChannelDidOpen(_ client: WebRTCClient) {
        Task { @MainActor in
            let bounds = CGDisplayBounds(CGMainDisplayID())
            let info = InputEvent(kind: .screenInfo, aspect: bounds.width / bounds.height)
            client.send(info.data)

            let granted = injector.ensureAccessibilityPermission(prompt: true)
            status = granted
                ? "操作可能（ストリーミング中）"
                : "操作にはアクセシビリティ許可が必要です（システム設定→プライバシー→アクセシビリティ）"
        }
    }
}
