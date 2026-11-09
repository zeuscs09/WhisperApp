import Foundation
import AppKit
import Combine
import Carbon.HIToolbox
import ApplicationServices

/// Visual processing stage — drives the floating status overlay
enum Stage: Equatable {
    case idle
    case recording
    case transcribing
    case correcting
    case done(String)
    case error(String)
}

/// Orchestrates everything: record → transcribe (cloud/local) → correct (LLM) → paste into focused app
class DictationController: ObservableObject {
    @Published var isRecording = false
    @Published var status = ""
    @Published var stage: Stage = .idle
    @Published var useCloudSTT = true
    @Published var useCorrection = true
    @Published var language = "auto"

    let recorder = AudioRecorder()
    private let whisper = WhisperService()
    private let cloud = CloudTranscriptionService()
    private let correction = TextCorrectionService()
    private lazy var parallelSTT = ParallelSTTRunner { [weak self] url, language, provider, completion in
        guard let self else { completion(nil); return }
        self.cloud.transcribe(fileURL: url, language: language, using: provider) { result in
            if provider.id == STTSettings.current.id, case .failure(let failure) = result {
                self.primarySTTFailure = failure.message(provider: provider.name)
            }
            completion(try? result.get())
        }
    }
    private var processing = false
    /// Set just before afterSTT runs on the same callback, and consumed by it.
    private var primarySTTFailure: String?
    private var cancellables = Set<AnyCancellable>()

