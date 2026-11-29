# Mobile state (lead: whisper)

Branch: `mobile/android` (local only, from `ffb470d`). No push without the owner.
Toolchain pinned to `~/.gradle` cache: Gradle 8.12, AGP 8.7.3, Kotlin 2.0.21, JDK 17 (Homebrew), SDK platform 35 installed.

## 2026-11-29 night (no gradle build tonight — disk 15 GiB)
- [x] Spec `docs/MOBILE-SPEC.md`
- [x] Brief 01 `docs/mobile/briefs/01-android-skeleton.md` → sent to whisper-pi
- [x] Review Pi's `android/` output (brief 01): compiles vs android-35 (aapt2+kotlinc, no Gradle), 52 JVM tests / 12 fail (test clock bug)
- [x] Fix brief 02 `docs/mobile/briefs/02-fix-round-1.md` → sent
- [x] Round 2 (brief 02): prod fixes correct; 58 tests / 6 fail (tests read state after advanceUntilIdle ran the clear timer)
- [x] Round 3 (brief 03, tests only): **58/58 pass**; 8/8 lead mutants killed (min 300 ms, wrong-field guard, 4 s message, Inserting state, 120 s auto-stop, clean-up fallback, quota-on-2xx, leading space); acheck: all main code compiles vs android-35
- [ ] Report to owner (Thai): Pi good/bad, rounds

## 2026-11-30 00:10 first device run (owner approved building tonight)
- Gradle 8.12 wrapper generated; `./gradlew testDebugUnitTest assembleDebug` BUILD SUCCESSFUL in 15 s (all deps cached, disk unchanged 15 GiB); 58/58 tests.
- Installed on owner's Galaxy S25 Ultra (SM-S938B, Android 17 / API 37). Mic granted, key saved on phone, IME enabled via `adb shell ime enable/set`.
- **Owner: dictation works in LINE (Thai + English mixed, inserted into the field).**
- Seen, to fix in next brief: GLOBE key label wraps ("GLO/BE") — key too narrow, use an icon; SettingsActivity content goes under the top bar (edge-to-edge on targetSdk 35+, needs window insets).

## 2026-11-30 00:25 brief 04 UI
- Pi: 200 s, one round. Incremental build 7 s, 65/65 tests. Measured on S25 Ultra (3.75 px/dp) from screenshots (uiautomator dump does not include the IME window): bottom keys 55x52 / 167x52 / 55x52 / 55x52 dp, gaps 9 dp equal, side margins 12.5/12.5, mic 95.6 dp centred (-0.3 dp); light + dark both OK.
- Lead fixed 2 one-liners: mic icon was 14x18 dp in a 96 dp circle (`scaleType=center` → `fitCenter` + 28dp padding); Settings `clipToPadding=false` let content scroll under the status bar.
- Gotcha: `am force-stop com.game.whisper` also kills the IME → system falls back to Samsung keyboard. Use `am start -f 0x04000000` for screenshots.

## 2026-11-30 owner field notes
- Gemini STT works on the owner's phone (so the Gemini key/billing is OK now). Owner: Thai quality about the same as ElevenLabs.
- Owner is on ElevenLabs Creator.
- Pending owner decisions: iPhone model for testing; paid Apple Developer account?

## No-Gradle checks (scratchpad, rerun anytime)
- `kcheck.sh`: kotlinc 2.0.21 from ~/.gradle + JUnit on core/stt/WavEncoder + tests
- `acheck.sh`: aapt2 link + compile all main Kotlin against android-35

## Next (after owner's Mac restart, before 17:30 Mon)
- Brief 01 is DONE at the no-Gradle level. Next brief candidates: launcher icon (lead), clean-up client (brief 04), iOS spike after Android runs on a device.
- Generate Gradle wrapper (`gradle-8.12-all` is cached), `./gradlew testDebugUnitTest`, then `assembleDebug`.
- Mutation check: break the line Pi names per test in NOTES.md, test must fail.
- Ask infra for the ElevenLabs key (secret-drop) for the first live test; confirm current Scribe model id.

## Pi scorecard
| Brief | Rounds | Good | Bad |
|---|---|---|---|
| 07 settings gear + scribe_v2 | 1; 160 s | gear top-right, 48 dp target aligned with enter key, disabled while busy; default scribe_v2 (saved values untouched); 112/112 tests | — |
| 06 keyboard polish | 1; 190 s | mic round while held (chord at 10% = 59.5 vs circle 59.7 dp), waveform full width centred (18.1/18.1 dp gaps), bigger space icon, 112/112 tests; honestly reported the 216 dp target as unreachable with its arithmetic | height 232 dp vs 216 target — target was the lead's arithmetic error (rows sum to 232), not Pi's |
| 05 Gemini STT | 1; 320 s | provider switch, per-provider key/model, request mirrors Mac, billing→Quota, provider name in messages; 104/104 tests; 3/3 lead mutants killed | test used `\f` (not a Kotlin escape) → unit-test compile failed; lead fixed (`\u000C`) |
| 04 UI | 1; 200 s | layout met every measured target (52 dp keys, equal gaps, 96 dp centred mic), light/dark tokens, icons, waveform, settings cards | mic icon too small; settings scrolled under status bar (`clipToPadding=false`) |
| 01 skeleton | 3 (01 + fix 02 + fix 03); 400+160+100 s | 43 files/3.3k lines in 400 s, $0.03; build files right; all code compiles first try; good NOTES/QUESTIONS; 2 of 3 named mutations bite | 12/15 controller tests wrong (clock never advanced) though it said it checked them; quota check on 2xx (lead's ambiguous spec); Save key can crash; round 2 tests still wrong (coroutines-test virtual time) until given the exact cause+recipe. Pattern: prod code accurate, tests it cannot run are its weak spot |
