# NOTES — brief 01 (android skeleton)

Status: all deliverables from the brief are present. Nothing was built or run (no Gradle/SDK in this sandbox),
so everything below was checked by reading.

## What I did

### Build files
- `settings.gradle.kts`: `rootProject.name = "WhisperAndroid"`, `include(":app")`, `google()` + `mavenCentral()`
  in both `pluginManagement` and `dependencyResolutionManagement`. Used `FAIL_ON_PROJECT_REPOS` so repositories
  live only here.
- `build.gradle.kts`: only `alias(libs.plugins.*) apply false`. Versions are centralised in the version catalog.
- `gradle/libs.versions.toml`: exactly the versions from spec 2.1 — AGP 8.7.3, Kotlin 2.0.21, core-ktx 1.13.1,
  coroutines-android 1.8.1, junit 4.13.2, coroutines-test 1.8.1. No extra libraries.
- `app/build.gradle.kts`: namespace/applicationId `com.game.whisper`, compileSdk 35, minSdk 26, targetSdk 35,
  Java 17 source/target + `kotlinOptions.jvmTarget = "17"`, `buildFeatures { buildConfig = false }`.
  `testOptions { unitTests.isReturnDefaultValues = true }` so any accidental framework call in a JVM test
  returns a default instead of throwing `RuntimeException("not mocked")`.
- `gradle/wrapper/gradle-wrapper.properties`: `distributionUrl=https\://services.gradle.org/distributions/gradle-8.12-all.zip`.
  **No wrapper JAR/scripts** — the lead generates those.

### Manifest & resources
- `AndroidManifest.xml`: `RECORD_AUDIO` + `INTERNET`. `SettingsActivity` is the LAUNCHER activity (exported).
  `WhisperImeService` is exported with `android:permission="android.permission.BIND_INPUT_METHOD"`, an
  `android.view.InputMethod` intent filter and `android.view.im` meta-data pointing at `@xml/method`.
  **No `android:icon`** — see QUESTIONS #2 (no binary assets allowed here).
- `res/xml/method.xml`: `settingsActivity="com.game.whisper.SettingsActivity"`, one keyboard subtype.
- `res/layout/keyboard.xml`: status line, level bar (`ProgressBar` horizontal style), row 1 = globe / MIC /
  SPACE, row 2 = DEL / ENTER. All key labels come from strings.
- `res/layout/activity_settings.xml`: setup buttons, mic-permission button, key field with Save/Clear,
  model id, language spinner, and the disabled clean-up block with a "coming soon" note.
- `res/values/strings.xml` + `res/values-th/strings.xml`: same key set (verified by diff — identical names),
  every status-line text from spec 2.4/2.5 present in both languages. `res/values/colors.xml` holds the two
  colours the keyboard layout references (cream background / clay-dark text, matching the Mac/web palette).

### Kotlin (main)
`audio/` — `WavEncoder` (pure, 44-byte header, little-endian), `AudioRecorder` (interface: `start`, `stop`,
`level`, `elapsedMs`), `AndroidAudioRecorder` (`AudioRecord` 16 kHz/MONO/PCM16 on its own thread, 120 s cap,
RMS level normalised to 0..1, returns `false` when permission is missing or the device is busy).

`stt/` — `SttFailure` (sealed: `MissingKey`, `KeyRejected`, `Quota`, `RateLimited`, `Http(code)`, `Network`,
`BadResponse`), `SttResult` (`Text`/`Empty`/`Failure`) + `SttClient`, `HttpTransport` + `HttpResponse`,
`UrlConnectionTransport` (`HttpURLConnection`, reads `errorStream` for non-2xx, fixed-length streaming),
`ElevenLabsRequest` (builds bytes + headers together so the boundary is shared), `ElevenLabsSttClient`
(key → header only, never in messages/logs; timeouts 15/60 s), `TranscriptParser`.

`core/` — `Language`, `UiMessage`, `DictationState`, `CleanupClient`, `TextSink`, `Clock`, `DictationController`.

`settings/` — `SecretStore`, `KeystoreSecretStore` (AndroidKeyStore AES/GCM/NoPadding, 256-bit, alias
`whisper_secrets`, IV stored with ciphertext, Base64 in `whisper_secrets` SharedPreferences), `AppSettings`
(plain SharedPreferences for language / clean-up flag / model ids / clean-up endpoint).

`ime/` — `WhisperImeService` (inflates `keyboard.xml`, MIC held with an `OnTouchListener` on
ACTION_DOWN/UP/CANCEL, SPACE, BACKSPACE via `deleteSurroundingText(1,0)` with selection handling, ENTER via
`performEditorAction` then newline/sendKeyEvent per `EditorInfo`, globe via `switchToNextInputMethod(false)`
falling back to `showInputMethodPicker()`, status line rendering, mic permission check, state collected on the
main dispatcher, scope cancelled in `onDestroy`), `Imes` (is-our-IME-enabled helper).

`SettingsActivity` (root package, as the brief/manifest require).

