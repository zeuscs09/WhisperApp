# NOTES — brief 09 (iOS `WhisperCore`)

Status: package complete, 59 tests written. `swift test` does **not** run in this
sandbox (`sandbox-exec: sandbox_apply: Operation not permitted`, SPM cannot compile
`Package.swift`) — see `TESTING.md`. Everything below was verified by compiling the
sources with `swiftc -typecheck` and by executing the test bodies against a stand-in
for the XCTest assertion macros (59 tests / 148 assertions / 0 failures).

## Files (`ios/WhisperCore/`)

Sources (all new except `WhisperCoreInfo.swift`):

| File | Notes |
|---|---|
| `Language.swift` | `auto/thai/english`, `elevenLabsCode` = nil/"tha"/"eng". |
| `SttProvider.swift` | `displayName`, `defaultModel` (`scribe_v2`, `gemini-3.5-flash`), `secretName` (`elevenlabs.apiKey`, `gemini.apiKey`), `defaultProvider`. |
| `SttFailure.swift` | `missingKey, keyRejected, quota, rateLimited, http(Int), network, timeout, badResponse`. |
| `SttResult.swift` | `text/empty/failure` + `protocol SttClient`. |
| `HTTPTransport.swift` | `HTTPResponse`, `TransportError { timedOut, network }` (maps `URLError.timedOut` only to `timedOut`), `HTTPTransport`, `URLSessionTransport`. |
| `WavEncoder.swift` | 44-byte RIFF header, little endian, mono PCM16. |
| `ElevenLabsSttClient.swift` | Multipart body + failure table; response via `JSONSerialization`. |
| `GeminiSttClient.swift` | `generateContent` request + failure table; parts joined. |
| `UiMessage.swift` | `UiMessage` and `DictationState` (both `Equatable`). |
| `AudioRecording.swift` | `AudioRecording` + `ClipboardSink` protocols (both `@MainActor`). |
| `DictationController.swift` | `@MainActor final class`, injected dependencies, `onState` on every assignment. |
| `WhisperCoreInfo.swift` | untouched. |

Tests (`Tests/WhisperCoreTests/`): `WavEncoderTests`, `ElevenLabsSttClientTests`,
`GeminiSttClientTests`, `DictationControllerTests`, plus `TestSupport.swift` (fake
transport + the real Gemini billing body).

`Package.swift` and the app target were not touched. No dependencies, Foundation only.
No `!`, no `try!`, no `fatalError`; `?? URL(...)` fallbacks only for URLs that are
compile-time constants.

## Design decisions worth knowing

- **Timeouts.** `URLRequest` has one `timeoutInterval`; it gets `max(connect, read)`
  (the read timeout, 60 s), and `URLError.timedOut` becomes `TransportError.timedOut`
  → `SttFailure.timeout`. `network` is everything else. This mirrors Android brief 08.
- **Key hygiene.** The key is read lazily per call, trimmed, and only ever placed in a
  header. A missing/blank key returns `.missingKey` with **no HTTP call**. No failure
  value carries the key.
- **Wording only on non-2xx.** `quota` is decided inside the non-2xx branch only; a 200
  transcript containing "credit card" / "billing" is returned as text.
- **Gemini 400** → `keyRejected` only when the body says `api_key_invalid`, else
  `http(400)`. 401/403 → `keyRejected` unless the body says "billing" (→ `quota`).
- **Controller.** `state` is exposed for UI/tests *and* every assignment is reported
  through `onState`. The 120 s cap is noticed by the level task (it polls every 60 ms
  and checks `elapsed >= maxDuration`), then stops/transcribes without the 0.3 s rule;
  a later `stop()` sees a non-`.recording` state and does nothing. Failures show a
  message with the provider name (`network` is the only one without) and clear after
  4 s (1.5 s for `noSpeech`) through the injected `sleep`.
- **Message-timer cancellation** uses a generation counter rather than
  `Task.isCancelled`: after `await sleep(...)` the `@MainActor` closure can resume on a
  different task, which made `Task.isCancelled` unreliable (see TESTING.md).
- `waitUntilIdle()` exists for tests to await the in-flight work; the app may ignore it.

## Controller test traces (each traced once before reporting)

Notation: `start()`/`stop()` are synchronous `@MainActor` calls; every `await` below is
a scheduler turn. `settle()` yields 8 turns. The transcription task and the status
timer task each need their own turn.

1. `testHappyPath…` — `start()` ⇒ `.recording(0)` (probe task launched). `clock += 1`,
   `stop()` ⇒ `.transcribing` (work task launched). `settle()` ⇒ work task runs the
   fake client (returns `.text("  สวัสดีครับ  ")` on first poll), trims, `.inserting`,
   copies, `.idle`. Assert: exact `[recording, transcribing, inserting, idle]`,
   clipboard `["สวัสดีครับ"]`, one client call with `.thai` and a `RIFF` wav, no timer
   armed. Trace checked twice: the transcription body runs only after the first yield
   (it is a task), so nothing is read before `settle()`.
2. `testProviderIsRead…` — `.gemini` at `start()`; `.elevenLabs` before `stop()`.
   Asserts the `provider()` closure ran once (`.gemini`) **and** the `stt(provider)`
   factory was called with `.gemini`. Mutation `stt(SttProvider.defaultProvider)`
   fails this test.
3. `testASecondStartWhileRecordingIsIgnored` — two `start()` calls, no suspension
   between them: `state` is still `.recording`, so the busy guard returns before
   `recorder.start()`; `startCalls == 1`, one STT call. (The level task sets
   `.recording(level: 0)` again on its first turn — same value, not an extra state.)
