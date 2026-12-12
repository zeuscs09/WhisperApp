import Foundation
import Network
import os
import WhisperCore

/// The keyboard's view of the app, served on loopback (brief 11).
///
/// A keyboard extension cannot record, and a free Apple ID cannot share an App Group
/// with the app, so the app runs this tiny server and the keyboard polls it with Full
/// Access. What is on the wire, which requests exist and how long a result lives are all
/// decided by `BridgeHTTP` / `BridgeResults` in `WhisperCore` (and tested there); this
/// type owns the `NWListener`, the 60 s result memory and the callbacks into
/// `AppModel`.
///
/// **Never put a secret on this channel.** Any app on the device can reach
/// `127.0.0.1:48123`; the handler only ever writes `BridgeState` JSON, ignores request
/// headers and bodies, and caps what it reads. See `NOTES.md` ("The bridge channel").
///
/// The listener is bound to `.loopback` (`requiredInterfaceType`), so the channel is not
/// reachable from the network.
@MainActor
final class KeyboardBridge {
    static let port = BridgeHTTP.port

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.game.whisper.bridge", qos: .utility)
    private let log = Logger(subsystem: "com.game.whisper", category: "bridge")

    private var results = BridgeResults()
    private var startedAt: TimeInterval = ProcessInfo.processInfo.systemUptime

    /// Called for `/start`, `/stop` and `/cancel`, after the reply has been queued.
    var onAction: ((BridgeHTTP.Action) -> Void)?
    /// Called for every `/ack` (the result is already cleared here).
    var onAck: ((String) -> Void)?
    /// Called at the start of every routed request (the host re-checks its mic timeout
    /// here: timers are throttled in the background, requests are not).
    var onRequest: (() -> Void)?
    /// The live state without the bridge's own fields (result/heartbeat are filled here).
    var snapshot: (() -> BridgeState)?

    /// Filled by `AppModel` when a take finishes (`StoredTextSink`).
    func publish(_ text: String) {
        results.publish(text, at: Date().timeIntervalSince1970)
        log.notice("bridge result published (\(text.count, privacy: .public) chars)")
    }

    /// Forget a result (the owner is dictating from the main screen again).
    func clearResult() {
        results.clear()
    }

    /// Seconds since the bridge started.
    var uptime: TimeInterval {
        max(0, ProcessInfo.processInfo.systemUptime - startedAt)
    }

    // MARK: Listening

    /// Bind and listen. Called once at launch; a refused port is logged, not fatal (the
    /// keyboard then reports "Whisper is not answering", and the next launch retries).
    func start() {
        guard listener == nil else { return }
        do {
            // Loopback only: this is what keeps the channel off the network. The whole
            // app would otherwise listen to the keyboard's state from the coffee shop.
            let parameters = NWParameters(tls: nil, tcp: NWProtocolTCP.Options())
            parameters.requiredInterfaceType = .loopback
            guard let port = NWEndpoint.Port(rawValue: Self.port) else {
                log.error("bridge port \(Self.port) is not a valid NWEndpoint.Port")
                return
            }
            let listener = try NWListener(using: parameters, on: port)
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else {
                    connection.cancel()
                    return
                }
                self.serve(connection)
            }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                switch state {
                case let .failed(error):
                    self?.log.error("bridge listener failed: \(error.localizedDescription, privacy: .public)")
                    Task { @MainActor in self?.listenerDied(listener) }
                case .cancelled:
                    // iOS cancels the listener when it suspends the app; without a
                    // rebind the keyboard never gets an answer again until a relaunch.
                    Task { @MainActor in self?.listenerDied(listener) }
                default:
                    break
                }
            }
            listener.start(queue: queue)
            self.listener = listener
            log.notice("bridge listening on 127.0.0.1:\(Self.port, privacy: .public)")
        } catch {
            log.error("bridge listener could not start: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The listener failed or was cancelled by the system: forget it and rebind shortly
    /// (the port can take a moment to be released). Ignores an old listener that was
    /// already replaced.
    private func listenerDied(_ dead: NWListener?) {
        guard let dead, listener === dead else { return }
        listener = nil
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            self?.start()
        }
    }

    /// Rebind if the listener is gone. Called when the app becomes active and on every
    /// keyboard bounce, so a listener that died in the background never stays dead.
    func restartIfNeeded() {
        start()
    }

    /// Unbind (app termination).
    func stop() {
        listener?.cancel()
        listener = nil
    }

    // MARK: One connection

    /// Reads one request on `queue`, decides the answer on the main actor (the snapshot
    /// lives there), then sends it on `queue`. Returns immediately.
    private nonisolated func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        // The listener is already restricted to the loopback interface
        // (`requiredInterfaceType = .loopback`), so a client cannot arrive from the
        // network; the path is not inspected again (its endpoints are not readable from
        // a non-Sendable connection on this queue without more plumbing than the
        // guarantee is worth).
        connection.receive(
            minimumIncompleteLength: 1,
            maximumLength: BridgeHTTP.maximumRequestBytes
        ) { [weak self] data, _, _, error in
            guard let self, let data, error == nil else {
                connection.cancel()
                return
            }
            let line = BridgeHTTP.requestLine(from: data)
            // The snapshot and the result memory live on the main actor; `send` on a
            // `NWConnection` is thread-safe from any queue, so the reply is built there
            // and sent right away.
            Task { @MainActor in
                let bytes = self.answer(to: line)
                connection.send(content: bytes, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
    }

    /// Routes one request line and returns the reply bytes. Runs on the main actor.
    private func answer(to requestLine: String) -> Data {
        onRequest?()
        let action = BridgeHTTP.route(requestLine: requestLine)
        switch action {
        case .notFound:
            return BridgeHTTP.response(code: 404, body: #"{"error":"not found"}"#)
        case .badRequest:
            return BridgeHTTP.response(code: 400, body: #"{"error":"missing id"}"#)
        case let .ack(id):
            results.acknowledge(id: id)
            onAck?(id)
        case .start, .stop, .cancel:
            onAction?(action)
        case .state:
            break
        }
        return BridgeHTTP.response(code: 200, body: jsonBody())
    }

    /// The `BridgeState` for a reply, built from the model's snapshot with this
    /// server's result and the current time.
    private func jsonBody() -> String {
        let now = Date().timeIntervalSince1970
        var state = snapshot?() ?? BridgeState(heartbeat: now, phase: .idle)
        state.heartbeat = now
        state.result = results.pending(at: now)
        return state.jsonString()
    }
}