### Why a hand-written JSON parser (`TranscriptParser`)
`org.json` is a stub in JVM unit tests — `new JSONObject(...)` throws `RuntimeException("Stub!")` under the
default `android.jar` mock, so the response mapping could not be unit-tested. Rather than switch
`isReturnDefaultValues` tricks (that only makes stubs return 0/null and cannot parse), I wrote a small
recursive-descent scanner that:
- finds the **top-level** member named `text` (nested `{"words":{"text":"x"}}` before it is skipped, not
  mistaken for the real one),
- decodes `\"`, `\\`, `\/`, `\b`, `\f`, `\n`, `\r`, `\t` and `\uXXXX` (so `\u0e2a` → `ส`),
- returns `null` on malformed input instead of throwing.
It only extracts what the API contract needs; it is not a general JSON library.

## Tests
`WavEncoderTest` — header fields (RIFF/WAVE/fmt size 16, PCM 1, mono 1, 16000, byte rate 32000, block align 2,
bits 16, `data`, data size), little-endian sample order, empty input, custom sample rate.

`TranscriptParserTest` — Thai, escaped quote/backslash/newline, `\u0e2a`, nested object before `text`, nested
array before `text`, missing `text`, non-string `text`, malformed input, empty string, whitespace.

`ElevenLabsSttClientTest` — endpoint, `xi-api-key`, timeouts, multipart body (model_id / tag_audio_events=false
/ `filename="audio.wav"` / `Content-Type: audio/wav`), audio bytes verbatim, `language_code` = `tha` for Thai,
`eng` for English, **absent** for Auto, blank model → default; missing/blank key → **zero HTTP calls**; trimmed
success text; empty → `Empty`; every failure row (401, 429, 500 → `Http(500)`, quota wording on 400, quota
wording on 429 → Quota, billing on 402 → Quota, IOException → Network, unparseable 2xx → BadResponse); the key
appears in no header other than `xi-api-key`.

`DictationControllerTest` — happy path (Recording → … → Idle, text inserted), leading-space rule (letter adds a
space; null / space / `.` do not), <300 ms discard with no STT call, STT failure → Message then Idle after 4 s,
`Http` code carried, Empty → NO_SPEECH then Idle after 1.5 s, clean-up returning null → raw text, clean-up
throwing → raw text, clean-up output used when present, field change while transcribing → nothing inserted +
`TAP_TO_PASTE` with pendingText, `onTapToPaste` inserts, mic unavailable → MIC_BUSY, permission missing →
NO_MIC_PERMISSION, chosen language reaches the STT client.

### One production line per test the lead can break to prove the test bites
- `WavEncoderTest`: `WavEncoder.kt` — `writeIntLe(out, 28, sampleRate * CHANNELS * BITS_PER_SAMPLE / 8)`
  (byte rate). Change it to `sampleRate` and `WavEncoderTest` fails on `assertEquals(32000, intLe(wav, 28))`.
- `TranscriptParserTest`: `TranscriptParser.kt` — the nested-skip branch `'{' -> skipContainer('{', '}')`.
  Delete that line and `nested object before text is skipped` starts returning `"fake"` instead of `"real"`.
- `ElevenLabsSttClientTest`: `ElevenLabsSttClient.kt` — `if (key.isNullOrEmpty()) { return
  SttResult.Failure(SttFailure.MissingKey) }`. Remove it and `missing key makes no http call` fails
  (`callCount` becomes 1). Alternatively `ElevenLabsRequest.kt` — `writeField(out, boundary,
  "tag_audio_events", "false")`.
- `DictationControllerTest`: `DictationController.kt` — `if (elapsed < MIN_RECORDING_MS || samples.isEmpty())`.
  Change `MIN_RECORDING_MS` from `300L` to `0L` and `recording under 300 ms is discarded` fails. For the
  field-change test, break `if (generation != fieldGeneration)` in `deliver()` and
  `field change while transcribing keeps text as pending` fails (text gets inserted).

## Checks I actually ran (no Gradle)
- Every `import` cross-checked for an unused/duplicate class (script over all `.kt` files) → none.
- Every `R.id.*` in Kotlin exists in a layout → none missing; every `R.string.*` exists in **both**
  `values` and `values-th` → none missing; EN/TH key sets are identical (diff empty).
- Every `@color/` and `@string/` reference in XML resolves to a defined resource.
- No `!!` in code (one was in a test, replaced), no `GlobalScope`, no `TODO`.

## What I am unsure about (also in QUESTIONS.md)
1. No launcher icon (would need a binary mipmap); manifest omits `android:icon`.
2. `method.xml` subtype locale `th_TH` — my choice, brief only asked for one keyboard subtype.
3. `onFieldChanged()` on *every* `onStartInput`/`onFinishInput` may drop a pending text for the same field in
   some apps (followed the brief literally).
4. The 120 s cap stops capture inside the recorder but does not auto-transcribe until the user releases;
   auto-transcribe would need a recorder callback not in the brief.
5. `httpCode` lives on `DictationState.Message` (an enum cannot carry per-value data).
6. `<Switch>` (platform) instead of `SwitchCompat` to avoid an AppCompat dependency.

## Left undone (out of scope / brief 2+)
- `CleanupClient` implementation and wiring clean-up into the IME (fields are disabled in Settings).
- Gradle wrapper JAR + `gradlew` (lead generates).
- Launcher/notification icon.
- Any build or test run, and any device/emulator check.
- Hotkey-free continuous mode, history, dictionary — not in v1.
