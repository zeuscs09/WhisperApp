# NOTES — brief 11 (iOS keyboard, Wispr-style)

Status: written, **not built, not run on a device**. The lead runs `xcodegen` + `xcodebuild`
and the iPad test. What I could and could not verify is at the end — read that part
before trusting anything else.

## The loop, in one paragraph

The keyboard cannot record (measured on the iPad Air, `docs/MOBILE-STATE.md`, 9 Dec:
`AVAudioRecorder.record()` = false, `AVAudioEngine.start()` = 2003329396). So the app
records. `whisper://record` opens the app once (the keyboard walks the responder chain
to `UIApplication` and calls `openURL:options:completionHandler:` through its IMP — the
old `openURL:` is a no-op). The app opens the mic, keeps the engine running
(`UIBackgroundModes: audio`) and serves a tiny JSON state on `127.0.0.1:48123`. The
keyboard (Full Access = network) polls it with `GET /state`, sends `GET /start`,
`/stop`, `/cancel` and `/ack?id=`, and types the transcript with `insertText`.

## Files

### App (`ios/App/`)

| File | What it is |
|---|---|
| `WarmRecorder.swift` | **new.** `AudioRecording` with a microphone that stays open. `openMic()` starts the engine (`.playAndRecord` + `.mixWithOthers`), the tap converts to 16 kHz mono continuously; `start()`/`stop()` are "since the last start"; `closeMic()` stops the engine and deactivates the session. Same converter/lock shape as `AudioEngineRecorder`, which now exposes its `rmsLevel` so both agree. |
| `KeyboardBridge.swift` | **new.** `NWListener` on `127.0.0.1:48123` with `NWParameters(tls:nil, tcp:)` and `requiredInterfaceType = .loopback`. Reads ≤ 512 bytes, routes with `BridgeHTTP`, answers plain HTTP/1.1 + `Connection: close`. Holds `BridgeResults` (the 60 s transcript memory). Callbacks `onAction`, `onAck`, `onRequest`, `snapshot`. |
| `KeyboardHost.swift` | **new.** `@MainActor`. Owns a `WarmRecorder` + its own `DictationController` (same clients/language/provider as the main screen), drives `/start`/`/stop`/`/cancel`, serves the `BridgeState` snapshot, closes the mic after `BridgeTiming.micIdleTimeout` (5 min, timer **and** every request re-checks it — timers are throttled in the background). `/start` during `transcribing` sets `wantsContinuation`, so the next take begins when the transcript lands (the core ignores a plain second tap). |
| `StoredTextSink.swift` | **new.** The keyboard flow's `ClipboardSink`: stores the transcript (never touches `UIPasteboard`) and hands it to the bridge. |
| `KeyboardURL.swift` | **new.** `whisper://record` / `whisper://stop` parsing, pure. |
| `KeyboardHostView.swift` | **new.** The calm screen: "Whisper keyboard is ready. / Swipe back to your app." (EN/TH), or a calm "could not open the microphone" with the settings hint. "Back to Whisper" leaves it; the mic stays warm. |
| `KeyboardHostDebugView.swift` | **new (DEBUG).** `-keyboard-host`: one focused `TextField` (replaces `-keyboard-spike`) and the `-mic-probe` control is deleted. |
| `AppModel.swift` | builds the `KeyboardBridge` + `KeyboardHost` in `init`, starts the bridge, `handleKeyboardURL(_:)`, `dismissKeyboardReadyScreen()`, publishes `keyboardReadyScreen`. `toggleRecording()` now calls `keyboard.suspend()` and `bridge.clearResult()` before the main-screen take (one engine may own the input). |
| `WhisperApp.swift` | shows `KeyboardHostView` while `keyboardReadyScreen`, `-keyboard-host` in DEBUG; `.onOpenURL` → `handleKeyboardURL`. The `SpikeSession.shared.start()` call is gone. |
| `SettingsView.swift` | "Keyboard" card: the three setup steps + "microphone closes after N minutes" (N = `BridgeTiming.micIdleTimeout / 60`). |
| `AudioEngineRecorder.swift` | one line: `rmsLevel` became `nonisolated static` (no longer private) so `WarmRecorder` shares it. |
| `Localizable.xcstrings` | 20 new EN/TH keys (every new literal; checked by extracting the literals from `App/` and `Keyboard/` and diffing against the catalog). |
| `Info.plist` | URL scheme `whisperspike` → `whisper`. |
| deleted | `SpikeSession.swift`, `KeyboardSpikeView.swift`, `Shared/SpikeShared.swift` (folder `Shared/` removed too). |