    init() {
        recorder.$recordedFileURL
            .compactMap { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] url in self?.handleAudio(url) }
            .store(in: &cancellables)
    }

    func toggle() { recorder.isRecording ? stop() : start() }

    func start() {
        guard !processing, !recorder.isRecording else { return }
        recorder.startRecording()
        isRecording = recorder.isRecording
        if isRecording {
            status = "Listening…"
            stage = .recording
        } else {
            status = "❌ Microphone unavailable"
            stage = .error("Microphone unavailable")
        }
    }

    func stop() {
        guard recorder.isRecording else { return }
        recorder.stopRecording()
        isRecording = false
        status = "⏳ Processing…"
        stage = .transcribing
    }

    private func handleAudio(_ url: URL) {
        processing = true
        let lang = language

        let finishOnMain: (String) -> Void = { [weak self] text in
            DispatchQueue.main.async {
                guard let self = self else { return }
                // แม้ correction ปิดอยู่ หรือ LLM มองข้ามคำเฉพาะ ก็ให้ dictionary เป็นเจ้าบทบาทสุดท้าย
                let final = CorrectionDictionary.shared.apply(to: text)
                let snippet = String(final.prefix(28))
                self.status = "✅ " + snippet
                self.stage = .done(snippet)
                self.processing = false
                Paster.paste(final)
                // กลับเป็น idle หลังโชว์สักครู่
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    guard let self = self else { return }
                    if self.stage == .done(snippet) { self.stage = .idle }
                }
            }
        }

        let afterSTT: (String?) -> Void = { [weak self] result in
            guard let self = self else { return }
            // ลบคำบรรยายเสียง/เหตุการณ์ที่ STT เติมมา เช่น (เสียงลม) (wind) [background noise]
            let text = (result.map { self.stripSoundAnnotations($0) }) ?? ""
            let failure = self.primarySTTFailure
            self.primarySTTFailure = nil
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                let message = failure ?? "No audio detected"
                DispatchQueue.main.async {
                    self.status = "⚠️ " + message
                    self.stage = .error(message)
                    self.processing = false
                    // A provider failure needs action, so leave enough time to read it.
                    let visibleFor = failure == nil ? 1.5 : 4.0
                    DispatchQueue.main.asyncAfter(deadline: .now() + visibleFor) { [weak self] in
                        if self?.stage == .error(message) { self?.stage = .idle }
                    }
                }
                return
            }
            if self.useCorrection {
                DispatchQueue.main.async {
                    self.status = "✨ AI correction…"
                    self.stage = .correcting
                }
                self.correction.correct(text: text, language: lang) { corrected in
                    finishOnMain(corrected ?? text)
                }
            } else {
                finishOnMain(text)
            }
        }

        DispatchQueue.main.async {
            self.status = self.useCloudSTT ? "☁️ Transcribing…" : "📝 Transcribing…"
            self.stage = .transcribing
        }

        if useCloudSTT {
            let primary = STTSettings.current
            let comparison = STTComparisonSettings.current
            let shouldCompare = STTComparisonSettings.isEnabled && comparison.id != primary.id

            if shouldCompare {
                parallelSTT.run(
                    fileURL: url,
                    language: lang,
                    primary: primary,
                    comparison: comparison,
                    onPrimary: afterSTT
                ) { [weak self] pair in
                    guard let self else { return }
                    try? FileManager.default.removeItem(at: url)
                    self.saveComparison(pair, primary: primary, comparison: comparison)
                }
            } else {
                cloud.transcribe(fileURL: url, language: lang, using: primary) { [weak self] result in
                    try? FileManager.default.removeItem(at: url)
                    if case .failure(let failure) = result {
                        self?.primarySTTFailure = failure.message(provider: primary.name)
                    }
                    afterSTT(try? result.get())
                }
            }
        } else {
            whisper.language = lang
            whisper.transcribe(fileURL: url) { result in afterSTT(result) }
        }
    }

    private func saveComparison(
        _ pair: ParallelSTTResult,
        primary: STTProvider,
        comparison: STTProvider
    ) {
        let primaryText = pair.primary.map(stripSoundAnnotations) ?? "No result"
        let comparisonText = pair.comparison.map(stripSoundAnnotations) ?? "No result"
        let record = STTComparisonRecord(
            timestamp: Date(),
            primaryProvider: primary.name,
            primaryModel: STTSettings.model(for: primary),
            primaryText: primaryText,
            comparisonProvider: comparison.name,
            comparisonModel: STTSettings.model(for: comparison),
            comparisonText: comparisonText
        )
        DispatchQueue.main.async {
            STTComparisonStore.shared.append(record)
        }
    }

    /// ลบคำบรรยายเสียง/เหตุการณ์ที่ STT ใส่มา เช่น (เสียงลม) (wind noise) [applause] *laughs*
    /// แบบที่ ElevenLabs Scribe และ Whisper มักแทรกเข้ามา
    private func stripSoundAnnotations(_ text: String) -> String {
        var result = text
        let patterns = [
            "\\([^\\)]*\\)",   // ( ... )   ASCII
            "（[^）]*）",         // （ ... ） fullwidth
            "\\[[^\\]]*\\]",   // [ ... ]
            "【[^】]*】",         // 【 ... 】
            "\\*[^*]*\\*",      // * ... *
            "‹[^›]*›",           // ‹ ... ›
            "«[^»]*»",          // « ... »
        ]
        for p in patterns {
            result = result.replacingOccurrences(of: p, with: " ", options: .regularExpression)
        }
        // กรณีคำบรรยายไม่มีวงเล็บปิด (เช่น "(เสียงลม" ค้าง) ลบคำที่ขึ้นต้นด้วย "เสียง" ที่ค้าง
        // ยุบช่องว่างซ้อน และตัดปีกกะไร
        result = result
            .replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+([,.!?])", with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return result
    }
}

/// Copy text to clipboard and simulate ⌘V into the focused app (requires Accessibility permission)
enum Paster {
    private static var didPrompt = false

    static func paste(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)

        // ไม่มีสิทธิ์ Accessibility → เก็บใน clipboard เงียบๆ ผู้ใช้กด ⌘V เอง
        // (ห้ามเด้ง dialog ตรงนี้ จะวนระหว่าง transcribe ไม่หยุด)
        guard AXIsProcessTrusted() else { return }

        // Small delay to ensure clipboard is set before simulating keystroke
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            let src = CGEventSource(stateID: .combinedSessionState)
            let v = CGKeyCode(kVK_ANSI_V)
            let down = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: true)
            down?.flags = .maskCommand
            let up = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: false)
            up?.flags = .maskCommand
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
        }
    }

    /// ถามสิทธิ์ Accessibility แค่ครั้งเดียวต่อ session (เรียกตอนเปิดแอป)
    static func promptAccessibilityOnce() {
        guard !didPrompt, !AXIsProcessTrusted() else { return }
        didPrompt = true
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }
}
