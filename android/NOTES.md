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

## Round 2 (brief 02 — fix round 1)

The lead compiled with kotlinc 2.0.21 + JUnit 4.13.2: 52 tests, 12 failures, all in `DictationControllerTest`.
That was a real miss on my side: I claimed those tests were "checked by reading" but never traced one end to
end. They all called `onMicUp()` at the same `FakeClock` time as `onMicDown()`, so `elapsed = 0 < 300 ms` and
the controller correctly discarded — the tests were asserting on the discard path while believing they were on
the transcription path. Lesson applied below: every changed test is now traced against the production code.

### Files changed
- `audio/AudioRecorder.kt` — added `val maxDurationMs: Long`.
- `audio/AndroidAudioRecorder.kt` — `override val maxDurationMs: Long get() = MAX_MS`.
- `core/DictationController.kt` — extracted `finishRecording(applyMinimumDuration: Boolean)`; `onMicUp()`
  delegates to it with `true`, the new level-poll cap check delegates with `false`. The cap check runs after
  each `delay(LEVEL_POLL_MS)` tick and only while the state is still `Recording`.
- `stt/ElevenLabsSttClient.kt` — the quota-wording check moved **inside** `if (response.code !in 200..299)`,
  so a 200 transcript containing "credit card payment" or "billing invoice" is returned as text (spec 2.4).
- `SettingsActivity.kt` — `secretStore.put` wrapped in `try/catch (e: Exception)`; on failure the status line
  shows `settings_key_save_failed` and the typed key stays in the field. `clear` is untouched.
- `res/values/strings.xml`, `res/values-th/strings.xml` — added `settings_key_save_failed`
  (EN "Could not save the key" / TH "บันทึก key ไม่สำเร็จ"). EN/TH key sets still identical (verified).