### Keyboard (`ios/Keyboard/`, renamed from `KeyboardSpike/`)

| File | What it is |
|---|---|
| `KeyboardViewController.swift` | the whole keyboard: status row, 88 pt mic, bottom row (globe 56 pt, space flexible, backspace 56 pt with 400 ms/60 ms repeat, return 56 pt), 8 pt gaps/margins, height constraint 264 pt, 0.5 s poll while visible, 1.5 s request timeout, the live-fetch-then-bounce tap, `insertText` once per id + `/ack`, `documentContextBeforeInput` leading space, `advanceToNextInputMode`, `openHostApp` (responder-chain IMP), all text EN/TH via `String(localized:)`. |
| `BridgeClient.swift` | URLSession (ephemeral, no cache, 1.5 s) → `BridgeState` or `noAnswer`. |
| `MicButton.swift` | 88 pt disc + ring (`1 + 0.15 * level`), spinner, small ×. |
| `KeyButton.swift` | key with pressed colour and haptic. |
| `StatusView.swift` | one text line, spinner, `m:ss` while recording. |
| `KeyboardTheme.swift` | the **Android** colour tokens (`surface/key/key_pressed/on_key/primary/on_primary/recording/error_text/hint_text`, light + dark) as dynamic `UIColor`s, plus the metrics above. |
| `Info.plist` | regenerated from `project.yml` (XcodeGen rewrote it in its canonical shape; that is the file the next run expects). |

### WhisperCore (`ios/WhisperCore`)

| File | What it is |
|---|---|
| `KeyboardBridgeProtocol.swift` | **new.** `BridgeState` (+ `Phase`), `BridgeResult`, JSON encode/decode by hand (`v`, `heartbeat`, `phase`, `level`, `seconds`, `result{id,text}`, `message`, `micOpenFor`; explicit `null`s), `BridgeTiming` (poll 0.5, timeout 1.5, stale 3, result 60, mic idle 300, start-answer 1.0, message 4.0, heartbeat 1.0). |
| `KeyboardUiState.swift` | **new.** `KeyboardUiState` (idle/opening/recording/transcribing/result/message/noAccess), `KeyboardDisplay` (inserted ids + the served message), `KeyboardInputs`, `KeyboardRules` (stale threshold, message lifetime, leading-space flag — data, so the lead can flip one), and the pure `KeyboardReducer` (`uiState`, `isStale`, `markingInserted`, `markingMessage`, `pruning`, `textToInsert`). |
| `KeyboardBridgeServer.swift` | **new.** `BridgeHTTP` (port 48123, request cap, `route`, `query`, `response`, `requestLine`) and `BridgeResults` (publish / pending with the 60 s lifetime / acknowledge by id / clear). |
| `Tests/WhisperCoreTests/KeyboardUiStateTests.swift` | **new.** 26 tests: every state, priority, Full Access, stale boundary, message lifetime, inserted-once (including a *non-empty* id set), leading space, wire shape, version and garbage. No sleeps. |
| `Tests/WhisperCoreTests/KeyboardBridgeServerTests.swift` | **new.** 12 tests: routes, exact paths, GET only, bad `/ack`, request-line truncation, response headers, 60 s expiry, ack by id, empty transcript, round trip. |

Nothing else in `WhisperCore` changed. `Package.swift` unchanged.

## `project.yml` — the exact changes

1. App sources: `sources: [App, Shared]` → `sources: [App]` (`Shared/` deleted).
2. App `info.properties`: `CFBundleURLSchemes: [whisperspike]` → `[whisper]`
   (and the matching `App/Info.plist` was edited by hand to the same value — XcodeGen
   does not rewrite an existing `path:` plist, it only adds missing keys).
3. Keyboard target:
   - `sources: [KeyboardSpike, Shared]` → `sources: [Keyboard]`
   - `info.path: KeyboardSpike/Info.plist` → `Keyboard/Info.plist`
   - everything else (`NSExtension…`, `PrimaryLanguage: en-US`, `RequestsOpenAccess`,
     `NSAllowsLocalNetworking`) unchanged; the `UIBackgroundModes: [audio]` on the app
     is unchanged (it was already there from the spike).
4. Comments added around the scheme and the loopback exception (no behaviour).

## The bridge channel — the limit, stated plainly

