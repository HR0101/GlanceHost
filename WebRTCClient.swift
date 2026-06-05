import Foundation
import WebRTC
import CoreMedia

protocol WebRTCClientDelegate: AnyObject {
    func webRTCClient(_ client: WebRTCClient, didGenerate candidate: RTCIceCandidate)
    func webRTCClient(_ client: WebRTCClient, didChange state: RTCIceConnectionState)
    /// Viewer side: a remote video track became available and can be rendered.
    func webRTCClient(_ client: WebRTCClient, didReceiveRemote track: RTCVideoTrack)
    /// Data channel: an inbound control/input message arrived.
    func webRTCClient(_ client: WebRTCClient, didReceiveData data: Data)
    /// Data channel became open (ready to send).
    func webRTCClientDataChannelDidOpen(_ client: WebRTCClient)
}

// Default implementations so conformers only override what they need.
extension WebRTCClientDelegate {
    func webRTCClient(_ client: WebRTCClient, didReceiveData data: Data) {}
    func webRTCClientDataChannelDidOpen(_ client: WebRTCClient) {}
}

/// Wraps a single RTCPeerConnection. Used by both Host (sends a screen video
/// track, creates the offer + data channel) and Viewer (receives the track,
/// answers, and sends input over the data channel).
final class WebRTCClient: NSObject {

    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        let encoder = RTCDefaultVideoEncoderFactory()
        let decoder = RTCDefaultVideoDecoderFactory()
        return RTCPeerConnectionFactory(encoderFactory: encoder, decoderFactory: decoder)
    }()

    weak var delegate: WebRTCClientDelegate?

    private let peerConnection: RTCPeerConnection
    private var videoSource: RTCVideoSource?
    private var videoCapturer: RTCVideoCapturer?
    private var videoSender: RTCRtpSender?
    private var dataChannel: RTCDataChannel?

    init(iceServers: [String]) {
        let config = RTCConfiguration()
        config.iceServers = [RTCIceServer(urlStrings: iceServers)]
        config.sdpSemantics = .unifiedPlan
        config.continualGatheringPolicy = .gatherContinually

        let constraints = RTCMediaConstraints(mandatoryConstraints: nil,
                                              optionalConstraints: nil)
        guard let pc = WebRTCClient.factory.peerConnection(with: config,
                                                           constraints: constraints,
                                                           delegate: nil) else {
            fatalError("Could not create RTCPeerConnection")
        }
        self.peerConnection = pc
        super.init()
        pc.delegate = self
    }

    // MARK: - Host: screen video track

    func addScreenTrack() {
        let source = WebRTCClient.factory.videoSource()
        // Lower fps gives each frame far more bits -> sharp text.
        source.adaptOutputFormat(toWidth: 2560, height: 1600, fps: 15)
        let capturer = RTCVideoCapturer(delegate: source)
        let track = WebRTCClient.factory.videoTrack(with: source, trackId: "screen0")
        let sender = peerConnection.add(track, streamIds: ["stream0"])
        self.videoSource = source
        self.videoCapturer = capturer
        self.videoSender = sender
    }

    /// Host: raise the encoder bitrate ceiling (default WebRTC caps are too low
    /// for sharp screen text). Call once the connection is established.
    func setMaxBitrate(_ bps: Int, maxFramerate: Int = 15) {
        guard let sender = videoSender else { return }
        let params = sender.parameters
        // Keep full resolution (sharp text) even under bandwidth pressure;
        // drop framerate instead of blurring.
        params.degradationPreference =
            NSNumber(value: RTCDegradationPreference.maintainResolution.rawValue)
        for enc in params.encodings {
            enc.maxBitrateBps = NSNumber(value: bps)
            enc.maxFramerate = NSNumber(value: maxFramerate)
        }
        sender.parameters = params
    }

    /// Host: apply resolution / fps / bitrate live. `aspect` is the display
    /// width/height so the output keeps the screen's shape (no square crop).
    func applyQuality(_ q: QualitySettings, aspect: Double) {
        let w = q.maxWidth
        let h = max(2, Int((Double(w) / max(aspect, 0.0001)).rounded()))
        videoSource?.adaptOutputFormat(toWidth: Int32(w), height: Int32(h), fps: Int32(q.fps))
        setMaxBitrate(q.bitrateMbps * 1_000_000, maxFramerate: q.fps)
    }

    func push(sampleBuffer: CMSampleBuffer) {
        guard let source = videoSource,
              let capturer = videoCapturer,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let timeStampNs = Int64(CMTimeGetSeconds(
            CMSampleBufferGetPresentationTimeStamp(sampleBuffer)) * 1_000_000_000)
        let rtcBuffer = RTCCVPixelBuffer(pixelBuffer: pixelBuffer)
        let frame = RTCVideoFrame(buffer: rtcBuffer, rotation: ._0, timeStampNs: timeStampNs)
        source.capturer(capturer, didCapture: frame)
    }

    // MARK: - Data channel

    /// Host: create the control data channel before making the offer.
    func createDataChannel() {
        let cfg = RTCDataChannelConfiguration()
        cfg.isOrdered = true
        let dc = peerConnection.dataChannel(forLabel: "control", configuration: cfg)
        dc?.delegate = self
        self.dataChannel = dc
    }

    /// Send raw bytes over the control channel (no-op until it is open).
    func send(_ data: Data) {
        guard let dc = dataChannel, dc.readyState == .open else { return }
        dc.sendData(RTCDataBuffer(data: data, isBinary: true))
    }

    // MARK: - SDP

    func offer(_ completion: @escaping (RTCSessionDescription) -> Void) {
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil,
                                              optionalConstraints: nil)
        peerConnection.offer(for: constraints) { [weak self] sdp, _ in
            guard let self, let sdp else { return }
            self.peerConnection.setLocalDescription(sdp) { _ in completion(sdp) }
        }
    }

    func answer(_ completion: @escaping (RTCSessionDescription) -> Void) {
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil,
                                              optionalConstraints: nil)
        peerConnection.answer(for: constraints) { [weak self] sdp, _ in
            guard let self, let sdp else { return }
            self.peerConnection.setLocalDescription(sdp) { _ in completion(sdp) }
        }
    }

    func set(remoteSdp: RTCSessionDescription, completion: @escaping () -> Void) {
        peerConnection.setRemoteDescription(remoteSdp) { _ in completion() }
    }

    func add(remoteCandidate: RTCIceCandidate) {
        peerConnection.add(remoteCandidate) { error in
            if let error { print("[webrtc] add candidate error: \(error)") }
        }
    }

    func close() {
        dataChannel?.close()
        dataChannel = nil
        peerConnection.close()
    }
}

