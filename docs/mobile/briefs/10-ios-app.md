# Brief 10 — iOS app: SwiftUI screens, recorder, Keychain, settings (for whisper-pi)

Read first: `docs/MOBILE-SPEC-IOS.md`, and `ios/WhisperCore/Sources/WhisperCore/*.swift` (the finished core: you only *use* it).
Write only under `ios/App/` (and `ios/project.yml` if you truly must, and say why). **Do not edit `ios/WhisperCore`.** If the core
is missing something, write it in `ios/App/QUESTIONS.md` and work around it in the app.
You cannot build. The lead runs `xcodegen` + `xcodebuild`, so check every import, API name and SwiftUI modifier by reading.
iOS 18 target, Swift 5 language mode, SwiftUI + Observation (`@Observable`), no third-party packages. No `!`, `try!`, `fatalError`.
The project is generated from `ios/project.yml` (every file under `ios/App/` is picked up automatically, `.xcstrings` included).
Visual reference: the Android keyboard and Settings (`docs/mobile/owner-screenshot-20261130-1226-idle.jpg`): same colours, same tone.

## Files (`ios/App/`)
1. `Theme.swift`: colour tokens as `Color`s that follow light/dark (UIColor dynamic provider): surface #F4F2EA/#1C1A17, key #E7E1D4/#2F2C27,
   onKey #2B2520/#EDE8DD, primary #CD6F4D/#E08A68, onPrimary #FFFFFF/#1C1A17, recording #B4512F/#F0A07F, errorText #A3341B/#FFB4A1,
   hint #6B625A/#A89F94. Corner radius 14 for keys, 16 for cards.
2. `AudioEngineRecorder.swift`: `final class AudioEngineRecorder: AudioRecording` (`@MainActor`). `AVAudioSession` category `.record`
   (`.measurement` mode off, default), `AVAudioEngine` input tap → `AVAudioConverter` to 16 kHz mono Float → append as `Int16` in memory.
   `start()` returns false if the session or engine fails to start. `stop()` removes the tap, stops the engine, deactivates the session and
   returns the samples. `level` = RMS/6000 clamped to 0…1 (same as Android). `elapsed`, `maxDuration = 120`. Tap callbacks run on an audio
   thread: guard the shared buffers with a lock (use `OSAllocatedUnfairLock` or an actor-free `NSLock` with `withLock`: not bare `lock()/unlock()` in async code).
3. `KeychainSecretStore.swift`: `struct KeychainSecretStore` with `get(_ name: String) -> String?`, `set(_:value:) -> Bool`, `clear(_:)`
   (`kSecClassGenericPassword`, service `com.game.whisper`, account = name, `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`; update if the item exists).
   The key value must never be printed or logged.
4. `AppSettings.swift`: `UserDefaults`-backed: `provider: SttProvider` (default `.defaultProvider`), `language: Language`, `model(for:)`/`setModel`
   (empty means `provider.defaultModel`).
5. `PasteboardSink.swift`: `ClipboardSink` that copies to `UIPasteboard.general` AND publishes `lastResult` (so the screen can show it).
6. `AppModel.swift`: `@MainActor @Observable final class AppModel` holding the `DictationController`, `state: DictationState`, `lastResult: String?`, the settings and
   the secret store. Wiring: `stt: { provider in provider == .elevenLabs ? ElevenLabsSttClient(transport: URLSessionTransport(), key: {...Keychain...}, model: {...}) : GeminiSttClient(...) }`,
   `clock: { ProcessInfo.processInfo.systemUptime }`, `sleep: { seconds in try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }`,
   `onState: { self.state = $0 }`. Methods: `toggleRecording()` (tap to start, tap to stop), `requestMicPermissionIfNeeded()` with
   `AVAudioApplication.requestRecordPermission` / `AVAudioApplication.shared.recordPermission`. When permission is denied, show a banner
   "Allow microphone in Settings" with a button that opens `UIApplication.openSettingsURLString`. Do not call `controller.start()` then.
7. `MessageText.swift`: maps `DictationState` / `UiMessage` (+ provider name + http code) to localised strings (`String(localized:)`).
8. `MainView.swift`: top: gear button (48×48 pt target) to Settings; status row (32 pt): waveform while recording, spinner + "Transcribing…" while transcribing,
   message text (errorText colour, tappable messages `missingKey`/`keyRejected` open Settings) otherwise. Centre: 96 pt mic button (primary fill, white mic SF Symbol;
   recording colour + scale 1.04 while recording; a level ring behind it scaling `1.0 + 0.15 * level` inside a 112 pt frame so it never clips). Hint under it ("Tap to talk" / "Tap to stop").
   Below: a result card (16 radius, `key` colour) with the last text, a Copy button ("Copied ✓" for 1.5 s after) and Clear. Background `surface`. Everything supports Dynamic Type and Dark Mode.
   A small `WaveformView` (SwiftUI `Canvas`): full width, centred, bar 3 pt, gap 2 pt, bars follow the last N levels, flat dotted line when there is no history (same rules as Android brief 06).
9. `SettingsView.swift` (a sheet from `MainView`, `NavigationStack`, Done button): provider picker (ElevenLabs / Gemini), for the chosen provider a `SecureField` for the key with
   Save and Clear and a "Saved ✓" status (never show the key back), model text field (placeholder = default model), language picker (Auto (Thai + English) / ไทย / English), microphone status row.
10. `WhisperApp.swift` (replace the placeholder) and `ContentView.swift` (delete it or make it forward to `MainView`).
11. `Localizable.xcstrings` (String Catalog, English source + Thai) for every user-visible string. The Thai texts are the same as Android
    (`android/app/src/main/res/values-th/strings.xml`): reuse them. Provider-specific messages interpolate the provider name, e.g. "%@: key rejected".

## DEBUG-only test hooks (the lead needs them to test without a human voice)
Wrap in `#if DEBUG`:
- Launch argument `-fake-recorder <path>`: use `FakeWavRecorder` instead of `AudioEngineRecorder`. It reads a 16 kHz mono PCM16 WAV (strip the 44-byte header),
  reports `elapsed` from the real clock, returns the samples from `stop()`, and fakes a moving `level`.
- Launch argument `-autorun <seconds>`: when `MainView` appears, call `start()`, and after that many seconds `stop()`.
- Environment variable `WHISPER_DEV_KEYS_DIR`: if set, the secret store falls back to reading `<dir>/stt_elevenlabs.key` and `<dir>/stt_gemini.key`
  (file contents trimmed) when the Keychain has nothing. Never in release builds.
These must not change any release behaviour.

## Reply with
File list, anything you are unsure compiles (the 3 riskiest APIs), and what you could not check.