*Any app on the device can reach `127.0.0.1:48123`* while Whisper runs: the listener is
loopback-only but not authenticated (a free Apple ID cannot get an App Group, so there is
no shared secret either). What such a client can do: read the state (phase, seconds,
level, a transcript while it waits, an already-localised message), start/stop/cancel a
take, and ack a result. **No API key, no audio, no settings, and nothing else is ever on
this channel** — that is why the payload is a closed struct with a hand-written encoder,
not a `Codable` passthrough of the app's model. Nothing here is typed into a field without
the keyboard seeing a result first, so a rogue app's main gain is "worst case a take you
did not ask for". With a paid Apple ID, **v2.1 must move to an App Group**
(`UserDefaults(suiteName:)` or a shared file, both with a key), and this server should be
deleted, not hidden. `docs/MOBILE-STATE.md` should say so when that happens.

## Traps found while writing this (worth knowing before the device test)

- **`JSONSerialization` drops `nil` values — it does not write `null`.** The first
  encoder used `object["result"] = nil` "to get `null`"; the key simply vanished and the
  keyboard's decoder saw a shape it did not expect. Now `NSNull()` for both absent keys.
- **Swift `Character` is a grapheme cluster: `"\r\n"` is ONE Character** and equals
  neither `"\r"` nor `"\n"` (`"a\r\n".split(separator: "\n")` returns one piece). The
  request-line parser loops over `unicodeScalars` instead; the test that compares the
  first line of a CRLF request caught it.
- **An optional `message` next to `KeyboardUiState.message(…)` makes `XCTAssertEqual`
  silently compare two `nil`s** (it resolved to the `String?` overload and passed). The
  display's field is called `note` for that reason; do not rename it back.
- `UIActivityIndicatorView.Style` has `medium`/`large` — **no `.small`** (the SDK header
  is the authority; `.small` fails to compile).

## Mutation table — `KeyboardUiState`, `BridgeHTTP`, `BridgeResults`

Run by me in the sandbox against a real XCTest bundle (see `TESTING.md`): 27/27 broken
lines are caught. "Killed by" = the test(s) that failed.

| Broken line | Killed by |
|---|---|
| `KeyboardReducer.isStale` → `false` | `testAFreshMessageFromADeadAppDoesNotShow`, `testAHeartbeatOlderThanThreeSecondsIsNotWarm`, `testAStaleStateHidesAResultToo`, `testTheStaleThresholdIsARuleNotALiteral` |
| `guard inputs.hasFullAccess else { return .noAccess }` → `|| true` | `testNoFullAccessBeatsEverythingElse` |
| result condition → `true` | `testAResultShowsUntilItIsMarkedInserted`, `testAResultThatIsAlreadyInsertedShowsThePhaseNotIdle`, `testAnInsertedResultFallsBackToThePhase`, `testAnOldResultOfASecondTakeStaysInserted` |
| `insertedIds.insert` → `insertedIds = [id]` | `testAnOldResultOfASecondTakeStaysInserted` |
| `markingMessage` lifetime → `40` | `testAMessageIsDroppedAfterFourSeconds` |
| message `>` → `>=` | `testAMessageIsDroppedAfterFourSeconds` |
| stale `>` → `>=` | `testAHeartbeatOlderThanThreeSecondsIsNotWarm` (boundary state is *recording*, not idle) |
| stale reads `BridgeTiming` instead of `rules` | `testTheStaleThresholdIsARuleNotALiteral` |
| leading-space whitespace test → always true | `testLeadingSpaceOnlyAfterAWord` |
| `return " " + text` → `return text` | `testLeadingSpaceOnlyAfterAWord` |
| `spaceAfterWord` ignored | `testTheLeadingSpaceIsARule` |
| version check → `version > 0` | `testAFutureVersionIsRejectedByTheVersionCheckOnly`, `testGarbageIsNoAnswer` |
| empty-result check removed | `testAnEmptyResultIsNotShown` |
| result branch removed | `testAResultBeatsThePhaseThatCarriesIt`, `testAResultShowsUntilItIsMarkedInserted`, `testAnOldResultOfASecondTakeStaysInserted` |
| `NSNull()` → `nil` for `result` | `testTheWireShapeIsTheOneInTheBrief` |
| `"micOpenFor"` → `"micOpen"` | `testRoundTripKeepsEveryField`, `testTheServedStateRoundTripsThroughTheKeyboardDecoder`, `testTheWireShapeIsTheOneInTheBrief` |
| message branch removed | `testAMessageIsDroppedAfterFourSeconds`, `testAnAppMessageWinsOverTheIdleThatProducedIt` |
| level/seconds clamp removed | `testRecordingCarriesSecondsAndLevel` |
| `route`: path not split from the query | `testAckCarriesTheId`, `testAckWithoutIdIsBadRequest` |
| `route`: empty `id=` accepted | `testAckWithoutIdIsBadRequest` |
| `route`: method check removed | `testOnlyExactPathsAndGet` |
| `BridgeResults.pending`: 60 s bound removed | `testAResultExpiresAfterSixtySeconds` |
| `acknowledge` ignores the id | `testAnUnknownAckDoesNotClearANewerResult` |
| `Content-Length` header dropped | `testTheResponseIsPlainHTTPWithClose` |
| `requestLine`: newline truncation removed | `testTheFirstLineIsWhatIsRouted` |
| `publish` accepts whitespace-only text | `testAWhitespaceOnlyTranscriptIsNotPublished` |

