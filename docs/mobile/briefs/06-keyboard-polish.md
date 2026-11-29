# Brief 06 — keyboard polish after the owner's second try (for whisper-pi)

Owner (30 Nov 12:26), after typing real messages with the keyboard: "it keeps getting prettier, adjust the screen once
more". Screenshots: `docs/mobile/owner-screenshot-20261130-1226-idle.jpg` and `-recording.jpg` (the tool bar at the
bottom of the idle shot is Android's screenshot tool, not ours). Write only under `android/`. UI only: do not change
dictation logic, STT clients or Settings. Keep every test passing.

## Must change
1. **The mic is clipped while held.** In the recording shot the circle has flat top, bottom, left and right edges. The mic
   (scale 1.06) and the level ring (scale up to 1.35) sit in a 96dp-high container, so anything scaled past 96dp is
   cut off. Fix: make the mic container large enough for the largest scale. With the new limits below, that is
   96 × 1.15 ≈ 112dp square. Keep the mic 96dp, centred in it. Also lower the ring range to `1.0 + 0.15 * level` and
   the pressed mic scale to 1.04. Do NOT fix this with `clipChildren=false` alone, because then the ring draws over
   the hint and the status row.
2. **The waveform starts at the middle and runs right.** It only draws as many bars as it has history, right-aligned.
   It should always fill the full width of the status row, centred, with equal side padding:
   - bar count = `floor((width - paddingStart - paddingEnd + gap) / (barWidth + gap))`, recomputed in `onSizeChanged`;
     centre the whole bar block (any spare pixels split evenly left/right);
   - `LevelHistory` capacity follows the bar count (add `resize(capacity)` that keeps the newest values; test it);
   - slots without history draw at the minimum height (2dp), so a flat dotted line shows across the full width the
     moment recording starts, and real levels scroll in from the right.
3. **Space icon too small.** Make the space-bar glyph render about 32dp wide (e.g. `fitCenter` with padding tuned for
   the 52dp key height, or a wider vector). The other icons stay 24dp.
4. **Too much empty space above the mic; reduce the keyboard height.** Status row 40 → 32dp, no extra top margin above
   the mic container, hint 12sp with 4dp above it. Target total keyboard content height (excluding the system nav
   inset) **≤ 216dp**: 8 top + 32 status + 112 mic + ~20 hint + 8 + 52 keys + 8 bottom − overlap. If it doesn't fit,
   shrink spacing, not the 52dp keys or the 96dp mic.

## Tests
- `LevelHistoryTest`: add `resize` tests (grow keeps everything, shrink keeps the newest N, order stays oldest→newest).
- No other test changes.

## The lead will measure on the phone
Recording state captured mid-hold (`input motionevent DOWN/UP`): the mic circle must be round at max scale (no flat
edges), and the waveform must span the status row width with left and right gaps equal (±2dp). Idle: keyboard content
height ≤ 216dp; keys still 52dp; mic still 96dp and centred.

## Reply with
Changed files, the final dp heights of each row, and the production line the new `resize` tests would catch.
