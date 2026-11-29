# QUESTIONS — brief 09

1. **`Connect timeouts are also SocketTimeoutException` vs URLSession.** `URLRequest`
   exposes a single `timeoutInterval`, so `URLSessionTransport` uses
   `max(connectTimeout, readTimeout)`. Both end up as `TransportError.timedOut` →
   `SttFailure.timeout`, which is what brief 08 asked for, but a *connect* timeout
   cannot be raised separately. Say if you want a shorter connect bound.

2. **`DictationController.state`.** The brief only specifies `onState`. I also expose
   `public private(set) var state` (kept in `setState`) because the SwiftUI app will
   read the current state when it appears, and the tests assert on it directly. It is
   assigned in exactly one place, together with `onState`, so the two cannot diverge.

3. **`waitUntilIdle()`.** An extra `public func` so tests can await the transcription
   and timer tasks that the controller starts itself. Harmless in the app; remove it if
   you prefer the exact brief surface.

4. **`tapToCopy` is never produced by the core.** `UiMessage.tapToCopy` exists because
   the brief lists it, but v1 always has a clipboard target (there is no busy field), so
   no failure path needs it. `quote`/`pendingText` logic from Android has no equivalent
   here — nothing waits for a field to become editable.

5. **`nominal` `DictationState` shape.** `message` carries `(UiMessage, provider?,
   httpCode?)` as positionals — the brief wrote it with labels. Positional avoids an
   argument-label mismatch with `Equatable` comparisons in tests; rename if you prefer
   labels.

6. **No `Cleaning` state.** The brief's `DictationState` omits it (Android has one for
   the AI clean-up). If brief 11+ adds clean-up to iOS, `DictationState` needs a
   `.cleaning` case and the controller a polish step.
