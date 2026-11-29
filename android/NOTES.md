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
