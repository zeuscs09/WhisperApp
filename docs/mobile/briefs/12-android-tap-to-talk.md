# Brief 12 — Android: tap to talk, tap to stop (for whisper-pi)

Owner: holding the mic while speaking is uncomfortable. Make the Android keyboard work like iOS: one tap starts, the next tap
stops and sends. Hold-to-talk is removed. Write only under `android/`. Keep every test passing. Branch `mobile/ios`.
Do not commit. Do not touch `Sources/` (the owner has uncommitted work there).

## Change
1. `DictationController`: replace the public `onMicDown` / `onMicUp` pair with `onMicTap()` (not Recording → start as today;
   Recording → finish as today, minimum duration still applies; Transcribing / Cleaning → ignored). Add `cancelRecording()`:
   when Recording, stop the recorder, drop the samples, cancel the level job, go to Idle; otherwise do nothing (it must not
   cancel a transcription already in flight). The 120 s cap still stops and transcribes; a tap after that must not be treated
   as "stop".
2. `WhisperImeService.wireMic`: use a click listener (so TalkBack works), haptic on each tap, same permission handling.
3. **The mic must never stay open while the keyboard is not visible.** Call `cancelRecording()` when the keyboard window is
   hidden / the input view finishes, and when the service is destroyed. Switching to another field while the keyboard stays
   visible keeps today's behaviour (a late result is not inserted into the new field).
4. Strings, EN and TH: idle hint "Tap to talk" / "แตะเพื่อพูด", recording hint "Tap to stop" / "แตะเพื่อหยุด" (rename the
   string keys to match). Update `settings_subtitle` in every locale, the mic content description if it says hold, the class
   comment, and `docs/MOBILE-TRY-IT.md` ("Hold the mic to talk" — this one file outside `android/` is allowed).
5. Tests: tap starts, tap stops and transcribes; tap while Transcribing is ignored; `cancelRecording` stops the recorder,
   never calls STT, ends Idle; `cancelRecording` during Transcribing leaves the result to be delivered; tap after the cap
   does not break the transcription. Port the existing down/up tests, do not delete their assertions.

## Reply with
Changed files, the test command result, and for each new test the production line it would catch if broken.