4. `testAShortTake…` — 0.29 s: `stop()` stops the recorder, discards, `.idle`; no STT
   call; states `[.recording(0), .idle]`.
5. `testATakeOfExactlyThreeHundred…` — 0.3 s is **not** `< 0.3`, so it transcribes.
6. `testAnEmptyRecording…` — `samples == []` is discarded even after 1 s.
7. `testRecorderRefusing…` — guard fails ⇒ `.message(.micBusy)`, timer task launched;
   after `settle()` the fake `sleep` has recorded `4.0` and is pending; `releaseAll()`
   + `settle(2)` ⇒ `.idle`.
8. `testReachingTheCap…` — after `start()` the level task's first turn (after one
   yield) sees `elapsed == maxDuration` ⇒ `finishRecording(false)` ⇒ stop + transcribe
   (`.text("long take")`) ⇒ `.idle`. A later `stop()`: state is `.idle`, guard returns;
   `stopCalls` stays 1 and the client is called once.
9. `testTheCapIgnoresTheMinimumDurationRule` — clock never moves (elapsed 0 < 0.3 s):
   only the cap can trigger the call, and it must.
10. `testTimeoutFailure…` — `.timeout` from gemini ⇒ `.message(.timeout, "Gemini")`;
    after `settle()` the fake recorded `4.0` and is pending; assert the message is
    still on screen; `releaseAll()` ⇒ generation matches ⇒ `.idle`. Assertion: state
    sequence `[recording, transcribing, message, idle]`; a `.network` mutation fails.
11. `testHTTPFailureCarriesTheStatusCode` — `http(503)` ⇒ `.httpError` + `httpCode 503`.
12. `testNetworkFailureDoesNotNameTheProvider` — `.network` with `provider == nil`.
13. `testNoSpeech…` — `.empty` ⇒ `.noSpeech`, timer `1.5`; released ⇒ `.idle`.
14. `testAWhitespaceOnlyTranscript…` — `.text("   ")` ⇒ `.noSpeech`, nothing copied.
15. `testStartingAgainWhileAMessageShows…` — first take fails (`.network`, timer armed
    for 4 s). `start()` cancels the timer (generation bumped). `releaseAll()` resumes
    the old timer, whose generation no longer matches ⇒ no `.idle`. Second dictation
    copies `"hi"` and ends `.idle`. (Without the generation bump this test fails.)

## Mutation table (16 breakages, each caught)

| Broken production line | Test that fails |
|---|---|
| `WavEncoder`: `byteRate = sampleRate * blockAlign` → `* 4` | `WavEncoderTests.testHeaderIsTheCanonicalFortyFourByteRiffHeader`, `testSampleRateIsParameterisable` |
| `WavEncoder`: `data` chunk size `UInt32(dataSize)` | `WavEncoderTests.testHeaderIsTheCanonicalFortyFourByteRiffHeader` |
| `ElevenLabs`: quota wording `contains("quota")` disabled | `testQuotaWordingOnNonSuccessMapsToQuota` |
| `ElevenLabs`: `case 401 → keyRejected` → `http(401)` | `test401MapsToKeyRejected` |
| `ElevenLabs`: `TransportError.timedOut → .timeout` → `.network` | both `testTimeoutMapsToTimeoutNotNetwork` |
| `ElevenLabs`: wording check hoisted out of the non-2xx branch | `testBillingWordingInASuccessfulTranscript…` (+4) |
| `Gemini`: `if lower.contains("billing")` → `if false` | `testTheRealBillingBodyOn403MapsToQuota` |
| `Gemini`: 400 `api_key_invalid` check removed | `test400WithInvalidApiKeyMapsToKeyRejected` |
| `Gemini`: parts joined → only the first part | `testMultiPartTextIsJoined` |
| `Gemini`: `trimmed.isEmpty ? .empty : …` → always `.text` | `testSilentTakeWithNoPartsIsEmpty` |
| Controller: 0.3 s rule applied to the cap too | `testReachingTheCap…`, `testTheCapIgnores…` |
| Controller: `case .timeout → .network` | `testTimeoutFailureNamesTheProvider…` |
| Controller: cap calls `finishRecording(applyMinimumDuration: true)` | `testReachingTheCap…`, `testTheCapIgnores…` |
| Controller: provider used at stop = `.defaultProvider` | `testProviderIsReadWhenRecordingStarts`, `testTimeoutFailure…` |
| Controller: `stt(provider)` → `stt(.defaultProvider)` | `testProviderIsReadWhenRecordingStarts` |
| Controller: language → `.auto` | `testHappyPathReportsTheFullStateSequence` |
| Controller: timer generation guard removed | `testStartingAgainWhileAMessageShowsCancelsItsTimer` |

One mutant was **equivalent** and is deliberately not "caught": guarding the wording
check with `response.code != 200` inside the already non-2xx branch cannot change
behaviour.

## One line per test file that, broken, makes it fail

- `WavEncoderTests` → `WavEncoder.encode`: `out.appendLE(UInt32(36 + dataSize))`
  (or the `byteRate` line).
- `ElevenLabsSttClientTests` → in `ElevenLabsSttClient.mapResponse`, the
  `if !(200..<300).contains(response.code)` guard (moving the wording check outside it
  turns a successful "pay with my credit card" into `quota`).
- `GeminiSttClientTests` → in `GeminiSttClient.mapResponse`,
  `if lower.contains("billing") { return .failure(.quota) }`.
- `DictationControllerTests` → in `DictationController.showFailure`,
  `case .timeout: showMessage(.timeout, provider: name)` (and the 0.3 s / cap pair).

## Doubts

See `QUESTIONS.md` (short list, nothing blocking).
