# Brief 05 — Gemini as a second speech-to-text provider (for whisper-pi)

Owner request (30 Nov): "add a Gemini option". The Mac app already has it. Mirror its request in
`Sources/GeminiAudioAPI.swift` and its failure mapping in `Sources/STTFailure.swift` (read both). Write only under `android/`.
Do not touch `AndroidManifest.xml` / `mipmap-*`. No new dependencies.

## Behaviour
- Settings gets a **Speech-to-text provider** choice: `ElevenLabs` (default) · `Gemini`. Each provider has its own
  key (separate `SecretStore` names) and model id field. Gemini default model `gemini-3.5-flash` (same as the Mac registry).
  Only the selected provider's fields are shown. The step-③ "key saved" check refers to the selected provider.
- The IME builds the `SttClient` for the selected provider **per dictation** (read settings at `onMicUp` time), so
  switching in Settings takes effect without restarting the keyboard.

## Gemini request (same as the Mac app)
- `POST https://generativelanguage.googleapis.com/v1beta/models/<model>:generateContent`
- headers: `Content-Type: application/json`, `x-goog-api-key: <key>` (never in the URL, never logged)
- body:
```json
{"contents":[{"role":"user","parts":[
   {"text":"<prompt>"},
   {"inline_data":{"mime_type":"audio/wav","data":"<base64 wav>"}}]}],
 "generationConfig":{"thinkingConfig":{"thinkingLevel":"minimal"}}}
```
- prompt = the Mac `transcriptionPrompt(language:)` text, English, with the language hint for AUTO / THAI / ENGLISH.
  Leave out the dictionary context: there is no dictionary on Android yet.
- Base64: `java.util.Base64.getEncoder()` (API 26+, works in JVM tests). Build the JSON with a small escaper
  (quote, backslash, control chars → `\uXXXX`). No `org.json` (it is stubbed in JVM tests).
- Timeouts as ElevenLabs (15 s / 60 s).
- Response: text = concatenation of `candidates[0].content.parts[*].text`, trimmed. Empty or no candidates → `Empty`.
  Write `stt/MiniJson.kt`: a small, strict recursive-descent JSON parser → `Map<String, Any?>` / `List<Any?>` / `String` /
  `Double` / `Boolean` / `null`, returning `null` on malformed input. Use it for Gemini. Leave `TranscriptParser` alone.

## Failures (Gemini)
| Condition | Failure |
|---|---|
| no key | `MissingKey` (no HTTP call) |
| non-2xx and body contains "billing" | `Quota` |
| 400 with `API_KEY_INVALID` in body, or 401, or 403 (without billing wording) | `KeyRejected` |
| 429 | `RateLimited` |
| other non-2xx | `Http(code)` |
| IOException | `Network` |
| 2xx not parseable | `BadResponse` |

The real case the owner hit on the Mac on 2 Nov: `403 PERMISSION_DENIED "There are issues with your billing
account..."` → must map to `Quota`. Put that exact body in a test.

## Provider name in messages
The status strings currently hard-code "ElevenLabs:". Make the provider-specific ones take the name as `%1$s`
(`status_key_rejected`, `status_quota`, `status_rate_limited`, `status_http_error` (`%1$s` + `%2$d`),
`status_bad_response`, `status_missing_key`), EN and TH. Carry the provider display name on
`DictationState.Message` (e.g. `providerName: String?`). For Gemini the quota message reads "Gemini: billing or quota
problem" / "Gemini: ติดปัญหา billing หรือโควตา". Keep `DictationController` free of Android types.

## Tests (JVM)
- `GeminiSttClientTest` with the fake transport: URL with model, `x-goog-api-key` header, key absent from URL and body,
  body JSON parses (use your MiniJson) with the prompt text, `mime_type` `audio/wav` and data = base64 of the wav; language
  hint differs for AUTO / THAI / ENGLISH; every row of the failure table, including the exact billing body above; multi-part
  text joined; no candidates → `Empty`; missing key → zero calls.
- `MiniJsonTest`: objects, arrays, nesting, all escapes incl. `\uXXXX` Thai, numbers, true/false/null, malformed → null.
- Existing tests: update only what the provider-name change forces, and say which.
- For each new test file, name the production line it would catch.

## Reply with
Changed and new files, and which existing tests you had to change and why.
