import Foundation

/// Thin WebSocket client for the signaling server, shared by Host and Viewer.
/// Uses URLSessionWebSocketTask so there is no third-party dependency.
final class SignalingClient: NSObject, URLSessionWebSocketDelegate {

    private let url: URL
    private var task: URLSessionWebSocketTask?
    private lazy var session: URLSession = {
        URLSession(configuration: .default, delegate: self, delegateQueue: nil)
    }()

    /// Called on the main queue when the socket is open and ready to send.
    var onOpen: (() -> Void)?
    /// Called on the main queue for every decoded inbound message.
    var onMessage: ((SignalingMessage) -> Void)?
    /// Called on the main queue when the socket closes or errors out.
    var onClose: ((Error?) -> Void)?

    init(url: URL) {
        self.url = url
    }

    func connect() {
        let task = session.webSocketTask(with: url)
        self.task = task
        task.resume()
        receive()
    }

    func disconnect() {
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }

    func send(_ message: SignalingMessage) {
        guard let task else { return }
        guard let data = try? JSONEncoder().encode(message),
              let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { error in
            if let error { print("[signaling] send error: \(error)") }
        }
    }

    private func receive() {
        task?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                if case .string(let text) = message,
                   let data = text.data(using: .utf8),
                   let decoded = try? JSONDecoder().decode(SignalingMessage.self, from: data) {
                    DispatchQueue.main.async { self.onMessage?(decoded) }
                }
                self.receive() // keep listening
            case .failure(let error):
                DispatchQueue.main.async { self.onClose?(error) }
            }
        }
    }

    // MARK: URLSessionWebSocketDelegate

    func urlSession(_ session: URLSession,
                    webSocketTask: URLSessionWebSocketTask,
                    didOpenWithProtocol protocol: String?) {
        DispatchQueue.main.async { self.onOpen?() }
    }

    func urlSession(_ session: URLSession,
                    webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
                    reason: Data?) {
        DispatchQueue.main.async { self.onClose?(nil) }
    }
}
