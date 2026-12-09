# Brief 11 — iOS keyboard (Wispr-style) on top of the proven spike (for whisper-pi)

Owner (9 Dec): pasting by hand is not usable; a keyboard that types the transcript is. The lead proved the whole loop on the
owner's real iPad Air (iPadOS 27.2.1, free Apple ID) with throwaway code. Read these first (they WORK, reuse the mechanisms):
- `ios/KeyboardSpike/KeyboardViewController.swift` (open the app from a keyboard, poll, `insertText`)
- `ios/App/SpikeSession.swift` + `ios/Shared/SpikeShared.swift` (warm mic in the background, tiny HTTP server on 127.0.0.1)
- `docs/MOBILE-STATE.md` section "9 Dec" (what was proven and what failed), `docs/MOBILE-SPEC-IOS.md`.
Write only under `ios/` (not `ios/WhisperCore` unless a pure piece truly belongs there: say so). You cannot build: the lead runs
`xcodegen` + `xcodebuild` and the device test. Check every API name by reading. iOS 18 target, Swift 5 mode, no packages, no `!`/`try!`.

## Facts the lead measured (do not re-discover)
- A keyboard extension **cannot record** (AVAudioRecorder.record() = false, AVAudioEngine start fails 2003329396). Only the app can.
- The keyboard opens the app by walking the responder chain to the `UIApplication` object and calling
  `openURL:options:completionHandler:` through its IMP (see `openHostApp`). The old `openURL:` does nothing. URL scheme `whisperspike://record`
  (rename to `whisper://record`; add it to the app's `CFBundleURLTypes` in `project.yml`).
- With `UIBackgroundModes: audio` and an open `AVAudioEngine` input tap the app **keeps running in the background** (82 s+ seen, mic
  indicator dot shown). While it is warm the keyboard needs no bounce.
- A free Apple ID cannot use **App Groups** (profile mismatch). So the app serves a state on `127.0.0.1:48123` (NWListener) and the keyboard
  (Full Access = network) polls it. `NSAllowsLocalNetworking` is already in the keyboard's Info.plist.
- `PrimaryLanguage` must stay `en-US` (th-TH hides the keyboard in the globe menu). Keyboard height is set by a height constraint.
- Keychain works in the app; the keyboard never needs a key (the app transcribes).

## Build this
### 1. App: warm session + bridge (`ios/App/`)
- `WarmRecorder: AudioRecording` (reuse the conversion code in `AudioEngineRecorder`): after `openMic()` the engine runs continuously;
  `start()` clears a buffer and begins collecting, `stop()` returns the 16 kHz mono PCM16 samples collected since `start()`; `level` from the tap.
  `closeMic()` stops the engine and deactivates the session. Idle auto-close after **5 minutes** with no take (constant, easy to change).
- `KeyboardBridge` (`@MainActor`, owned by `AppModel`): drives the existing `DictationController` (WhisperCore) with `WarmRecorder` and a
  `ClipboardSink` that stores the transcript for the keyboard (it must NOT touch the pasteboard in this mode). Reuse the same STT
  clients, language, provider and error mapping as the main screen.
- HTTP on `127.0.0.1:48123`, loopback only (`requiredInterfaceType = .loopback` or check the remote endpoint), plain HTTP/1.1 text, `Connection: close`:
  - `GET /state` → JSON `{ "v":1, "heartbeat": <unix>, "phase": "idle|recording|transcribing", "level": 0…1, "seconds": n,
    "result": {"id":"<uuid>","text":"…"} | null, "message": "<already localised text or null>", "micOpenFor": n }`
  - `GET /start`, `GET /stop`, `GET /cancel` → perform the action, reply with the same JSON.
  - `GET /ack?id=<uuid>` → clears that result. A result must stay available until acked or 60 s, so a late poll does not lose it.
  - Unknown path → 404. Never put an API key, or anything but the above, on this channel. State this limit in `NOTES.md`: any app on the
    device can reach loopback, so v2.1 with a paid account must move to an App Group; document it, do not hide it.
- `onOpenURL` for `whisper://record` → `openMic()` (permission request if needed, same flow as the main screen) and show a calm screen
  "Whisper keyboard is ready. Swipe back to your app." (EN/TH). `whisper://stop` closes the mic.
- The main screen keeps working exactly as today (clipboard). Remove `SpikeSession`, `SpikeShared`, `KeyboardSpikeView` only after the
  new code replaces them; keep a DEBUG `-keyboard-host` launch argument that shows one focused `TextField` (to test the keyboard) and
  delete `-mic-probe`.
- Settings: a short card "Keyboard" with the 3 setup steps (add keyboard, Allow Full Access, open the app once) and the idle timeout text.

### 2. Keyboard (`ios/KeyboardSpike/` → rename dir to `ios/Keyboard/`, update `project.yml`)
UIKit, `UIInputViewController`. Colours = Android tokens (surface/key/primary/recording/on_key, light + dark via dynamic colours).
- Layout (height ≈ 216 pt portrait, iPad wider): status row (text), big round mic button (88 pt) centred, bottom row of keys 48 pt high,
  equal 8 pt gaps: globe (`handleInputModeList`, `needsInputModeSwitchKey`), space, backspace (hold repeats 400 ms then 60 ms), return.
- States (all text EN/TH, system language):
  - **idle**: mic tap → `GET /start`. If the app does not answer within 1 s (live fetch, never a stale poll): show "Opening Whisper…",
    call `openHostApp(whisper://record)`; when the keyboard becomes visible again and `/state` answers, show "Ready, tap the mic".
    Do NOT start recording by itself after the bounce (the user is mid-switch).
  - **recording**: mic turns `recording` colour, ring follows `level`, status shows seconds; tap again → `GET /stop`. Cancel (small ×) → `/cancel`.
  - **transcribing**: spinner + "Transcribing…"; keys disabled except globe.
  - **result**: `insertText(result.text)`, then `GET /ack?id=`; insert each id once (remember the last inserted id).
  - **message** (error from app, already localised): shown in the status row in `error_text` colour for 4 s.
  - **no Full Access** (`hasFullAccess == false`): the status row says how to enable it (Settings → General → Keyboard → Keyboards → Whisper → Allow Full Access); mic disabled.
- Poll `/state` every 0.5 s only while the keyboard is visible (`viewWillAppear`/`viewDidDisappear`), 1.5 s request timeout.
- Insert text with a leading space only if the character before the cursor is not whitespace/start (use `documentContextBeforeInput`).
- Haptics on key press (`UIImpactFeedbackGenerator`), no sounds.

### 3. Pure logic + tests (`ios/WhisperCore`, you may add files here for this brief only)
- `KeyboardBridgeProtocol.swift`: the JSON model (`BridgeState`, `BridgeResult`), encode/decode, and a pure reducer
  `KeyboardUiState` ← (`BridgeState?`, `hasFullAccess`, `now`) deciding idle/opening/recording/transcribing/result/message/noAccess.
  Swift Testing/XCTest in `WhisperCoreTests`: every transition above, the "insert each id once" rule, stale heartbeat (> 3 s = app not warm),
  `/ack` removing the result, 60 s result expiry. Name the production line each test catches in `NOTES.md` (mutation check by the lead).
- No wall-clock sleeps in tests.

## The lead will do
`xcodegen`, build for the iPad, test on the real device: first bounce, warm taps, Thai dictation in LINE/Notes, 5 and 10 minute idle,
no-Full-Access message, light/dark. Plus mutation checks on `KeyboardUiState`.

## Reply with
Changed and new files, the exact `project.yml` changes (URL scheme, background mode, dir rename), what you could not verify without building,
and anything in `ios/WhisperCore` you touched.
