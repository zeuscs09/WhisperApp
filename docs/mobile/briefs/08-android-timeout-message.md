# Brief 08 — a read timeout must not say "No internet" (Android, for whisper-pi)

Found tonight: Gemini sometimes takes 10–60+ s. When the 60 s read timeout fires, the keyboard shows "No internet
connection", which is wrong and sends the owner to check Wi-Fi. A timeout is its own failure. Write only under `android/`.
Keep every test passing. Branch is now `mobile/ios` (a superset of `mobile/android`): that does not change your work.

## Change
1. `SttFailure`: add `data object Timeout`. In `ElevenLabsSttClient` and `GeminiSttClient`, catch `java.net.SocketTimeoutException`
   **before** the general `IOException` and return `Failure(Timeout)`. Any other `IOException` still returns `Network`.
   (Connect timeouts are also `SocketTimeoutException`. That is fine: "took too long" is true for both.)
2. `UiMessage`: add `TIMEOUT`. `DictationController.showFailure` maps `Timeout` to it, carrying the provider name like the
   other provider-specific messages. Update every exhaustive `when` over `UiMessage` / `SttFailure` (the IME's
   `messageText` too) so it compiles.
3. Strings, EN and TH, with the provider as `%1$s`:
   - EN `"%1$s: took too long, try again"`  TH `"%1$s: ตอบช้าเกินไป ลองอีกครั้ง"`.
4. Tests: in both client tests, a fake transport that throws `SocketTimeoutException` gives `Timeout`, and one that throws a
   plain `IOException` still gives `Network`. In `DictationControllerTest`, an STT failure `Timeout` shows `TIMEOUT` with the
   provider name and clears to Idle after 4 s (copy the pattern of the existing failure test).

## Reply with
Changed files, and the production line each new test would catch if broken.