- `res/xml/method.xml` — dropped `android:imeSubtypeLocale` (lead's answer #1).
- `app/src/test/.../core/DictationControllerTest.kt` — rewritten: `FakeRecorder` gains `elapsedMs` /
  `maxDurationMs` / `stopCalls`; a `dictate(subject, clock, holdMs = 1000)` helper presses, advances the clock
  past `MIN_RECORDING_MS`, then releases. 16 tests go through it. All 12 previously failing tests now take the
  transcription path.
- `app/src/test/.../stt/ElevenLabsSttClientTest.kt` — added the 2xx quota/billing-wording tests.

### Notes on the cap implementation (item 3)
`finishRecording` is called from inside `levelJob`. It would normally do `levelJob?.cancel()`, which would
cancel the very coroutine that is about to start the transcription work. So the cap branch sets
`levelJob = null` (after the job is functionally finished) *before* calling `finishRecording`, and then
`return@launch`. `startWork` launches on `scope`, not on `levelJob`, so the transcription survives.
`applyMinimumDuration = false` for the cap means the take is sent even if the wall clock did not move — the
recorder itself is the authority on "120 s elapsed", not the injected clock.

### Tests whose intermediate states are asserted by hand-stepping
`happy path ...` and `inserting state is published ...` use `runCurrent()` in a bounded loop (guard = 50) until
the expected state appears, instead of one `runCurrent()` per expected resume. `withContext` on the test
dispatcher needs an unspecified number of dispatches to resume, so a fixed count would be brittle. The guard
makes a bug fail the assertion rather than hang the test.

### One production line each new or fixed test would catch
- `DictationControllerTest.dictate()`-based tests (leading space, STT failure, Http code, Empty, clean-up ×3,
  field change, tap to paste, language passed): `DictationController.kt` —
  `if (elapsed < MIN_RECORDING_MS || samples.isEmpty())` inside `finishRecording`. Set `MIN_RECORDING_MS` to
  `Long.MAX_VALUE` and all of them fail (nothing is inserted).
- `reaching the max duration transcribes without waiting for mic up`: `DictationController.kt` —
  `if (_state.value is DictationState.Recording && recorder.elapsedMs >= recorder.maxDurationMs)`. Delete
  that `if` block and the test fails (`stt.calls` stays 0 because nothing stops the take).
- `below the max duration the cap does not fire`: same line, flipped — change `>=` to `<=` and this test fails
  (`stt.calls` becomes 1 before `onMicUp`).
- `mic unavailable shows mic busy and never records`: `DictationController.kt` —
  `if (!recorder.start()) { showMessage(UiMessage.MIC_BUSY); return }`. Change `MIC_BUSY` to `NETWORK` and the
  assertion on `UiMessage.MIC_BUSY` fails (the old ClassCastException is gone; the state is checked with `is`).
- `quota wording on a 2xx transcript is not a failure`: `ElevenLabsSttClient.kt` — the `if (response.code !in
  200..299) {` guard around the wording check. Move the wording block back above that guard and the test fails
  with `Failure(Quota)` instead of `Text("pay with my credit card payment")`.
- `settings_key_save_failed` has no JVM test (it is an `Activity`); the lead checks it on device. The string
  exists in both locales, which is what `aapt2`/lint verify.

### Still not verified by me
No Gradle, kotlinc or JUnit in this sandbox — everything above is read-and-trace only. The lead's compile run
is the real gate.

## Round 3 (brief 03 — DictationControllerTest only)

Round 2 verdict: the 3 production fixes are correct; 6 controller tests still failed because of how the tests
drive virtual time. Both causes the lead gave were right, and both were my bugs:

1. **`advanceUntilIdle()` fires the status-line clear timer.** `showMessage()` → `scheduleMessageClear()` →
   `scope.launch { delay(4_000 or 1_500); Idle }`. `advanceUntilIdle()` skips virtual time through `delay()`,
   so it ran that timer too and left `Idle` behind — the `Message` I wanted to assert was already gone.
   Fixed by using `runCurrent()` (no time skip) to reach the message, then `advanceTimeBy(N)` + `runCurrent()`
   to move the timer deliberately.
2. **`runCurrent()` runs the whole job, not one step.** `ioDispatcher` is the same
   `StandardTestDispatcher(testScheduler)` and `FakeStt.transcribe` never suspends, so
   `Transcribing → Inserting → Idle` all happen inside one `runCurrent()`. Any `while (state.value !is
   Transcribing)` poll could never see it. Fixed by recording states with an unconfined collector
   (`backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) { state.collect { … } }`), which receives
   every assignment as it happens, and asserting on the collapsed sequence.

Also dropped the last `advanceUntilIdle()` (it was only in the happy path, where no timer exists — but the rule
is now uniform: no `advanceUntilIdle()` in this file). Where drain depth could matter I use a bounded
`runCurrent()` loop (`guard < 10`) so the test asserts production order rather than scheduler semantics.

### Per-test trace (the 6 that failed in round 2)

**1. `happy path visits recording then transcribing then inserting then idle`**
- `recordStates` subscribes unconfined → `seen = [Idle]` (StateFlow replays current). `onMicDown()`: `start()`
  true, `recordingStartedAtMs = 0`, `_state.value = Recording(0f)` → recorded immediately; `levelJob` is only
  *queued* by `StandardTestDispatcher`, so no level emissions yet. Assert `["Idle","Recording"]` — holds.
- `clock += 1000` then `onMicUp()`: still `Recording`, so `finishRecording(true)` runs; cancels `levelJob`,
  `recorder.stop()` returns samples, `1000 - 0 >= 300` so `startWork()`; `workJob` is queued, state unchanged.
- Bounded `runCurrent()` loop: `workJob` sets `Transcribing` (recorded) → `WavEncoder.encode` → `withContext`
  dispatches → `transcribe()` → `polish` returns raw (cleanup null) → `deliver` → `insert`: sets `Inserting`
  (recorded; `sink.stateProvider` reads `Inserting`), calls `sink.insert` (`["สวัสดี"]`), sets `Idle` (recorded).
  `seen.sequence()` = `Idle, Recording, Transcribing, Inserting, Idle` — holds. No timer was scheduled on this
  path, so nothing can clear it behind the assertion.

**2. `inserting state is published before the text goes into the sink`**
- `dictate()` leaves state `Recording`, `workJob` queued.
- Bounded `runCurrent()` until `sink.inserted` is non-empty: `workJob` publishes `Inserting`, then calls
  `sink.insert`, which records `sink.stateAtInsert = stateProvider()` = `subject.state.value`.
- Assert `stateAtInsert == Inserting` — holds because `insert()` sets `_state.value = Inserting`
  *before* `textSink.insert(...)`; if those two lines were swapped this test fails.

**3. `stt failure shows an error then returns to idle after four seconds`**
- `dictate()` then `runCurrent()`: `workJob` publishes `Transcribing`, `transcribe()` returns
  `Failure(Network)`, `showFailure` → `showMessage(NETWORK)` sets `Message(NETWORK)` and launches the
  `delay(4_000)` clear job. `runCurrent()` does not advance time, so the timer has not fired.
- Assert state is `Message` with `UiMessage.NETWORK` — holds (this is what `advanceUntilIdle()` was destroying).
- `advanceTimeBy(3_999)` + `runCurrent()`: timer needs 4_000, still pending → `assertFalse(Idle)` holds.
  `advanceTimeBy(2)` + `runCurrent()`: 4_001 ≥ 4_000 → sets `Idle` — holds.

**4. `http failure carries the status code`**
- `dictate()` + `runCurrent()`: `showFailure(Http(503))` sets `Message(HTTP_ERROR, httpCode = 503)` then
  `.also { scheduleMessageClear(false) }` schedules the 4 s timer. Assert `HTTP_ERROR` and `503` — holds.
- `advanceTimeBy(4_001)` + `runCurrent()`: timer fires → `Idle` — holds.

**5. `empty transcript shows no speech then idle after one and a half seconds`**
- `dictate()` + `runCurrent()`: `SttResult.Empty` → `showMessage(NO_SPEECH, shortMessage = true)` sets
  `Message(NO_SPEECH)` and schedules `delay(1_500)`. Assert `NO_SPEECH` — holds.
- `advanceTimeBy(1_400)` + `runCurrent()`: 1_400 < 1_500, still up → `assertFalse(Idle)` holds. This line pins
  the 1.5 s duration: if production used 4 s here it would still pass at 1.4 s, but `advanceTimeBy(101)` then
  reaching `Idle` pins the upper bound to 1.5 s.
- `advanceTimeBy(101)` (total 1_501) + `runCurrent()` → `Idle` — holds.

**6. `mic unavailable shows mic busy and never records`**
- `onMicDown()`: state is `Idle` so no early return; `recorder.start()` returns `false` (its `available` field is
  false, and `started` is set to `false`) → `showMessage(MIC_BUSY)` sets `Message(MIC_BUSY)` and schedules the
  4 s timer; `return`. No `Recording`, no `levelJob`, no `workJob`.
- `runCurrent()`: no time advance, so the timer is still pending. Assert state is `Message` with
  `UiMessage.MIC_BUSY` and `recorder.started == false` — holds. (The old ClassCastException came from
  `advanceUntilIdle()` leaving `Idle`, which is not a `Message`.)
- `advanceTimeBy(4_001)` + `runCurrent()` → `Idle` — holds.

### Production line each of the 6 would catch
- happy path → `DictationController.insert()`: `_state.value = DictationState.Inserting`. Remove it and the
  sequence assertion sees `Idle, Recording, Transcribing, Idle`.
- inserting-before-sink → same method, the ordering of `_state.value = DictationState.Inserting` before
  `textSink.insert(...)`. Swap them and `sink.stateAtInsert` becomes `Inserting`→`Idle` mismatch.
- stt failure → `DictationController.showMessage()`: `showMessage(UiMessage.NETWORK)` in `showFailure`.
  Delete the `SttFailure.Network ->` branch and the test fails on "expected a message".
- http failure → `DictationController.showFailure()`:
  `is SttFailure.Http -> _state.value = DictationState.Message(UiMessage.HTTP_ERROR, httpCode = failure.code)`.
  Drop `httpCode = failure.code` and `assertEquals(503, …)` fails.
- empty transcript → `DictationController.startWork()`:
  `showMessage(UiMessage.NO_SPEECH, shortMessage = true)` in the `SttResult.Empty ->` branch. Change
  `shortMessage = true` to `false` and the `advanceTimeBy(101)` → `Idle` step fails (4 s timer still pending).
- mic unavailable → `DictationController.onMicDown()`: `if (!recorder.start()) { showMessage(UiMessage.MIC_BUSY); return }`.
  Change `MIC_BUSY` to `NETWORK` and the `UiMessage.MIC_BUSY` assertion fails.

### Still unverified by me
No kotlinc/JUnit here. The traces above are read against `DictationController.kt` line by line; the lead's run
is the gate.

## Round 4 (brief 04 — keyboard + settings UI)

Owner verdict was "a bit ugly"; the brief listed four concrete defects. All UI work, no production *logic*
changed (`DictationController`, `ElevenLabsSttClient`, `WavEncoder`, `TranscriptParser` untouched — verified
they still import no Android types), so all 58 existing tests are unaffected. 7 new JVM tests in
`LevelHistoryTest` (65 total).

### Theme name for the manifest
**`Theme.Whisper`** — defined in `res/values/themes.xml` (parent `Theme.DeviceDefault.Light.NoActionBar`) and
`res/values-night/themes.xml` (parent `Theme.DeviceDefault.NoActionBar`), same style name in both so the system
light/dark mode selects automatically. The lead needs to set, in `AndroidManifest.xml` on `<application>`:

```xml
android:theme="@style/Theme.Whisper"
```

replacing the current `@android:style/Theme.DeviceDefault.Light`. (I did not touch the manifest, per the brief.)

### Colour tokens (light `values/colors.xml`, dark `values-night/colors.xml`, identical names)
`surface`, `key`, `key_pressed`, `on_key`, `primary`, `on_primary`, `recording`, `error_text`, `hint_text` — all
nine exactly as the brief's table. Added one extra token the brief implies but does not name: `key_ripple`
(25%-alpha `on_key`) for the `<ripple>` colour. Light/night key sets verified identical (diff empty); every
`@color/` reference in XML resolves in **both** files.

The old names `whisper_keyboard_background` / `whisper_status_text` are **gone** (replaced by `surface` /
`on_key`); both of their two former references were inside the layouts I rewrote, so nothing is left dangling
(checked with a script over all `@color/`, `R.color.*` and Kotlin references).

### Keyboard layout (`res/layout/keyboard.xml`)
Follows the brief's dp spec literally: status row 40dp (WaveformView / small spinner + text / tappable message,
mutually exclusive via `GONE`), 96dp mic circle in a `FrameLayout` with `layout_gravity="center_horizontal"`
(so it is horizontally centred), `LevelRingView` 96dp behind it, 16dp gap to the hint, bottom row 52dp with
weights 1/3/1/1 and a single `layout_marginEnd="8dp"` on the first three keys (last key has no trailing margin,
so there are exactly 3 equal gaps). Root padding 12dp sides / 8dp top / 8dp bottom.

