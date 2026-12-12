# Mobile state (lead: whisper)

Branch: `mobile/android` (local only, from `ffb470d`). No push without the owner.
Toolchain pinned to `~/.gradle` cache: Gradle 8.12, AGP 8.7.3, Kotlin 2.0.21, JDK 17 (Homebrew), SDK platform 35 installed.

## HANDOFF 2026-11-30 00:45 (before owner's Mac restart)
- Branch `mobile/android`, last commit = this one. Nothing pushed. whisper-pi idle (brief 07 done).
- Phone (S25 Ultra) has the latest debug build (brief 07: gear + scribe_v2 default); Whisper is its current IME.
- Next brief 08 (not written yet): (1) map read timeout (SocketTimeoutException) to its own message, e.g.
  "<provider>: took too long" instead of NETWORK "No internet connection" — seen with Gemini >60 s; (2) optional:
  lower keyboard height 10–15 dp by letting the ring overflow into the status row (owner did not ask yet).
- Measured tonight (Mac, one Thai clip): ElevenLabs scribe_v2 0.9–1.5 s; Gemini 3.5-flash 503 / 23.5 s / 9.9 s / >60 s timeout.
  Owner will put a new Gemini key into the Mac app (Settings) → re-run the timing test (script idea in session: same th.wav).
- Pending owner answers: iPhone model; paid Apple Developer account (for iOS v1 app+Shortcut, then v2 keyboard).
- Scratch helpers live in the session scratchpad (lost on reboot is fine): kcheck.sh/acheck.sh are also saved in
  ~/.claude/skills/check-android-kotlin-without-gradle-via-cached-kotlinc/scripts/.
- Uncommitted in the working tree but NOT mobile work: Mac mic-device WIP (AudioRecorder.swift, AudioInputDevice.swift,
  SettingsView.swift, AudioInputSettingsTests.swift) — leave as is.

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

## iOS (branch mobile/ios, from mobile/android)
- Owner decision 30 Nov: use it ourselves first, no paid Apple Developer account. Simulator only (iPhone 17, iOS 27); XcodeGen installed via brew (project generated from ios/project.yml, ios/Whisper.xcodeproj is git-ignored).
- Skeleton builds + runs. `cd ios/WhisperCore && swift test` = 59 tests green (Mac, no simulator). Pi cannot run swift test (sandbox-exec forbidden).
- Brief 10 done: app builds and runs on iPhone 17 simulator; automated dictation (`-fake-recorder th.wav -autorun 2`, env `SIMCTL_CHILD_WHISPER_DEV_KEYS_DIR=~/.whisperapp`) gives Recording → Transcribing → Thai text in the result card. Not yet checked on screen: Settings sheet, dark mode, error banners, mic-denied banner. NB /tmp is wiped by a reboot: recreate th.wav (say -v Kanya → afconvert → python wave canonical 44-byte header).
- Next: brief 11 (App Intent / Shortcut) and a visual pass; real iPhone later with a free Apple ID.
- 5 Dec owner: "pasting by hand won't be good to use" → keyboard spike first (lead-written, throwaway: `ios/KeyboardSpike/`,
  target WhisperKeyboard, DEBUG host `-keyboard-spike` / `-mic-probe` in `App/KeyboardSpikeView.swift`).
  Simulator result: keyboard registers (pluginkit), shows without taps (AppleKeyboards pref + ConnectHardwareKeyboard=false),
  `textDocumentProxy.insertText` lands in the host field; inside the extension AVAudioSession(.record) + AVAudioRecorder
  start with no error (perm=granted, record=true, ~100 KB in 3 s) and HTTPS works even with fullAccess=false.
  NOT answered: the audio is digital silence (-120 dB) in the extension AND in the app control (`-mic-probe`), so the
  simulator mic is dead here (CoreAudio '!hog' error; maybe Mac TCC for Simulator). The simulator also does not enforce
  the keyboard sandbox (network without Full Access), so only a real iPhone can say whether in-place recording works.
  Repro: build, `simctl install`, set `.GlobalPreferences AppleKeyboards` = (com.game.whisper.keyboard, en_US…), reboot sim,
  `simctl launch com.game.whisper -keyboard-spike`, read `log stream` for "SPIKE".
