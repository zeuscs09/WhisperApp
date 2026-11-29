# Brief 02 — fix round 1 for brief 01 (for whisper-pi)

Lead's review of your brief 01 output. Overall: strong. The build files are correct. All main code compiles
against android-35 with Kotlin 2.0.21 (checked with aapt2 + kotlinc, no Gradle). Resources link with no errors.
Fix ONLY the items below. Write only under `android/`. Spec rows changed: `docs/MOBILE-SPEC.md` 2.4 (Quota row), 2.5 (120 s row, key-save row).

## Evidence you can reproduce
The lead compiled `core/`, `stt/`, `audio/WavEncoder`, `audio/AudioRecorder` and all 4 test files with kotlinc 2.0.21
and ran JUnit 4.13.2: **52 tests, 12 failures, all in `DictationControllerTest`.**
Mutations: byte rate in `WavEncoder` → caught. Nested-skip in `TranscriptParser` → caught. Good.

## Must change
1. **`DictationControllerTest`: 12 tests never move `FakeClock`.** `onMicDown()` and `onMicUp()` run at the same
   fake time, so `elapsed = 0 < MIN_RECORDING_MS` and the controller (correctly) discards the recording.
   Failing tests include: leading space, no leading space, STT failure, Http code, Empty, clean-up ×3,
   field change, tap to paste, language passed, mic unavailable (that one fails on a ClassCastException
   because of how it reads state). Make every test that expects transcription set the clock ≥ 300 ms after
   `onMicDown()` (a helper like `fun dictate(subject, clock)` is fine). Also make the happy-path test record
   the sequence of states (collect `state` in a background job on the test scheduler) and assert
   `Recording → Transcribing → Inserting → Idle` as the brief asked.
   You claimed these tests were checked by reading. They contradicted the 300 ms rule you wrote yourself.
   Next time, trace one test end to end against the production code before reporting.

2. **`ElevenLabsSttClient.mapResponse`: quota wording is checked on 2xx responses too.** A successful
   transcript such as `{"text":"pay with my credit card"}` becomes `Failure(Quota)` and the user's words are
   lost. Check the wording only when `code !in 200..299`. Add a test: 200 + text containing "credit card
   payment" → `Text(...)`. Keep the existing 400/429/402 quota tests passing.
   (The spec row was ambiguous. That part is on the lead. It is fixed now.)

3. **120 s cap must auto-transcribe (spec 2.5, your QUESTIONS #6).** Do it without a new callback: add
   `val maxDurationMs: Long` to the `AudioRecorder` interface (`AndroidAudioRecorder` returns `MAX_MS`).
   In the controller's level-poll loop, when `recorder.elapsedMs >= recorder.maxDurationMs`, call the same
   path as `onMicUp()` (stop, then transcribe). The later real `ACTION_UP` must then do nothing (it already
   returns when state is not `Recording`. Keep it that way). Test: fake recorder whose `elapsedMs` jumps
   past the max → STT called once, text inserted, and a later `onMicUp()` changes nothing.

4. **`SettingsActivity`: `secretStore.put` can throw** (`KeyStoreException`, `GeneralSecurityException`,
   `ProviderException` on some devices). Today that crashes the app on Save. Catch `Exception` around `put`
   (not around `clear`), show a new string `settings_key_save_failed` (EN "Could not save the key", TH
   "บันทึก key ไม่สำเร็จ") in both `values` and `values-th`, and do NOT clear the text field on failure.

## Answers to your QUESTIONS.md
- 1 subtype locale: drop `imeSubtypeLocale`. One language-neutral subtype is enough because the keyboard is voice-first and handles Thai and English.
- 2 no icon: OK for now. The lead adds the icon later.
- 3 platform `Switch`: OK.
- 4 MISSING_KEY tap opens Settings: OK, keep it.
- 5 onFieldChanged: keep as is.
- 6: see item 3.
- 7–10: OK as is.

## Do not change
Anything else. No refactors, no renames, no new dependencies.

## Done when
Reply with: the files you changed, and for items 1–3 the ONE production line that each new or fixed test
would catch if broken. Update `android/NOTES.md` with a short "Round 2" section.