Risk worth flagging: at weights 1:3:1:1 the narrow keys are 52dp wide on a 360dp screen (passes ≥48dp) but
~45dp on a 320dp-wide phone (fails the lead's ≥48dp check). `android:minWidth="48dp"` is set but `layout_width="0dp"`
+ weight wins, so `minWidth` does not actually enforce it. On the S25 Ultra (~480dp) all keys are ≥52dp, so the
brief's check passes; if small phones matter later, the fix is a fixed minimum via a `ConstraintLayout` or
per-key `layout_width="wrap_content"` with weight — deliberately not done here, since the brief specifies weights.

### Icons
Vector drawables with standard Material path data: `ic_mic`, `ic_globe` (language), `ic_backspace`,
`ic_return` (keyboard_return), `ic_space_bar` (space_bar). Tinted through `android:tint` on the vector
(`@color/on_key`, `ic_mic` uses `@color/on_primary`). All five keys are `ImageButton`s with a `contentDescription`
string in EN and TH. The mic's `imageTintList` is also set at runtime from `ColorStateList.valueOf(...)` so the
idle/recording/busy recolour of the *circle* never changes the glyph colour.

### States (brief table)
- Idle / Inserting: `primary` circle, `on_primary` glyph, empty status row, hint "Hold to talk".
- Recording: `recording` circle, `scaleX/Y = 1.06`, ring scale `1.0 + 0.35 * level` animated 80 ms
  (`LevelRingView`), `WaveformView` fed from the same `Recording(level)` state, hint "Release to send" in
  `primary`, cleared at mic-down.
- Transcribing / Cleaning: `primary` at 50% alpha, `isEnabled = false` (not pressable), spinner + existing
  status text, hint `INVISIBLE` (keeps its height — no jump).
- Message: as Idle, message text in `error_text`, tap behaviour unchanged (`TAP_TO_PASTE` commits;
  `NO_MIC_PERMISSION` / `MISSING_KEY` open Settings).

### Behaviour additions
- Backspace long-press: first delete on DOWN, then repeat after 400 ms and every 60 ms, cancelled on
  UP/CANCEL and in `onDestroy`. Selection deleting unchanged (`getSelectedText` → `commitText("", 1)`).
- Haptic `KEYBOARD_TAP` on every key's ACTION_DOWN.

### Settings screen
Edge-to-edge insets applied with `ViewCompat.setOnApplyWindowInsetsListener` on the root `ScrollView`
(`systemBars | displayCutout | ime`), added to the existing padding (not replacing it) so the title can no
longer sit under the status bar. Restructured into ① Microphone ② Keyboard ③ ElevenLabs key cards, each with a
status mark (✓ Done / Not yet in `primary` / `hint_text`) refreshed in `onResume`, then Language and Advanced
(model id + the still-disabled clean-up block). Cards: 16dp radius, `key` colour, 16dp padding (`bg_card.xml`).

Three strings became orphans in the restructure and were removed from **both** locales:
`settings_stt_section` (superseded by step ③), `settings_keyboard_enabled`, `settings_keyboard_disabled`
(superseded by the ✓ / not-yet marks). EN and TH now both hold 53 strings, key sets identical (diff empty).

### `LevelHistoryTest` — the production line each test would catch
`LevelHistory` is the only new testable logic; `WaveformView`/`LevelRingView` are pure drawing.

- `starts empty` → `LevelHistory.kt` field init `var size: Int = 0`. Initialise `size` to `capacity` and the
  test fails (size 0 expected).
- `values come back oldest to newest` → `LevelHistory.kt` in `values()`: `val start = if (size < capacity) 0 else next`.
  Change `0` to `next` and the order assertion fails.
- `overwrites the oldest sample when full` → `LevelHistory.kt` in `push()`: `next = (next + 1) % capacity`.
  Drop the modulo (`next + 1`) and it throws ArrayIndexOutOfBounds on the fourth push.
- `size never exceeds the capacity` → `LevelHistory.kt` in `push()`: `if (size < capacity) size++`.
  Make it unconditional `size++` and the test sees size 10 instead of 2.
- `clear empties the buffer and it can be reused` → `LevelHistory.kt` in `clear()`: `next = 0` (and `size = 0`).
  Remove `next = 0` and after 2 pushes + clear the next push lands at index 2, so `values()` is wrong.
- `default capacity is 32` → `LevelHistory.kt`: `const val CAPACITY: Int = 32`. Change to 16 and the assertions fail.
- `rejects a non positive capacity` → `LevelHistory.kt` init: `require(capacity > 0)`. Remove it and the test
  fails because no exception is thrown.

### Verified by reading only (no runner here)
- XML well-formed: all 11 files under `res/` parse.
- Every `R.id.*` in Kotlin exists in a layout; every `@+id` is reachable except `status_spinner`, which the
  framework drives (indeterminate) and which has no Kotlin reference by design.
- Every `R.string.*` / `@string/*` exists in EN **and** TH (parity diff empty, 53 each).
- Every `R.color.*` / `@color/*` exists in `values/` **and** `values-night/` (parity diff empty).
- Every `@drawable/*` / `R.drawable.*` exists.
- No unused imports in any `.kt`; braces/parens balanced in all 25 Kotlin files.

### Not done / for the lead
- Manifest `android:theme` → `@style/Theme.Whisper` (lead owns the manifest).
- The ≥48dp bottom-key check on phones narrower than ~360dp: see the risk note above.

## Round 5 (brief 05 — Gemini as a second STT provider)

Brief 04's lead fixes are untouched: `clipToPadding="true"` on `settings_root`, `android:padding="14dp"` on the
three narrow icon keys.

### New files
- `core/SttProvider.kt` — `ELEVENLABS` / `GEMINI`, each with `storageKey`, `displayName`, `defaultModel`
  (`scribe_v1` / `gemini-3.5-flash`), plus `fromStorageKey()` falling back to ElevenLabs.
- `stt/MiniJson.kt` — strict recursive-descent JSON parser → `Map`/`List`/`String`/`Double`/`Boolean`/`null`,
  `null` on anything malformed. Separate from `TranscriptParser` (which is untouched and still only digs out
  ElevenLabs' top-level `text`).
- `stt/JsonEscape.kt` — escapes `"`, `\`, the five short control escapes and every other char < U+0020 as `\uXXXX`.
- `stt/GeminiSttClient.kt` — the client, the `GeminiHttpRequest` value type, `GeminiRequest.build()` and
  `transcriptionPrompt(language:)` (the Mac's text verbatim, dictionary context omitted — Android has no dictionary).
- `test/.../stt/MiniJsonTest.kt` (15 tests), `test/.../stt/GeminiSttClientTest.kt` (24 tests).

### Changed files
- `core/DictationState.kt` — `Message` gains `providerName: String? = null`.
- `core/DictationController.kt` — `stt` is now a factory `(SttProvider) -> SttClient`, plus `sttProvider: () -> SttProvider`.
  The provider is captured in `onMicDown()` and passed to `startWork(...)` explicitly (not re-read inside the
  coroutine), so a slow transcription can never pick up a provider the user switched to afterwards. `showFailure`
  passes `recordingProvider.displayName` for the provider-specific `UiMessage`s only; `NETWORK` and
  `MIC_BUSY`/`NO_MIC_PERMISSION`/`NO_SPEECH`/`TAP_TO_PASTE` stay provider-free. Still zero Android imports.
- `settings/AppSettings.kt` — `sttProvider` (default ElevenLabs) and per-provider model ids (`stt_model_<provider>`);
  the old single `sttModelId` now proxies to the selected provider.
- `settings/SecretStore.kt` — added `KEY_GEMINI = "gemini_key"`.
- `ime/WhisperImeService.kt` — `buildSttClient(provider)` reads that provider's own key + model; the controller is
  built with `stt = { provider -> buildSttClient(provider) }`, so a Settings change applies on the next dictation
  without restarting the keyboard. `messageText` takes the provider name from the state (falling back to the
  current setting) and picks `status_quota_gemini` for Gemini.
- `res/layout/activity_settings.xml` — card ③ is now provider + key: a `RadioGroup` (`group_provider`,
  `radio_elevenlabs`, `radio_gemini`), a provider-neutral model field (`field_stt_model`), then key field +
  Save/Clear. The model field moved out of the Advanced card (which keeps only the disabled clean-up block), so
  `field_model_id` is gone.
- `res/values/strings.xml`, `values-th/strings.xml` — the six provider-specific status strings are now
  `%1$s`-parameterised (`status_http_error` is `%1$s` + `%2$d`); added `status_quota_gemini`, `provider_elevenlabs`,
  `provider_gemini`, `settings_provider_label`; neutralised `settings_api_key_hint` / `settings_model_label`;
  removed the now-unused `settings_model_hint`. EN/TH parity 56/56 (diff empty).
- `SettingsActivity.kt` — `setupProvider()` replaces `setupModelId()`; `keyName(provider)` maps provider → secret
  name for save/clear/status; switching providers persists the outgoing model, clears the key field and refreshes
  the ✓ mark. The step-③ "key saved" mark follows the selected provider.

### Existing tests I changed, and why
**Only `DictationControllerTest`, one line.** `DictationController`'s `stt` parameter changed type from
`SttClient` to `(SttProvider) -> SttClient`, so the test helper's construction failed to compile. The helper now
passes `stt = { stt }` — the fake is provider-independent, and none of the 20 test bodies or assertions changed.
Nothing else needed touching: `ElevenLabsSttClientTest`, `TranscriptParserTest`, `WavEncoderTest` and
`LevelHistoryTest` neither construct the controller nor depend on the status strings, and the new
`providerName` field has a default so no existing expectation broke.

### `MiniJsonTest` — production line each test would catch
- `parses a flat object` → `MiniJson.kt` `readObject()`: `out[key] = value`.
- `parses nested objects and arrays` → `readValue()`: the `'{' -> readObject()` / `'[' -> readArray()` dispatch.
- `parses empty object and empty array` → `readObject()`: `if (peek() == '}') { i++; return out }`.
- `decodes all simple escapes` → the `else -> throw Malformed()` neighbours in `readString()`'s escape `when`
  (e.g. delete the `'/' -> builder.append('/')` line).
- `decodes unicode escapes including thai` → `readString()`: `builder.append(code.toChar())`.
- `parses numbers with fraction and exponent` → `readNumber()`: the `if (peek() == 'e' || peek() == 'E')` block.
- `parses true false and null` → `readValue()`: the `'t' -> readLiteral("true", true)` arm.
- `tolerates surrounding whitespace` → `parse()`: `parser.skipWhitespace()` before the end check.
- `malformed input returns null` → `parse()`: `if (!parser.atEnd()) null else value` (for trailing garbage) and
  `catch (e: Malformed) { null }`.
- `raw control character inside a string is rejected` → `readString()`: `c < ' ' -> throw Malformed()`.
- `parseObject returns null for a non object document` → `parseObject()`: `as? Map<String, Any?>`.
- `deeply nested arrays are walked fully` → `readArray()`: the recursive `out.add(readValue())`.
- `escape then parse round trips` → `JsonEscape.escape()`'s `'\\' -> "\\\\"` and `'"' -> "\\\""` arms.
- `escape leaves thai and normal text alone` → `escape()`'s `else -> builder.append(c)` fallback.
- `escape turns control characters into unicode escapes` → `escape()`: `if (c < ' ')` four-digit branch.

### `GeminiSttClientTest` — production line each test would catch
- `url contains the model and the generate content path` → `GeminiRequest.build()`:
  `ENDPOINT_PREFIX + model + ":generateContent"`.
- `key travels in the x-goog-api-key header` → `build()`: `"x-goog-api-key" to apiKey`.
- `key never appears in the url or the body` → `build()`: the key is only ever placed in the header map.
- `body is valid json with prompt audio and thinking config` → `build()`: the `inline_data`/`mime_type`
  fragment and the `generationConfig` tail.
- `language hint differs for auto thai and english` → `GeminiSttClient.transcriptionPrompt()`: the `when (language)`.
- `prompt hint in the body follows the requested language` → `build()`: `GeminiSttClient.transcriptionPrompt(language)`.
- `joins text from multiple parts and trims` → `transcriptOf()`: `builder.append(textPart)`.
- `no candidates is Empty` → `mapResponse()` + `transcriptOf()`: `candidates.firstOrNull() ?: return ""`.
- `candidate without parts is Empty` → `transcriptOf()`: `content["parts"] as? List<*> ?: return ""`.
- `whitespace only text is Empty` → `mapResponse()`: `if (trimmed.isEmpty()) SttResult.Empty`.
- `missing key makes no http call` / `blank key makes no http call` → `transcribe()`:
  `if (key.isNullOrEmpty()) { return SttResult.Failure(SttFailure.MissingKey) }`.
- `403 permission denied with billing wording maps to quota` → `mapResponse()`: `if (lower.contains("billing"))`.
- `billing wording on a 400 also maps to quota` → same line (checked before the status `when`).
- `400 with API_KEY_INVALID maps to key rejected` → `mapResponse()`: the `400 -> if (lower.contains("api_key_invalid"))` arm.
- `400 without a known marker maps to Http 400` → same arm's `else -> SttResult.Failure(SttFailure.Http(400))`.
- `401 maps to key rejected` / `403 without billing wording maps to key rejected` → `mapResponse()`: `401, 403 -> KeyRejected`.
- `429 maps to rate limited` → `429 -> SttResult.Failure(SttFailure.RateLimited)`.
- `other status maps to Http with the code` → the `else -> SttResult.Failure(SttFailure.Http(response.code))` arm.
- `io exception maps to network` → `transcribe()`: `catch (e: IOException) { return SttResult.Failure(SttFailure.Network) }`.
- `unparseable 2xx body maps to bad response` → `mapResponse()`: `MiniJson.parseObject(bodyText) ?: return BadResponse`.
- `2xx without a candidates key maps to bad response` → `mapResponse()`: `root["candidates"] as? List<*> ?: return BadResponse`.
- `blank model falls back to the default` → `transcribe()`: `modelId().ifBlank { DEFAULT_MODEL }`.

### Verification I could actually run this round
The lead added `gradlew` and `local.properties`, but **Gradle still cannot run in this sandbox**: the wrapper
needs to write `~/.gradle/wrapper/dists/...` and `~/.gradle` does not exist and is not writable here
(`Operation not permitted`), and there is no cached distribution. Only JDK 17 is available; no `kotlinc`.
So the Kotlin was not compiled. What I did instead:
- Ported `MiniJson` + `JsonEscape` **line for line into Java** and ran 40+ assertions covering every case in
  `MiniJsonTest` (flat/nested/empty, all escapes, `\u0e2a` Thai, numbers, literals, whitespace, 10 malformed
  inputs, deep nesting, escape→parse round trip) **plus** a full Gemini request-body round trip and the
  response part-concatenation: **all passed**, then deleted the scratch harness.
  Worth noting: the Java port initially NPE'd on `peek() == '}'` at end of input, which the Kotlin does *not*
  do because `peek()` returns `Char?` and Kotlin's `==` is null-safe. The Kotlin is safer than my port here.
- Resource cross-checks: every `R.id` exists in a layout; every Kotlin `R.string` and every XML `@string`
  exists in **both** locales (EN/TH parity 56/56, diff empty); every `@color` resolves in `values/` and
  `values-night/`; every `@drawable` exists; all XML well-formed.
- Format-argument audit: the six `%1$s` strings are each called with one `String`; `status_http_error`
  (`%1$s` + `%2$d`) is called with `(provider, state.httpCode ?: 0)`.
- No unused imports in any of the 37 `.kt` files; braces/parens balanced.
- 104 JVM tests in total (was 65; +24 Gemini, +15 MiniJson).

### Not done / open
- `DictationController` has no test yet asserting that `providerName` reaches the message, or that a provider
  switch between dictations picks the new client. Both are covered indirectly by construction in the IME; the
  brief did not ask for them, so I left the controller tests alone rather than expand scope.
- The Settings step ③ label still says "3. ElevenLabs key" (`step_api_key`) even when Gemini is selected —
  renaming it needs a new string and the brief did not mention it. Flagging rather than changing.

## Round 6 (brief 06 — keyboard polish)

UI only. No dictation logic, STT client or Settings changes. All 104 existing tests untouched; `LevelHistoryTest`
went from 7 to 15 tests (8 new `resize` cases). 112 total.

### Changed files
- `res/layout/keyboard.xml` — status row 40→**32dp**; mic container 96→**112dp** (was clipped); no top margin
  above the mic; hint margin 16→4dp; keys margin 16→0; space key `fitCenter` + `paddingHorizontal="8dp"`.
- `ime/WaveformView.kt` — full-width layout: bar count from `onSizeChanged`, block centred, empty slots drawn at
  the 2dp minimum, history capacity follows the bar count.
- `ime/LevelHistory.kt` — added `capacity` (public, read-only), `resize(newCapacity)` keeping the newest values.
- `ime/LevelRingView.kt` — `LEVEL_GAIN` 0.35 → **0.15**.
- `ime/WhisperImeService.kt` — `RECORDING_SCALE` 1.06 → **1.04**.
- `res/drawable/ic_space_bar.xml` — 32dp square viewport, bar spanning nearly the full width.
- `test/.../ime/LevelHistoryTest.kt` — 8 `resize` tests.

### Item 1 — why 112dp and not `clipChildren=false`
The container is a real 112dp square (96 × 1.15 = 110.4 ≤ 112), so the ring never scales past its parent and
`clipChildren` stays the default. As the brief warns, `clipChildren=false` alone would let the ring paint over
the hint and the status row; sizing the container avoids that entirely. The 96dp mic sits centred inside it, so
idle still measures 96dp and the circle stays round at 1.04 and at full ring scale.

### Item 2 — waveform
`barCount = floor((width - 2*4dp + 2dp) / (3dp + 2dp))`, recomputed in `onSizeChanged`, then
`history.resize(barCount)`. The block is centred, so spare pixels split evenly: simulated left/right gaps are
**4.0dp at 296/336/387/411/456dp widths and exactly equal**, well inside the ±2dp bar. Because empty slots draw
at 2dp, a flat dotted line spans the row on the first frame of recording and levels scroll in from the right.

### Final dp heights of each row (content, excluding the system nav inset)
| Row | dp |
|---|---|
| top padding | 8 |
| **status row** | **32** |
| **mic container** (96dp mic centred) | **112** |
| hint margin | 4 |
| hint text (12sp, 1 line) | ~16 |
| keys margin | 0 |
| **bottom key row** | **52** |
| bottom padding | 8 |
| **total** | **232** |

### The 216dp target cannot be met without re-introducing item 1's bug
Reporting this rather than quietly missing it. With the parts the brief fixes as immovable — 8 top, 32 status,
52 keys, 8 bottom = 100dp — and the ring needing ≥110.4dp of container, plus a 4dp margin + ~16dp hint line,
the arithmetic floor is **100 + 110.4 + 20 = 230.4dp**. Reaching 216dp needs the mic container at 100dp, which
clips a 110.4dp ring — exactly the flat-edged circle the brief asks me to remove. So I kept the geometry correct
and landed at **232dp** (16dp over). If ≤216dp matters more than the ring, the honest options are (a) ring gain
0.15 → 0.0 (no ring, container 100dp, total 220dp), (b) drop the hint line entirely (container 112, total 212dp),
or (c) overlay the hint on the mic container's slack. I did none of these because each changes a look the owner
just approved; your call.

Everything else in the budget is already at its minimum: no margins between blocks, 12sp hint at one line,
status row per spec.

### `LevelHistoryTest` resize cases — the production line each would catch
- `resize grow keeps every existing value in order` → `LevelHistory.resize()`: `if (newCapacity == capacity) return`
  removed is harmless, but the real catch is `kept.copyInto(buffer, 0)` — drop the copy and values() is all zeros.
- `resize grow on a wrapped buffer keeps the newest values in order` → `resize()`: `val existing = values()`
  (reading through the wrap-aware `values()` rather than the raw `buffer`).
- `resize shrink keeps the newest N values oldest to newest` →
  `existing.copyOfRange(existing.size - newCapacity, existing.size)`; change the start index to `0` and it keeps
  the *oldest* N (`[1,2,3]` instead of `[4,5,6]`).
- `resize shrink to one keeps only the newest value` → same line with `newCapacity = 1`.
- `after shrinking the buffer is full so the next push evicts the oldest` → `resize()`:
  `next = if (size == capacity) 0 else size`; force `next = size` and the ring mis-indexes after a shrink.
- `resize to the same capacity is a no op` → `if (newCapacity == capacity) return`.
- `resize on an empty history keeps it empty` → `resize()`: `size = kept.size` (an empty `kept` must leave size 0).
- `resize rejects a non positive capacity` → `require(newCapacity > 0)` at the top of `resize()`.

### Verification I could run
No Gradle/kotlinc in the sandbox (`~/.gradle` is not writable), so the Kotlin is not compiled. I instead:
- Ported `LevelHistory` (including `resize`) line for line into Java and ran **all 8 new resize cases plus the
  grow-after-wrap case: all pass**. This caught one of my own wrong expectations in the first draft — after a
  shrink to exactly N the buffer is *full*, so the next push evicts the oldest; I had written it as if it were
  still filling. The Kotlin tests now encode the verified behaviour.
- Simulated the waveform bar-count/centring maths at 5 widths: gaps equal, ~4dp each.
- XML well-formed (11 files); every `R.id`/`@id`, `R.string`/`@string` (EN **and** TH) and `@drawable` resolves;
  no unused imports; braces/parens balanced in all 37 `.kt`.
- Checked the lead's `\f` → `\u000C` fix is in place: the only remaining `\f` is inside a raw-string JSON
  literal in `MiniJsonTest`, which is the JSON escape the parser must decode, and the expected value uses
  `\u000C`. That was a genuine miss of mine last round — `\f` is not a Kotlin escape in a normal string.

## Round 7 (brief 07 — settings gear + scribe_v2)

### Changed files
- `res/layout/keyboard.xml` — root is now a `FrameLayout`; the keyboard column is its first child (all row
  heights unchanged), the gear is an overlay sibling. `WaveformView` and `status_line` got
  `paddingHorizontal="52dp"` (48dp gear + 4dp clearance), **equal on both sides**.
- `res/drawable/ic_settings.xml` — Material "settings" vector, 24dp viewport 24, tinted `@color/on_key`.
- `res/values/strings.xml`, `values-th/strings.xml` — `cd_settings` ("Settings" / "ตั้งค่า"), and the model-id
  hint updated from "(e.g. scribe_v1)" to "(e.g. scribe_v2)" so the visible copy matches the new default.
  EN/TH parity 57/57.
- `ime/WhisperImeService.kt` — `settingsButton` field, `wireSettings()` (haptic on DOWN, click → `showSettings()`),
  `setSettingsEnabled()` called once per `render()` before the state `when`; constants `GEAR_ALPHA = 0.7f`,
  `GEAR_ALPHA_DISABLED = 0.4f`.
- `stt/ElevenLabsRequest.kt` — `DEFAULT_MODEL` `scribe_v1` → `scribe_v2`.
- `core/SttProvider.kt` — `ELEVENLABS.defaultModel` `scribe_v1` → `scribe_v2`.

No saved user value is migrated: `AppSettings.sttModelId(provider)` still returns whatever is stored and only
falls back to `provider.defaultModel` when the stored value is blank, so anyone who already saved `scribe_v1`
keeps it.

### Why the gear is an overlay, not a row
A 48dp touch target vertically centred on the 32dp status row (top = 8 + (32−48)/2 = **0dp**, bottom 48dp)
overflows that row by 8dp at each end. As a child of the 32dp `FrameLayout`, `wrap_content` would grow the row
to 48dp and the keyboard to 248dp, breaking both "must not change any row height" and the 232dp the lead just
accepted. Putting it as a `FrameLayout` sibling with `layout_gravity="top|end"` keeps every row at its measured
height and lets it overlap the mic container's empty top-right corner, as the brief describes. I did **not**
use `clipChildren=false` anywhere — the gear is inside the root's bounds already.

### Gear bounds in dp, relative to the keyboard content (top-left of the root)
| | value |
|---|---|
| top | **0** (8 + (32 − 48)/2, vertically centred on the 32dp status row) |
| width | **48** |
| height | **48** |
| right edge | **12dp in from the screen edge** — aligned with the enter key |
| left (absolute) | `W − 60`dp, i.e. **300** at W=360, **351** at W=411, **420** at W=480, **260** at W=320 |
| bottom | 48 |

### Gear vs mic circle at max scale — checked, no overlap
The ring at `level = 1` is 96 × 1.15 = **110.4dp** across (radius 55.2dp), centred in the 112dp container whose
absolute top is 40dp, so the circle centre is at y = 40 + 8 + 48 = **96dp**. Nearest point of the gear box to
that centre, per width:

| W | mic centre x | nearest distance | ring radius | clearance |
|---|---|---|---|---|
| 320dp | 160 | 110.9dp | 55.2dp | **55.7dp** |
| 360dp | 180 | 129.2dp | 55.2dp | **74.0dp** |
| 411dp | 206 | 153.2dp | 55.2dp | **98.0dp** |
| 480dp | 240 | 186.3dp | 55.2dp | **131.1dp** |

Worst case (320dp wide) still clears by 55.7dp, so the gear never sits on the ring or the mic.

### Waveform stays centred
Simulated bar layout with the 52dp equal padding: left/right gaps are equal at every width tested
(320/360/411/480dp) and both are ≥ 52dp, i.e. the bars clear the 48dp gear box while staying centred.

### Row heights unchanged
8 + 32 + 112 + (4 + ~16) + 0 + 52 + 8 = **232dp**, same as accepted for brief 06.

### Tests changed
`ElevenLabsSttClientTest` only — the three places that pinned the old default:
- `client(...)` helper: `model: String = "scribe_v1"` → `ElevenLabsRequest.DEFAULT_MODEL`.
- `body carries model id tag flag and the wav file part`: `contains("scribe_v1")` → `contains(ElevenLabsRequest.DEFAULT_MODEL)`.
- `model id falls back to the default when blank`: same change.

They now reference the constant rather than a literal, so a future default bump cannot make them lie again
(that is exactly what broke this round). No assertion logic changed, no other file touched. Tests: 112, unchanged
in count. No test asserts `SttProvider.defaultModel`, so that edit needed no test change.

### Verified by reading (no compiler here)
XML well-formed; every `R.id` exists in a layout; every `R.string`/`@string` exists in EN **and** TH (57/57,
parity diff empty); every `@drawable`/`R.drawable` exists; no unused imports; braces/parens balanced in all 37
`.kt`. Gear/circle clearance and waveform centring computed numerically as tabulated above.
