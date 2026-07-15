import Foundation

struct ParallelSTTResult: Equatable {
    let primary: String?
    let comparison: String?
}

final class ParallelSTTRunner {
    typealias Transcriber = (
        URL,
        String,
        STTProvider,
        @escaping (String?) -> Void
    ) -> Void

    private let transcribe: Transcriber

    init(transcribe: @escaping Transcriber) {
        self.transcribe = transcribe
    }

    func run(
        fileURL: URL,
        language: String,
        primary: STTProvider,
        comparison: STTProvider,
        onPrimary: @escaping (String?) -> Void,
        onComplete: @escaping (ParallelSTTResult) -> Void
    ) {
        let state = ParallelSTTState(onComplete: onComplete)

        transcribe(fileURL, language, primary) { result in
            onPrimary(result)
            state.finishPrimary(result)
        }
        transcribe(fileURL, language, comparison) { result in
            state.finishComparison(result)
        }
    }
}

private final class ParallelSTTState {
    private let lock = NSLock()
    private let onComplete: (ParallelSTTResult) -> Void
    private var primaryFinished = false
    private var comparisonFinished = false
    private var primary: String?
    private var comparison: String?

    init(onComplete: @escaping (ParallelSTTResult) -> Void) {
        self.onComplete = onComplete
    }

    func finishPrimary(_ result: String?) {
        finish(isPrimary: true, result: result)
    }

    func finishComparison(_ result: String?) {
        finish(isPrimary: false, result: result)
    }

    private func finish(isPrimary: Bool, result: String?) {
        var completedPair: ParallelSTTResult?

        lock.lock()
        if isPrimary {
            guard !primaryFinished else { lock.unlock(); return }
            primaryFinished = true
            primary = result
        } else {
            guard !comparisonFinished else { lock.unlock(); return }
            comparisonFinished = true
            comparison = result
        }
        if primaryFinished && comparisonFinished {
            completedPair = ParallelSTTResult(primary: primary, comparison: comparison)
        }
        lock.unlock()

        if let completedPair {
            onComplete(completedPair)
        }
    }
}
