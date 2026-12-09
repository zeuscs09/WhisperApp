import os
import UIKit

/// SPIKE 2 (lead, 9 Dec): the keyboard cannot record (spike 1). Test the Wispr pattern:
/// mic key → open the app (it opens the mic, background audio) → app answers through the
/// App Group → keyboard inserts the text. Throwaway code, not v2.
final class KeyboardViewController: UIInputViewController {
    private let log = Logger(subsystem: "com.game.whisper.keyboard", category: "spike2")
    private let status = UILabel()
    private var poll: Timer?
    private var lastInserted: String?
    private var openResult = "not tried"

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.96, green: 0.95, blue: 0.92, alpha: 1)
        status.numberOfLines = 0
        status.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        status.translatesAutoresizingMaskIntoConstraints = false

        let mic = UIButton(type: .system)
        mic.setImage(UIImage(systemName: "mic.fill"), for: .normal)
        mic.addTarget(self, action: #selector(micTapped), for: .touchUpInside)
        mic.translatesAutoresizingMaskIntoConstraints = false

        let globe = UIButton(type: .system)
        globe.setImage(UIImage(systemName: "globe"), for: .normal)
        globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        globe.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(status); view.addSubview(mic); view.addSubview(globe)
        NSLayoutConstraint.activate([
            view.heightAnchor.constraint(equalToConstant: 220),
            status.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            status.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            status.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            mic.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            mic.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: 30),
            mic.widthAnchor.constraint(equalToConstant: 88), mic.heightAnchor.constraint(equalToConstant: 88),
            globe.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            globe.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
        ])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        poll = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        tick()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        poll?.invalidate(); poll = nil
    }

    private var state: [String: Any]?
    private var fetchError = "-"

    private var heartbeatAge: Double? {
        guard let hb = state?["heartbeat"] as? Double else { return nil }
        return Date().timeIntervalSince1970 - hb
    }

    private func fetch(_ url: URL, then: ((Bool) -> Void)? = nil) {
        var req = URLRequest(url: url)
        req.timeoutInterval = 1.5
        req.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: req) { [weak self] data, _, err in
            DispatchQueue.main.async {
                guard let self else { return }
                if let data, let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    self.state = obj; self.fetchError = "ok"
                } else {
                    self.state = nil; self.fetchError = "ERR \((err as NSError?)?.code ?? 0)"
                }
                self.render()
                then?(self.state != nil)
            }
        }.resume()
    }

    private func tick() { fetch(SpikeShared.stateURL) }

    private func render() {
        let hb = heartbeatAge.map { String(format: "%.1fs ago", $0) } ?? "none"
        status.text = """
        fullAccess=\(hasFullAccess) localhost=\(fetchError)
        app heartbeat: \(hb)  mic age: \(state?["age"] ?? "-")s  peak: \(state?["peakDb"] ?? "-") dB  frames: \(state?["frames"] ?? "-") \(state?["fmt"] ?? "")
        app note: \(state?["note"] as? String ?? "-")
        open app: \(openResult)
        """
        if let r = state?["result"] as? [String: Any], let id = r["id"] as? String, id != lastInserted,
           let text = r["text"] as? String {
            lastInserted = id
            textDocumentProxy.insertText(text)
            log.notice("SPIKE2 inserted \(text, privacy: .public)")
        }
    }

    @objc private func micTapped() {
        // Ask the app right now (do not trust an older poll): warm = it answers, no bounce.
        fetch(SpikeShared.requestURL) { [weak self] alive in
            guard let self else { return }
            if alive, let age = self.heartbeatAge, age < 3 {
                self.openResult = "app warm: no bounce"; self.render(); return
            }
            guard let url = URL(string: "\(SpikeShared.scheme)://record") else { return }
            self.openResult = self.openHostApp(url)
            self.render()
        }
    }

    /// Keyboards have no public way to open their app. Walk the responder chain to UIApplication
    /// and call the modern `open:options:completionHandler:` (the old `openURL:` is a no-op now).
    private func openHostApp(_ url: URL) -> String {
        var responder: UIResponder? = self
        while let r = responder {
            let sel = NSSelectorFromString("openURL:options:completionHandler:")
            if String(describing: type(of: r)).contains("UIApplication"), r.responds(to: sel) {
                typealias Fn = @convention(c) (AnyObject, Selector, URL, [String: Any], ((Bool) -> Void)?) -> Void
                let fn = unsafeBitCast(r.method(for: sel), to: Fn.self)
                fn(r, sel, url, [:]) { [weak self] ok in
                    DispatchQueue.main.async { self?.openResult = "open:options sent, completion ok=\(ok)"; self?.render() }
                }
                return "open:options sent (waiting)"
            }
            responder = r.next
        }
        return "no UIApplication in chain"
    }
}
