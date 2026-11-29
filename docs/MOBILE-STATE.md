# Mobile state (lead: whisper)

Branch: `mobile/android` (local only, from `ffb470d`). No push without the owner.
Toolchain pinned to `~/.gradle` cache: Gradle 8.12, AGP 8.7.3, Kotlin 2.0.21, JDK 17 (Homebrew), SDK platform 35 installed.

## 2026-11-29 night (no gradle build tonight — disk 15 GiB)
- [x] Spec `docs/MOBILE-SPEC.md`
- [x] Brief 01 `docs/mobile/briefs/01-android-skeleton.md` → sent to whisper-pi
- [x] Review Pi's `android/` output (brief 01): compiles vs android-35 (aapt2+kotlinc, no Gradle), 52 JVM tests / 12 fail (test clock bug)
- [x] Fix brief 02 `docs/mobile/briefs/02-fix-round-1.md` → sent
- [ ] Review round 2
- [ ] Report to owner (Thai): Pi good/bad, rounds

## No-Gradle checks (scratchpad, rerun anytime)
- `kcheck.sh`: kotlinc 2.0.21 from ~/.gradle + JUnit on core/stt/WavEncoder + tests
- `acheck.sh`: aapt2 link + compile all main Kotlin against android-35

## Next (after owner's Mac restart, before 17:30 Mon)
- Generate Gradle wrapper (`gradle-8.12-all` is cached), `./gradlew testDebugUnitTest`, then `assembleDebug`.
- Mutation check: break the line Pi names per test in NOTES.md, test must fail.
- Ask infra for the ElevenLabs key (secret-drop) for the first live test; confirm current Scribe model id.

## Pi scorecard
| Brief | Rounds | Good | Bad |
|---|---|---|---|
| 01 skeleton | 1 (+fix round) | 43 files/3.3k lines in 400 s, $0.03; build files right; all code compiles first try; good NOTES/QUESTIONS; 2 of 3 named mutations bite | 12/15 controller tests wrong (clock never advanced) though it said it checked them; quota check on 2xx (lead's ambiguous spec); Save key can crash |
