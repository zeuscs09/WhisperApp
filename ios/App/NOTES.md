# NOTES — brief 10 (iOS app: SwiftUI screens, recorder, Keychain, settings)

Status: written, **not built**. The lead runs `xcodegen` + `xcodebuild`; every import,
API and SwiftUI modifier below was checked by reading the SDK headers / module
interfaces in this sandbox (see "What I could check" at the end).

## Files (`ios/App/`)

| File | What it is |
|---|---|
| `Theme.swift` | Colour tokens as `Color(uiColor: UIColor { traits in … })` (light/dark at the Android values), key/ card corner radii, touch target, mic sizes. |
| `LevelHistory.swift` | Ring of the last N levels, oldest → newest (port of Android's `LevelHistory`). |
| `WaveformView.swift` | `Canvas` bars: 3 pt wide, 2 pt gap, 2 pt minimum, centred, right-aligned history, flat dotted line when empty. |
| `MessageText.swift` | The only place a `UiMessage` becomes a sentence (`String(localized:)` + `String(format:)`). |
| `AppSettings.swift` | `@Observable` (not `@MainActor`) `UserDefaults` wrapper: provider, language, per-provider model, `hasCopiedOnce`. |
| `KeychainSecretStore.swift` | `kSecClassGenericPassword`, service `com.game.whisper`, account = `provider.secretName`, `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, update-then-add. `SecretStoring` protocol + `#if DEBUG` `DevKeyFileStore` (`WHISPER_DEV_KEYS_DIR`). |
| `PasteboardSink.swift` | `ClipboardSink` → `UIPasteboard.general` and a callback that publishes `lastResult`. |
| `AudioEngineRecorder.swift` | `AVAudioSession` `.record` + `AVAudioEngine` tap → `AVAudioConverter` → 16 kHz mono `Int16` in memory; `OSAllocatedUnfairLock`; RMS/6000; `maxDuration` 120. |
| `FakeWavRecorder.swift` | DEBUG: `-fake-recorder <path>`, strips the 44-byte header, real clock for `elapsed`, moving fake level. |
| `AutoRun.swift` | DEBUG: `-autorun <seconds>`, start on appear, stop after N s. |
| `AppModel.swift` | `@MainActor @Observable`; owns the controller, wires everything, `toggleRecording()`, permission handling, key save/clear, `lastResult`. |
| `MainView.swift` | Gear (48 pt), 32 pt status row (waveform / spinner / message), 96 pt mic in a 112 pt ring, hint, permission banner, result card (Copy → "Copied ✓" for 1.5 s, Clear). |
| `SettingsView.swift` | `NavigationStack` sheet: provider segmented picker, key `SecureField` + Save/Clear + "Saved ✓", model field (placeholder = default), language picker, microphone row, version, Done. |
| `WhisperApp.swift` | `@main`, one `AppModel` for the whole app. |
| `ContentView.swift` | **deleted** (it only forwarded to a placeholder). |
| `Localizable.xcstrings` | String Catalog, English source + Thai, 50 keys — every literal in the code, checked to match by extracting the literals from the sources and diffing against the catalog keys. |

`ios/project.yml` was **not** changed: `ios/App` is picked up as a folder, so the new
files and the `.xcstrings` need no target edits.

## Decisions worth knowing

- **`isRecording`** is a stored `@ObservationIgnored` flag set in `onState`, not a
  computed property over `state`: a computed property inside an `@Observable` is never
  re-evaluated, so a button reading it would stay disabled after the first take.
- **`AppSettings` is not `@MainActor`.** The core takes its `language` / `provider` /
  model through plain closures; a `@MainActor` class would make those closures main
  actor-isolated and fail the core's `@Sendable` signatures. `UserDefaults` is
  thread-safe and only the UI touches the object.
- **`AudioEngineRecorder` is `@MainActor` as a whole.** `AVAudioSession`,
  `AVAudioEngine` and `AVAudioConverter` are main-actor types; storing them in a
  `nonisolated` class produced "main actor-isolated … referenced from a Sendable
  closure" warnings in the compiler check (errors in Swift 6 mode), and Apple's samples
  also create the engine on the main thread. The samples are copied into a `[Int16]`
  *before* `withLock`, because the closure is `@Sendable` and a raw pointer may not cross
  it.
- **`RecorderFormat` is a separate enum**, not `static let`s on the recorder: a `static`
  on a type that conforms to a `@MainActor` protocol is itself main-actor isolated,
  which the audio thread cannot read.
- **Permission.** `AVAudioApplication.shared.recordPermission` (`undetermined`,
  `denied`, `granted`) and `AVAudioApplication.requestRecordPermission { granted in … }`
  — the block runs on an arbitrary thread (the header says so), so the result is hopped
  to the main actor. When denied, `toggleRecording()` does **not** call
  `controller.start()`; the banner with `UIApplication.openSettingsURLString` is the
  whole UI.
- **Copy.** `PasteboardSink` always copies; the result card's Copy button copies again.
  There is no "read the pasteboard back" check.
- **Provider names in messages** come from the core's `provider` field (the provider
  that actually failed), never from the current settings.