- PENDING (owner, 5 Dec): no iPhone; will test the spike on an **iPad** after returning from Japan (date not given).
  Owner steps: plug in + Trust, Developer Mode, Xcode → Settings → Accounts → add free Apple ID; then the lead builds
  to the iPad. Check iPadOS ≥ 18 (deployment target) first. Mac has no Apple signing identity yet (only Perch Local Signing).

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
| 10 iOS app | 1; 850 s | whole app in one go (recorder, Keychain, settings, UI, xcstrings EN/TH, DEBUG hooks); once compiled it ran end-to-end on the simulator: Thai clip → ElevenLabs → text in the result card | 3 compile errors (main-actor static call from a nonisolated default arg; `SecureField` prompt must be a String; `self` captured before init) and a logic bug in its own DEBUG key hook (file name built from the Keychain account); all lead-fixed in 4 one-line edits. Cannot build, so expected |
| 08 Android timeout msg | 1; with 09 | `Timeout` failure + provider-named message in EN/TH; 115/115 tests | — |
| 09 iOS WhisperCore | 1; 3200 s for 08+09 (machine under post-restart load) | 59 Swift tests, 5/5 stable runs, 6/6 lead mutants killed, no wall-clock sleeps; sandbox blocks `swift test` (sandbox-exec) so Pi ran nothing, yet tests passed first time; wrote TESTING.md + a 146-line NOTES with the traps it found | 3 harmless lock() warnings in tests (Swift 6 mode would error) |
| 07 settings gear + scribe_v2 | 1; 160 s | gear top-right, 48 dp target aligned with enter key, disabled while busy; default scribe_v2 (saved values untouched); 112/112 tests | — |
| 06 keyboard polish | 1; 190 s | mic round while held (chord at 10% = 59.5 vs circle 59.7 dp), waveform full width centred (18.1/18.1 dp gaps), bigger space icon, 112/112 tests; honestly reported the 216 dp target as unreachable with its arithmetic | height 232 dp vs 216 target — target was the lead's arithmetic error (rows sum to 232), not Pi's |
| 05 Gemini STT | 1; 320 s | provider switch, per-provider key/model, request mirrors Mac, billing→Quota, provider name in messages; 104/104 tests; 3/3 lead mutants killed | test used `\f` (not a Kotlin escape) → unit-test compile failed; lead fixed (`\u000C`) |
| 04 UI | 1; 200 s | layout met every measured target (52 dp keys, equal gaps, 96 dp centred mic), light/dark tokens, icons, waveform, settings cards | mic icon too small; settings scrolled under status bar (`clipToPadding=false`) |
| 01 skeleton | 3 (01 + fix 02 + fix 03); 400+160+100 s | 43 files/3.3k lines in 400 s, $0.03; build files right; all code compiles first try; good NOTES/QUESTIONS; 2 of 3 named mutations bite | 12/15 controller tests wrong (clock never advanced) though it said it checked them; quota check on 2xx (lead's ambiguous spec); Save key can crash; round 2 tests still wrong (coroutines-test virtual time) until given the exact cause+recipe. Pattern: prod code accurate, tests it cannot run are its weak spot |

## 9 Dec: keyboard spike on a REAL iPad Air 5 (iPadOS 27.2.1, free Apple ID, team in Xcode)
- Build/sign: `xcodebuild ... -destination id=<UDID> -allowProvisioningUpdates DEVELOPMENT_TEAM=2698T6WAPL` then
  `xcrun devicectl device install app`. Owner must Trust the developer (needs internet, VPN off) and add the keyboard.
- PrimaryLanguage th-TH made iPadOS hide the keyboard in the globe menu (merged with system Thai) → use en-US.
- Result with Full Access ON, mic permission granted: AVAudioSession(.playAndRecord) activates, but
  `AVAudioRecorder.record()` = false (0 bytes) and `AVAudioEngine.start()` fails with error 2003329396 ('what').
  insertText works, HTTPS works (needs Full Access). => IN-PLACE RECORDING IS BLOCKED in the keyboard extension.
- Decision for v2: Wispr "Flow session" pattern: keyboard mic → open the app (URL / `extensionContext.open` is not available to
  keyboards: use the responder-chain `openURL` workaround or have the user tap) → app records (audio background mode) →
  app writes transcript to App Group / shared store → keyboard inserts it. Open question: free Apple ID + App Group.
- 9 Dec spike 2 on the iPad (free Apple ID): PROVEN loop = keyboard mic → responder-chain `openURL:options:completionHandler:`
  (the old `openURL:` is a no-op) opens the app via URL scheme → app starts AVAudioEngine (UIBackgroundModes audio) and keeps
  running in the background (mic age 82 s+ while the user was in another app) → app serves state on 127.0.0.1 (free Apple ID
  has NO App Groups: profile mismatch; localhost worked with Full Access) → keyboard polls and `insertText` puts the app's
  text in the host field ("ทดสอบจากแอป #1 (mic เปิดมา 5 วิ)" seen by the owner).
  Open: mic peak showed -120 dB (digital zero) while backgrounded — unclear if silence or a bug (spike now prints frames/fmt);
  how long iOS keeps the app alive; auto-return to the host app (owner swipes back by hand now); App Group/paid account for v2.
- 9 Dec 13:41 brief 11 (iOS keyboard v2) tested by the owner on the iPad: Thai dictation correct, inserted by the keyboard,
  second tap while the app is warm does NOT bounce (talks straight away), keyboard height OK in portrait and landscape.
  Lead fixes: keyboard target needed `package: WhisperCore`; two "self before init" errors (KeyboardHost, AppModel).
  Pi: 1 round, ~$0.18, 96 Swift tests (37 new, 27/27 mutants killed by Pi's own run), could not build.
  Open: hold-to-talk option (owner asked; options 1 hybrid tap/hold, 2 hold only, 3 keep tap), idle/background lifetime (5, 10 min),
  copy "Hold nothing: tap, speak, tap." under the mic is odd, auto-return to the host app impossible (swipe back by hand).

## Brief 12 — Android tap to talk (2026-12-11)
- whisper-pi, 2 rounds: round 1 left 5/121 tests failing (not run before reporting) and cancelled the take on field switch (onFinishInput, lead removed). Round 2 fixed the tests (test file only).
- Lead verified: 121/121 pass, assembleDebug OK. Installed on a Galaxy S25 Ultra (wireless adb) on 2026-12-12; owner confirmed tap start/stop works ("ใช้ได้แล้ว").

## iPad: mic stuck after long uptime (2026-12-12)
- Symptom: keyboard bounce screen "Whisper could not open the microphone", main screen "Microphone is busy", keyboard recording with no waveform; orange mic dot stayed on and Control Center named Whisper itself.
- Device log (devicectl launch --console): `engine.start failed ... kAUStartIO` (1852797029 'nope'), then `Session activation failed` (560557684 '!int') on every tap. Audio code had not changed since 5e73bee (9 Dec), and it worked the day before.
- Fix that worked: restarting the iPad. Hardening shipped: a failed engine start now stops and resets the engine (a half-open engine kept the mic), the main-screen recorder uses `.playAndRecord` + `.mixWithOthers` like the keyboard's, the warm mic reopens itself after an audio interruption / configuration change, and the calm screen shows the failure reason.
- Not proven: that the hardening prevents a repeat (could not reproduce on demand). If it recurs: read the reason line on the calm screen, check Control Center for which app holds the mic, restart the iPad.
- How to get a device log: `xcrun devicectl device process launch --device <udid> --terminate-existing --console com.game.whisper` (device must be unlocked; add `print` and `setvbuf(stdout, nil, _IOLBF, 0)` temporarily, stdout to a pipe is block-buffered).

## iOS: keyboard bounced to the app every tap until the app was relaunched (2026-12-12)
- Symptom: tap the keyboard mic -> app "Whisper keyboard is ready" page; go back with the status-bar link, tap again -> bounced again, until Whisper was force-quit and reopened.
- Cause (from code, not reproduced): `KeyboardBridge` bound its loopback `NWListener` once at launch and only logged a failure/cancel, so a listener iOS cancelled while the app was suspended stayed dead and the keyboard got no answer.
- Fix: rebind on `.failed`/`.cancelled`, when the scene becomes active, and on every `whisper://record`. Owner: "น่าจะได้แล้ว" (probably fixed) after a day of use on the iPad.
- Check if it recurs: bounce loop again -> run the app with `devicectl ... --console` and look for `bridge listener failed` / `bridge listening` lines (os_log category `bridge`).

## iOS: video/music went silent in headphones while the mic was warm (2026-12-12)
- Symptom: with (Bluetooth) headphones connected, YouTube/Netflix had no sound until the keyboard app was closed.
- Cause: audio session was `.playAndRecord` + `.mixWithOthers` + `.defaultToSpeaker` with no Bluetooth option; `.playAndRecord` does not route output to A2DP headphones unless `.allowBluetoothA2DP` is set, so output fell back to the built-in speaker while the mic was open (up to 5 min after a take).
- Fix: add `.allowBluetoothA2DP` in `WarmRecorder` and `AudioEngineRecorder`. Input stays the device's built-in mic (no HFP, so headphone audio quality is not degraded).
- Verified by the owner: watching football on a streaming app while dictating, sound stayed on. Not tested: other headphone types (wired, AirPods).
