# Brief 04 — keyboard + settings UI (for whisper-pi)

The owner tried the app on a real phone (Galaxy S25 Ultra, Android 17). Dictation works. The owner's verdict on
the screen: "a bit ugly". See `docs/mobile/owner-screenshot-20261130-1214.jpg`. Problems seen there:
1. "GLOBE" wraps to "GLO/BE" and has no key background, unlike the others.
2. Every key is flat grey text: no icons.
3. Key sizes are uneven: MIC is wide, SPACE floats, DEL has no background.
4. No clear state while recording or transcribing.

Write only under `android/`. Do NOT touch `AndroidManifest.xml` or `res/mipmap-*` (the lead added the launcher
icon). No new dependencies: Material 3 *look* built with platform Views, shapes and colour tokens, not the
Material Components library. Keep every existing unit test passing. You cannot run them, so keep production logic
untouched except where this brief says.

## Keyboard layout (dp, portrait)

```
┌──────────────────────────────────────────────────────────┐  bg = surface
│  ▁▃▅▇▅▃▁▂▄▆▄▂   status row (40dp): waveform / text       │  padding 12dp sides, 8dp top
│                                                          │
│                      ╭──────────╮                        │
│                      │   🎤     │  mic 96dp circle         │  level ring behind it
│                      ╰──────────╯                        │
│                 Hold to talk  (hint, 12sp)               │
│                                                          │
│  [ 🌐 ]  [        ␣ space        ]  [ ⌫ ]  [ ⏎ ]         │  bottom row 52dp, gaps 8dp
└──────────────────────────────────────────────────────────┘  bottom padding 8dp
```
- Total height about 240dp + system nav inset. The IME window handles the nav inset. Do not hard-code it.
- Bottom row weights: globe 1, space 3, backspace 1, enter 1. **Equal 8dp gaps** (use margins on each key, not padding inside). Every key: 52dp high, 14dp corner radius, filled `key` colour, icon 24dp centred, no text label on icon keys. Space shows a 24dp space-bar icon. Touch target ≥ 48dp everywhere.
- Mic: 96dp circle, centred horizontally, 16dp above the hint. The level ring is a 96dp circle `View` *behind* the mic, colour `primary` at 25% alpha. During recording its scaleX/Y = `1.0 + 0.35 * level` (animate ~80 ms).
- Status row 40dp: shows exactly one of: waveform (recording), small indeterminate spinner + text (transcribing/cleaning), message text (tappable as now), or empty (idle).

## States
| State | Mic | Status row | Hint |
|---|---|---|---|
| Idle / Inserting | `primary` fill, `onPrimary` mic icon | empty | "Hold to talk" / "กดค้างเพื่อพูด" |
| Recording | `recording` fill, scale 1.06, ring follows level | `WaveformView` (bars of the last ~32 levels, newest on the right) | "Release to send" / "ปล่อยเพื่อส่ง" |
| Transcribing / Cleaning | `primary` at 50% alpha, not pressable | spinner + existing status text | hidden (keep its height) |
| Message | as Idle | message text, error colour; tap behaviour unchanged | as Idle |

`WaveformView`: a small custom `View` that draws rounded vertical bars from a `LevelHistory` (pure Kotlin ring buffer of
floats, capacity 32, `push(level)`, `values(): FloatArray` oldest→newest). Bar width 3dp, gap 2dp, centred vertically,
min bar height 2dp, colour `primary`. Feed it from the `Recording(level)` states you already collect, and clear it when
recording starts.

## Colours (Material-3-style tokens, follow system light/dark)
`res/values/colors.xml` (light) and `res/values-night/colors.xml` (dark), same names:
| token | light | dark |
|---|---|---|
| `surface` (keyboard bg) | #F4F2EA | #1C1A17 |
| `key` | #E7E1D4 | #2F2C27 |
| `key_pressed` | #D9D1C0 | #3D3933 |
| `on_key` (icons, text) | #2B2520 | #EDE8DD |
| `primary` (mic) | #CD6F4D | #E08A68 |
| `on_primary` | #FFFFFF | #1C1A17 |
| `recording` | #B4512F | #F0A07F |
| `error_text` | #A3341B | #FFB4A1 |
| `hint_text` | #6B625A | #A89F94 |
Key backgrounds are `<selector>` drawables (pressed → `key_pressed`) with ripple on API 26+ (`<ripple>` with the shape as mask).
Keep the old colour names working or update all references.

## Icons
Vector drawables, 24dp viewport 24: `ic_mic`, `ic_globe` (Material "language"), `ic_backspace`, `ic_return`
(Material "keyboard_return"), `ic_space_bar`. Use the standard Material Symbols/Icons path data. Tint with `on_key` /
`on_primary` through `android:tint` or `ImageButton` `app`-free `android:tint`. Use `ImageButton`s for icon keys.
Every icon key needs a `contentDescription` string in EN and TH: "Switch keyboard" / "เปลี่ยนคีย์บอร์ด",
"Microphone" / "ไมค์", "Space" / "เว้นวรรค", "Delete" / "ลบ", "Enter" / "ขึ้นบรรทัด".

## Behaviour additions
- Backspace long-press repeats: first repeat after 400 ms, then every 60 ms, stop on UP/CANCEL. Selection deleting stays as it is.
- Haptic `KEYBOARD_TAP` on every key down (mic already has it).

## Settings screen
- Fix edge-to-edge: content currently draws under the top bar (targetSdk 35 on Android 15+). Apply window insets
  (`systemBars | displayCutout | ime`) as padding to the root scroll container with `setOnApplyWindowInsetsListener`.
- Restructure into 3 numbered setup steps, each a rounded card (16dp radius, `key` colour bg, 16dp padding) with a
  status mark that is refreshed in `onResume`: ① Microphone (✓ allowed / button "Allow microphone") ② Keyboard
  (✓ enabled / button "Enable Whisper keyboard", plus "Choose keyboard") ③ ElevenLabs key (✓ saved / field + Save).
  Then a "Language" card, then an "Advanced" card (model id; clean-up block still disabled "coming soon").
- Same colour tokens. Background `surface`, text `on_key`. Use `Theme.DeviceDefault.Light` for light and
  `Theme.DeviceDefault` for dark (theme in `values/themes.xml` + `values-night/themes.xml`), and point the manifest
  theme at it. **This one manifest attribute is the exception: tell the lead the theme name and the lead sets it.**

## Tests
- New `LevelHistoryTest` (JVM): capacity, order oldest→newest, overwrite when full, clear.
- All existing tests unchanged and passing.

## The lead will check (so you know the bar)
One incremental `assembleDebug`, install on the S25 Ultra, screenshots in light and dark (`cmd uimode night yes/no`),
and `uiautomator dump` bounds converted to dp: mic 96±2dp and horizontally centred (±2dp), bottom keys all 52±2dp
high and ≥48dp wide, gaps equal (±1dp), no text clipped, and the Settings title not covering content.

## Reply with
Changed and new files; the theme name for the manifest; for `LevelHistoryTest` the production line each test would catch.
