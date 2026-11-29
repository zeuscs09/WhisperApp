# Mobile state (lead: whisper)

Branch: `mobile/android` (local only, from `ffb470d`). No push without the owner.
Toolchain pinned to `~/.gradle` cache: Gradle 8.12, AGP 8.7.3, Kotlin 2.0.21, JDK 17 (Homebrew), SDK platform 35 installed.

## 2026-11-29 night (no gradle build tonight — disk 15 GiB)
- [x] Spec `docs/MOBILE-SPEC.md`
- [x] Brief 01 `docs/mobile/briefs/01-android-skeleton.md` → sent to whisper-pi
- [ ] Review Pi's `android/` output; fix brief 02
- [ ] Report to owner (Thai): Pi good/bad, rounds

## Next (after owner's Mac restart, before 17:30 Mon)
- Generate Gradle wrapper (`gradle-8.12-all` is cached), `./gradlew testDebugUnitTest`, then `assembleDebug`.
- Mutation check: break the line Pi names per test in NOTES.md, test must fail.
- Ask infra for the ElevenLabs key (secret-drop) for the first live test; confirm current Scribe model id.

## Pi scorecard
| Brief | Rounds | Good | Bad |
|---|---|---|---|
| 01 skeleton | — | | |