// MARK: - RTCPeerConnectionDelegate

extension WebRTCClient: RTCPeerConnectionDelegate {
    func peerConnection(_ pc: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        delegate?.webRTCClient(self, didGenerate: candidate)
    }

    func peerConnection(_ pc: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        delegate?.webRTCClient(self, didChange: newState)
    }

    func peerConnection(_ pc: RTCPeerConnection,
                        didAdd rtpReceiver: RTCRtpReceiver,
                        streams: [RTCMediaStream]) {
        if let track = rtpReceiver.track as? RTCVideoTrack {
            delegate?.webRTCClient(self, didReceiveRemote: track)
        }
    }

    /// Viewer side: the host's data channel arrived.
    func peerConnection(_ pc: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        dataChannel.delegate = self
        self.dataChannel = dataChannel
    }

    // Unused but required by the protocol.
    func peerConnection(_ pc: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ pc: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ pc: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ pc: RTCPeerConnection) {}
    func peerConnection(_ pc: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ pc: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
}

// MARK: - RTCDataChannelDelegate

extension WebRTCClient: RTCDataChannelDelegate {
    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        if dataChannel.readyState == .open {
            delegate?.webRTCClientDataChannelDidOpen(self)
        }
    }

    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        delegate?.webRTCClient(self, didReceiveData: buffer.data)
    }
}
