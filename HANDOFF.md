# HANDOFF — state before Mac restart (2026-11-09)

Branch: `agent/gemini-stt-ab-testing` (not pushed, no deploy)

## Done
- `4ae5ca7` fix: show real STT failure instead of "No audio detected"
  - Root cause of the user's "No audio detected": Gemini STT returned
    `403 PERMISSION_DENIED` (billing / outstanding balance on Google Cloud project
    `1020786769151`). Mic capture was fine.
  - `swift test`: 20/20 pass.
- User default switched: `defaults write com.game.whisperapp stt.provider groq`
  (Groq `whisper-large-v3` verified working with a synthetic sample).

## Not done / blocked
- **Whisper.app in repo is broken (half-signed, `Signature=adhoc`) and the app is NOT running.**
  `./run.sh` failed at codesign: `errSecInternalComponent` — the login keychain is not
  usable from the agent session ("User interaction is not allowed").
  → Run from Terminal.app as the user: `cd ~/Work/Projects/whisper && ./run.sh`
  (signs with "Perch Local Signing" via the WIP in `make_app.sh`).
- Not yet verified end to end: real dictation via Maono Fairy + Groq in the rebuilt app.
  If it still says "No audio detected" on Groq, investigate the WAV written by the
  AVCaptureSession path in `AudioRecorder.swift` (selected-device recording).

## Uncommitted WIP (pre-existing, not mine — left as is)
- `Sources/AudioRecorder.swift`, `Sources/AudioInputDevice.swift`,
  `Sources/SettingsView.swift`, `Tests/WhisperAppTests/AudioInputSettingsTests.swift`
  — microphone device selection
- `make_app.sh` — sign with a stable local identity instead of ad-hoc

## Resume
1. `./run.sh` from Terminal.app → check Accessibility (see CLAUDE.md)
2. Dictate once with Groq; confirm text pastes
3. Optional: pay Gemini balance, then switch back with
   `defaults write com.game.whisperapp stt.provider gemini`