- **`httpError`** is formatted as `"%@: error %lld"` with `String(format:)` +
  `Int64(code)`, matching the Android `%2$d` message.
- **`tapToCopy`** is never produced by the core (v1 always has a clipboard target); the
  enum is exhaustive, so the view maps it to "Result copied" and the catalog keeps the
  string.

### Audio tap and the main actor — the one thing I would double-check on device

The tap block is a plain (non-`@Sendable`) closure created on the main actor, so under
Swift 5 mode it may legally touch the `@MainActor` type — which is what the compiler
check accepted once the constants were moved out of the class. But the block *runs* on
the audio thread. What it touches is deliberately narrow: the file-private
`RecorderFormat` constants, the `OSAllocatedUnfairLock` (`withLock`), and the
`AVAudioPCMBuffer` it was handed. If the lead prefers belt-and-braces, the fix is to
move `consume(_:)` and `rmsLevel` onto a small `nonisolated` helper object (taking the
lock as a parameter) and have the tap call that — no isolation is crossed either way,
but the type system would then state it explicitly. Flagging rather than silently
shipping it.

## DEBUG hooks

- `-fake-recorder <path>` — swapped in by `AppModel.makeAudioRecorder()`; the file must
  be 16 kHz mono PCM16 (a `sox`-produced WAV works; anything else degrades to "no speech
  heard", never a crash).
- `-autorun <seconds>` — `MainView.onAppear` → `AutoRun.scheduleIfRequested`; waits
  0.5 s, starts, sleeps N s, stops only if a take is still open (the 120 s cap may have
  ended it).
- `WHISPER_DEV_KEYS_DIR` — `CompositeSecretStore(primary: Keychain, fallback: file)`:
  `stt_elevenlabs.key` / `stt_gemini.key`, trimmed; Keychain always wins; writes/clears
  still go to the Keychain.
- All three are inside `#if DEBUG`; release code paths never reference them.

## What I could (and could not) check

Checked by reading the SDK (`AVAudioApplication.h`, `AVAudioNode.h`, `AVAudioConverter.h`,
`AVAudioBuffer.h`, `AVAudioSession.h`, the `os.swiftmodule` interface for
`OSAllocatedUnfairLock`), and by **type-checking** every file against the iOS 18.0
simulator SDK: I compiled the app sources with macros stripped (`@Observable`, `@State`,
`@Bindable`, `@Environment`, `@ObservationIgnored` replaced by their written-out
equivalents), plus a stub `AppModel`, for the views. Everything type-checks; the only
remaining errors were the macro expansions themselves, which this sandbox cannot run
(`swift-plugin-server: sandbox_apply: Operation not permitted`) — not code errors.

Could not check: that it *builds inside the app target* (needs `xcodegen` +
`xcodebuild`), that the `.xcstrings` is accepted by Xcode's catalog compiler, that
anything looks right on screen, that the recorder actually captures audio, and that the
Keychain works on device. See `QUESTIONS.md` for the open questions.