## What I could not verify (no build, no device)

- **Nothing has been built or run.** `xcodegen --spec project.yml` parses and generates
  (I ran it into `.build/xcgen`, never into the repo's `Whisper.xcodeproj`). Every
  target was **type-checked** against the iOS 18.0 simulator SDK: `WhisperCore`,
  `Keyboard/*`, and the app with the SwiftUI/Observation macros replaced by stand-ins
  (the macro plugin cannot run in this sandbox — same limitation as brief 10).
- The tests could not be run with `swift test` (sandbox blocks SPM), so I built a
  real XCTest bundle with `swiftc` + `xcrun xctest` instead — 37 keyboard tests, 0
  failures. `TESTING.md` has the exact commands. **Please still run `swift test`**: it
  is the authority.
- **Not verified on the iPad:** that the generated `Keyboard/Info.plist` is accepted as
  is; that `requiredInterfaceType = .loopback` still lets the keyboard's Full-Access
  `URLSession` reach `127.0.0.1` (it did for the spike's `NWListener(using: .tcp)`; if
  it does not, drop the line — the server is still not routable); that the app stays
  alive with the **warm** engine the way it did with the spike's recording engine; that
  `UIBackgroundModes: audio` plus an idle-but-open engine is not rejected by review
  (free Apple ID, so no review); that `advanceToNextInputMode()` behaves in the globe
  slot on iPadOS 27; that the 264 pt height looks right in portrait and landscape on
  the iPad; Thai dictation in LINE/Notes; 5 and 10 minute idles.
- **Timing assumptions:** after the bounce the keyboard may be recreated
  (`viewDidLoad` again) rather than only re-appearing; both paths start polling, and the
  first live answer shows "Ready, tap the mic". If the app takes longer than the first
  poll to open the mic, the row stays on "Opening Whisper…" until an answer arrives
  (it does not bounce again by itself).
- **Two `DictationController`s** now exist (main screen and keyboard host), each with
  its own `WarmRecorder`/`AudioEngineRecorder`. `AppModel.toggleRecording()` suspends the
  warm one first, so only one engine owns the input at a time. If the owner taps the
  mic on the main screen *while* the keyboard host is transcribing, the host's take is
  discarded (its `closeMic()` calls `controller.stop()`), which is intended but has not
  been seen on a device.
- The **transcribing spinner colour** uses `primary` on the `surface` row; contrast in
  dark mode is the token's, not chosen.
- Haptics: `UIImpactFeedbackGenerator(.light)` on touch-down for keys and on the mic;
  device-dependent, not heard/checked.

## If something misbehaves on the device, check in this order

1. Keyboard not sending anything → Full Access off (the row says so) or the app not
   running (row stays "Opening Whisper…" after a tap; `log stream --predicate
   'subsystem == "com.game.whisper"'` shows the bridge's listen/refused lines).
2. Tap bounces every time though the app is open → the app closed the mic (5 min) or
   was suspended: the heartbeat in `/state` is the lower bound. `curl` from Safari:
   `http://127.0.0.1:48123/state` (same Wi-Fi-independent loopback; Safari needs the
   app foregrounded to see a live heartbeat).
3. Text typed twice → the `/ack` did not arrive; the keyboard remembers ids in
   `KeyboardDisplay.insertedIds`, so a repeat means a *new* id (a second result).
4. Nothing types → `textDocumentProxy` is nil in secure fields (by design) and the
   key row still works.
