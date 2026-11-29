# Whisper mobile (Android, then iOS): owner order 29 Nov 2026

Owner: wants Whisper on Android (and later iOS), like Wispr Flow on iOS (liked it, now paid). Use **ElevenLabs** speech-to-text (Scribe) instead of Groq: better with Thai.
This is also the owner's test of whether **Pi + DeepSeek V4.1 Flash (DeepInfra)** can do hard, open work, so record honestly what Pi got right/wrong and how many rounds.

## Roles
- `whisper` (you, Claude Opus): lead. Write the spec + small self-contained briefs, send them to `whisper-pi`, review every result, build and test.
- `whisper-pi` (Pi, model di-flash on DeepInfra, tab `pi` in this workspace): maker. Writes code only.
  - OS sandbox: it can READ this repo + ~/.pi, WRITE only `android/` and `ios/`, network 443 only, no ssh/keychain/other projects. It cannot run gradle/emulator (no ~/.gradle, no SDK) and cannot git commit.
  - Send: `~/.local/bin/hsend whisper-pi "<brief>"`; read: `herdr --session default agent read whisper-pi --source recent-unwrapped --lines 120`.
  - Pi does not ask before tool calls. Give it file paths, acceptance checks, and "write QUESTIONS.md in android/ if unsure".
- infra: sandbox, disk, cost. Ask infra for anything outside the repo.

## Product (proposal, confirm with the owner if you disagree)
- **Android:** a keyboard (InputMethodService) with a hold-to-talk mic key → record → ElevenLabs STT → optional AI clean-up (punctuation, fixes, keep language) → `commitText` into the focused field. Settings activity for keys, language, clean-up on/off. Kotlin, minSdk 26+, no Play Store work yet.
- **iOS (after Android works):** iOS keyboards cannot use the mic. Same trick as Wispr Flow: keyboard → opens the main app to record → returns, text inserted; simpler v1 = app + Action button/Shortcut → clipboard. Test on the simulator; a real iPhone needs an Apple ID (owner decides).
- Clean-up model: your call (Groq llama as in the Mac app, or ElevenLabs only, or DeepInfra). Keys are never in the repo: the user types them into Settings; store with EncryptedSharedPreferences / Keychain.

## Constraints
- **Disk is tight tonight (15 GiB free).** Do NOT run the first gradle build or create an emulator tonight. Tomorrow after the owner's Mac restart, and before 17:30 Mon (esb window: no heavy runs 17:30-23:00 Mon).
- Branch: start a new local branch for mobile; no push without the owner.
- ElevenLabs key: when you need it for a real test, ask infra; infra opens a secret-drop link for the owner. Never paste keys in chat.
- Keep context small: write state to `docs/MOBILE-STATE.md`; /clear between big steps.

## First steps tonight (no build)
1. Spec `docs/MOBILE-SPEC.md` (screens, flow, API calls to ElevenLabs STT, error states, Thai + English).
2. First Pi brief: Android project skeleton (Gradle Kotlin DSL, IME service + manifest + method.xml + settings activity, recorder, ElevenLabs client interface) with unit tests that need no device.
3. Review Pi's files; list what must change; send a fix brief. Report to the owner in Thai: what Pi did well/badly.
