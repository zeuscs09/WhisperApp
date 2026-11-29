# Brief 07 — settings gear on the keyboard + Scribe v2 default (for whisper-pi)

Owner choice (30 Nov): a small gear icon at the top-right of the keyboard that opens Settings (option 1 of 3).
Write only under `android/`. Keep every test passing.

## 1. Gear button
- `ImageButton` `key_settings`, icon `ic_settings` (Material "settings" vector, 24dp viewport 24), tinted `on_key`
  at 70% alpha, no key background (transparent, with a borderless ripple), `contentDescription`
  "Settings" / "ตั้งค่า".
- Position: top-right corner of the keyboard, vertically centred on the 32dp status row, right edge aligned with the
  right edge of the enter key (12dp from the screen edge). It must not change any row height.
- Touch target ≥ 48×48dp: the view may be 48×48dp and overlap the mic container's empty top area. The mic container
  has 8dp of spare space above the mic, and the ring never reaches the corner. It must not overlap the mic circle at
  max scale. Check: corner of a 48dp box at the right edge versus a 112dp circle centred on the screen width.
- The waveform must stay centred: give `WaveformView` **equal** horizontal padding on both sides, wide enough to clear
  the gear (48dp + 4dp each side). Do not make it asymmetric.
- Tap → open `SettingsActivity` (same intent as the existing `showSettings()`). While the state is `Recording`,
  `Transcribing` or `Cleaning`, the gear is disabled (alpha 0.4, no action), so a stray tap cannot interrupt dictation.
- Haptic `KEYBOARD_TAP` on press, like the other keys.

## 2. ElevenLabs default model → `scribe_v2`
The lead checked on the owner's key that `scribe_v1`, `scribe_v2` and `scribe_v3` all return 200 with correct Thai,
and ElevenLabs docs list `scribe_v2` as the current batch model. Change the default (`ElevenLabsRequest.DEFAULT_MODEL`
and the settings default) to `scribe_v2`. If `AppSettings` has the user's own saved value, keep it unchanged: do not
migrate it. Update only the tests that assert the default.

## Reply with
Changed files, the gear's final bounds in dp relative to the keyboard (left, top, width, height), and which tests changed.
