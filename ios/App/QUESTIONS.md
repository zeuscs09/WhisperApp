# QUESTIONS — brief 11 (iOS keyboard)

1. **`requiredInterfaceType = .loopback` (untested on the iPad).** The spike's listener
   was `NWListener(using: .tcp)`, and the keyboard (Full Access) reached it. I added the
   loopback restriction because the brief asks for loopback-only. If the keyboard gets
   `noAnswer` while the app still answers Safari/`curl` on the iPad, delete that one
   line in `App/KeyboardBridge.swift` — the listener is then plain TCP, still bound to
   `127.0.0.1`-only clients (the keyboard asks `127.0.0.1`), just not enforced by
   Network.framework. Say which you want and I will change it in the reply round.

2. **`-keyboard-host` name.** I kept the brief's argument (`-keyboard-host`) for the
   DEBUG focused-`TextField` screen and deleted `-keyboard-spike` and `-mic-probe`.
   `AutoRun` (`-autorun`) still works on the main screen only — the keyboard host screen
   has no autorun.

3. **One `DictationController` per mode.** The keyboard flow gets its own controller and
   `WarmRecorder` inside `KeyboardHost`; the main screen keeps `AppModel`'s. Sharing one
   would mean switching recorders inside a live controller, which the core does not
   support (it reads `recorder.maxDuration`/`level` throughout a take). The model
   suspends the warm path before a main-screen take. If you would rather have a single
   controller with a swappable recorder, that is a `WhisperCore` change (a brief 12),
   not a keyboard change.

4. **`whisper://stop` has no keyboard button.** The brief lists it, so `AppModel`
   handles it, but nothing in the keyboard opens it (the keyboard cannot close the app
   and does not need to: the × cancels the take and the mic idles out after 5 min).
   Tell me if there is a UI you want for "close the mic from the keyboard"
   (e.g. long-press the ×).

5. **Result expiry is 60 s from *publication*, not from the last poll.** A result the
   keyboard never acks (keyboard dismissed mid-transcription) disappears after a minute
   and will not be typed later. The brief says "60 s"; if you want 60 s **from the
   last poll** instead, that is a two-line change in `BridgeResults.pending`.

6. **A fresh result from a dead app is not shown.** `KeyboardUiState` puts the stale
   check (3 s heartbeat) ahead of the message/result branches, so nothing from a
   suspended app is displayed; the next tap bounces to it and the result is served
   again. The tests pin this (`testAFreshMessageFromADeadAppDoesNotShow`). If you would
   rather show a result even from a stale answer, it is one reorder.

7. **Settings cannot deep-link to the keyboard page.** The card is text only, with the
   exact path. iOS has no public URL for "keyboards"; the best available is the app's
   own settings page, which would not help.

8. **`App/Info.plist` is hand-edited** (the scheme change). XcodeGen adds missing keys to
   an existing `path:` plist but does not rewrite values, so the two must stay in step —
   they are (`whisper` in both places).
