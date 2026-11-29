# Brief 09 — iOS `WhisperCore` package (for whisper-pi)

Read first: `docs/MOBILE-SPEC-IOS.md`, `docs/MOBILE-SPEC.md` section 2.3–2.5, `docs/mobile/briefs/05-gemini-stt.md`.
Reference implementations to port (read them fully): `android/app/src/main/java/com/game/whisper/stt/*.kt`,
`android/app/src/main/java/com/game/whisper/core/*.kt`, and on the Mac `Sources/GeminiAudioAPI.swift`, `Sources/STTFailure.swift`.
Write only under `ios/WhisperCore/`. The package skeleton exists (`Package.swift`, `WhisperCoreInfo.swift`). Do not touch the app target.
No third-party dependencies, Foundation only. Swift 5 language mode (tools 5.9). No `!`, no `try!`, no `fatalError`.

## Try to run the tests yourself
`cd ios/WhisperCore && swift test`. It may or may not work inside your sandbox. Try it once. If it works, run it after every
edit and only report what you saw. If it fails because of the sandbox (not your code), say that in NOTES.md and continue by
reading. The lead runs it for you either way.

## Files (`ios/WhisperCore/Sources/WhisperCore/`)
- `Language.swift`: `enum Language { auto, thai, english }`, `elevenLabsCode: String?` (`nil`, `"tha"`, `"eng"`).
- `SttProvider.swift`: `enum SttProvider { elevenLabs, gemini }` with `displayName` ("ElevenLabs", "Gemini"), `defaultModel`
  (`scribe_v2`, `gemini-3.5-flash`), `secretName`, `static let defaultProvider = elevenLabs`.
- `SttFailure.swift`: `enum SttFailure: Error, Equatable { missingKey, keyRejected, quota, rateLimited, http(Int), network, timeout, badResponse }`.
- `SttResult.swift`: `enum SttResult: Equatable { text(String), empty, failure(SttFailure) }` and
  `protocol SttClient { func transcribe(wav: Data, language: Language) async -> SttResult }`.
- `HTTPTransport.swift`: `protocol HTTPTransport { func post(url: URL, headers: [String:String], body: Data, connectTimeout: TimeInterval, readTimeout: TimeInterval) async throws -> HTTPResponse }`,
  `struct HTTPResponse { let code: Int; let body: Data }`, and `URLSessionTransport` (uses `URLSession` with a per-request
  `timeoutInterval`; maps `URLError.timedOut` to a thrown `TransportError.timedOut`, every other `URLError` to `.network`).
- `WavEncoder.swift`: `static func encode(pcm: [Int16], sampleRate: Int = 16000) -> Data` (44-byte header, little endian).
- `ElevenLabsSttClient.swift`: multipart request exactly as Android spec 2.4 (`xi-api-key`, `model_id`, `tag_audio_events=false`,
  `language_code` only for Thai/English, file `audio.wav` `audio/wav`). Body built as `Data` with a random boundary.
  Parse the response with `JSONSerialization` (it works in `swift test`, unlike `org.json` on Android).
- `GeminiSttClient.swift`: request and prompt text as brief 05 (header `x-goog-api-key`, `inline_data` base64 wav, `thinkingLevel: minimal`),
  response = joined `candidates[0].content.parts[*].text`, trimmed.
- Failure mapping for BOTH clients (same table):
  - no key → `missingKey` and **no HTTP call**;
  - non-2xx **and** body contains billing/quota/credit/payment (ElevenLabs) or "billing" (Gemini) → `quota`;
    **never check wording on a 2xx** (a transcript may say "credit card");
  - 401 → `keyRejected`; Gemini also 403 (without billing wording) and 400 with `API_KEY_INVALID` → `keyRejected`;
  - 429 → `rateLimited`; other non-2xx → `http(code)`;
  - transport `timedOut` → `timeout`; other transport error → `network`; 2xx but unparseable → `badResponse`;
  - 2xx with empty text → `empty`.
  The key goes only into the header: never into a URL, body, error value or log.
  The real Gemini billing body (must map to `quota` on a 403): `{"error":{"code":403,"message":"There are issues with your billing account, please resolve / pay your outstanding balance for project: projects/1","status":"PERMISSION_DENIED"}}`.
- `UiMessage.swift`: `enum UiMessage { missingKey, keyRejected, quota, rateLimited, httpError, network, timeout, badResponse, noMicPermission, micBusy, noSpeech, tapToCopy }`.
- `AudioRecording.swift`: `protocol AudioRecording: AnyObject { func start() -> Bool; func stop() -> [Int16]; var level: Float { get }; var elapsed: TimeInterval { get }; var maxDuration: TimeInterval { get } }`.
- `ClipboardSink.swift`: `protocol ClipboardSink { func copy(_ text: String) }`.
- `DictationState.swift`: `enum DictationState: Equatable { idle, recording(level: Float), transcribing, inserting, message(UiMessage, provider: String?, httpCode: Int?) }`.
- `DictationController.swift`: `@MainActor final class`, injected: recorder, `(SttProvider) -> SttClient`, `ClipboardSink`, `clock: () -> TimeInterval`,
  `sleep: @Sendable (TimeInterval) async -> Void`, `language: () -> Language`, `provider: () -> SttProvider`,
  `onState: (DictationState) -> Void` **called on every state assignment** (this is how tests record the sequence).
  Methods: `start()`, `stop()`. Rules = Android's `DictationController`:
  < 0.3 s discarded without calling STT; the provider is read when recording starts; recorder `maxDuration` reached → behaves like `stop()`
  without the 0.3 s rule; failure → `message(...)` then `idle` after 4 s (1.5 s for `noSpeech`), using the injected `sleep`;
  `empty` → `noSpeech`; recorder refuses to start → `micBusy`; a second `start()` while busy is ignored; result goes to the clipboard sink
  (no leading-space logic: there is no cursor).

## Tests (`Tests/WhisperCoreTests/`, XCTest)
`WavEncoderTests`, `ElevenLabsSttClientTests`, `GeminiSttClientTests`, `DictationControllerTests`. Use fakes for transport, recorder,
client, clipboard. **Virtual time, no real sleeping:** the fake `sleep` stores the requested durations and suspends on a
continuation that the test resumes explicitly (so you can assert "still showing the message at 3.9 s, idle at 4.0 s").
Never call `Task.sleep` or wait on the wall clock in a test. Cover every row of the failure table for each client, the exact billing body above,
"no HTTP call when the key is missing", "no wording check on 200", the 0.3 s rule, the max-duration auto-stop (later `stop()` does nothing),
the provider read at start, and the full state sequence of the happy path.
Android made the same mistake twice: a test that never advances the clock and a test that reads a transient state after everything has run.
Trace each controller test once, step by step, in NOTES.md before you report.

## Reply with
File list, how you tested (ran `swift test` or not), and for each test file the ONE production line that, broken, makes it fail.
Doubts go to `ios/WhisperCore/QUESTIONS.md`.
