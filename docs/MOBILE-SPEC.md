# Whisper mobile — spec v1 (Android first, iOS later)

Owner order 29 Nov 2026 (see `docs/MOBILE-PLAN-20261129.md`). Lead: `whisper` (Claude). Maker: `whisper-pi`.

## 1. Goal
Dictate Thai, English or mixed Thai-English into ANY text field on the phone, like the Mac app and like Wispr Flow:
hold a mic key → speak → release → text appears in the focused field.
Speech-to-text: **ElevenLabs Scribe** (better with Thai than Groq). Optional AI clean-up afterwards.

Not in v1: Play Store release, full QWERTY keyboard, history, dictionary, accounts, sync.

## 2. Android v1

### 2.1 Platform
- Kotlin, single module `:app`, package `com.game.whisper` (Android applicationId `com.game.whisper`).
- minSdk 26, targetSdk 35, compileSdk 35, JDK 17.
- Toolchain pinned to what is already in `~/.gradle` (disk is tight): Gradle 8.12, AGP 8.7.3, Kotlin 2.0.21.
- Dependencies, nothing else without asking: `androidx.core:core-ktx:1.13.1`, `org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1`;
  tests: `junit:junit:4.13.2`, `org.jetbrains.kotlinx:kotlinx-coroutines-test:1.8.1`.
  No AppCompat, Compose, OkHttp, Retrofit, Robolectric. HTTP = `HttpURLConnection`. UI = platform Views.

### 2.2 Components
| Component | Job |
|---|---|
| `WhisperImeService : InputMethodService` | The keyboard. Small view: hold-to-talk MIC key, SPACE, BACKSPACE, ENTER, SWITCH-KEYBOARD (globe), status line. |
| `SettingsActivity` | Launcher activity. API keys, language, clean-up on/off, mic permission button, "enable keyboard" shortcut to system settings. |
| `AudioRecorder` | `AudioRecord` 16 kHz mono PCM16 → WAV bytes in memory. Max 120 s, auto-stops. Exposes level 0..1 for the UI. |
| `WavEncoder` | Pure Kotlin: PCM16 samples → RIFF/WAVE bytes (44-byte header). |
| `SttClient` (interface) + `ElevenLabsSttClient` | Upload WAV, return transcript or a typed failure. |
| `CleanupClient` (interface) + `OpenAiCompatCleanupClient` | Optional text polish (brief 2+). |
| `DictationController` | State machine, no Android UI types, unit-testable. |
| `SecretStore` (interface) + `KeystoreSecretStore` | API keys encrypted with an Android Keystore AES-GCM key, ciphertext in SharedPreferences. (`EncryptedSharedPreferences` is deprecated — do not use.) |
| `Settings` | Plain SharedPreferences for non-secrets: language, clean-up flag, model ids. |

### 2.3 Flow
1. User enables the keyboard once (Settings → "Enable Whisper keyboard" opens `Settings.ACTION_INPUT_METHOD_SETTINGS`) and grants mic in `SettingsActivity` (an IME cannot ask for runtime permissions itself).
2. In any app, user switches to Whisper keyboard.
3. MIC key `ACTION_DOWN` → start recording (state RECORDING, key highlighted, level bar).
   `ACTION_UP`/`ACTION_CANCEL` → stop. Recording &lt; 0.3 s → discard silently (back to IDLE).
4. State TRANSCRIBING → `SttClient.transcribe(wav, language)` on a background dispatcher.
5. If clean-up is on and configured → state CLEANING → `CleanupClient.clean(text, language)`; on any clean-up failure use the raw transcript (never lose the user's words).
6. State INSERTING → `currentInputConnection.commitText(text, 1)`; add a leading space when the character before the cursor is a letter/digit (`getTextBeforeCursor(1, 0)`). Then IDLE.
7. If the input field changed (`onStartInput` with a different field / `onFinishInput`) before the result arrives: do not insert into the wrong field; keep the text and show "Tap to paste" on the status line, which commits it on tap.

### 2.4 ElevenLabs STT call
- `POST https://api.elevenlabs.io/v1/speech-to-text`, header `xi-api-key: <key>`, `multipart/form-data`:
  - `model_id` = setting, default `scribe_v1` (same as the Mac app; confirm the current model at the first live test),
  - `file` = `audio.wav`, `Content-Type: audio/wav`,
  - `language_code` = ISO 639-3: Thai `tha`, English `eng`; **omit the field for Auto** (Auto is the default: mixed Thai-English).
  - `tag_audio_events` = `false` (no "(laughter)" in the output).
- Timeouts: connect 15 s, read 60 s.
- 2xx: JSON `{"text": "..."}` → trimmed text. Empty text → `SttResult.Empty` (shown as "No speech heard"), NOT an error.
- Failure mapping (same idea as the Mac app's `STTFailure`):

| Condition | Failure | Status line EN / TH |
|---|---|---|
| no key saved | `MissingKey` | "Add your ElevenLabs key in Settings" / "ใส่ ElevenLabs key ในหน้าตั้งค่า" |
| 401 | `KeyRejected` | "ElevenLabs: key rejected" / "ElevenLabs: key ไม่ถูกต้อง" |
| non-2xx AND body mentions quota/credits/billing/payment (wins over the status rows below). Never check wording on 2xx: the transcript itself may say "credit card" | `Quota` | "ElevenLabs: out of credits" / "ElevenLabs: เครดิตหมด" |
| 429 | `RateLimited` | "ElevenLabs: too many requests" / "ElevenLabs: เรียกถี่เกินไป" |
| other non-2xx | `Http(code)` | "ElevenLabs: error &lt;code&gt;" / "ElevenLabs: ผิดพลาด &lt;code&gt;" |
| IOException / timeout | `Network` | "No internet connection" / "ไม่มีอินเทอร์เน็ต" |
| 2xx with unparseable JSON | `BadResponse` | "ElevenLabs: unexpected response" / "ElevenLabs: คำตอบผิดรูปแบบ" |

The key is never logged, never put in an exception message, never in the status line.

### 2.5 Errors outside STT
| Condition | Status line EN / TH |
|---|---|
| mic permission missing | "Allow microphone in Whisper settings" + tap opens `SettingsActivity` / "อนุญาตไมค์ในหน้าตั้งค่า Whisper" |
| `AudioRecord` fails to init / mic busy (call, other app) | "Microphone is busy" / "ไมค์ถูกใช้งานอยู่" |
| 120 s limit hit | stop and transcribe what was recorded right away, even if the finger is still on the key (the later ACTION_UP is ignored) |
| saving a key fails (Keystore error) | "Could not save the key" / "บันทึก key ไม่สำเร็จ"; keep the typed text in the field |
Errors stay on the status line 4 s; "No speech heard" 1.5 s.

### 2.6 Settings screen
- ElevenLabs API key (password field, "Saved ✓" when present, Clear button). Model id (text, default `scribe_v1`).
- Language: Auto (Thai + English) · ไทย · English.
- AI clean-up: switch (default OFF) + endpoint (default Groq `https://api.groq.com/openai/v1/chat/completions`), model (default `llama-3.3-70b-versatile`), key. Brief 2+.
- Buttons: "Allow microphone", "Enable Whisper keyboard", "Choose keyboard" (`InputMethodManager.showInputMethodPicker()`).
- UI strings in `res/values/strings.xml` (English) and `res/values-th/strings.xml` (Thai). No hard-coded user-visible text in Kotlin.

### 2.7 Testing
- JVM unit tests (`app/src/test`), no device: `WavEncoder`, ElevenLabs request building (multipart body bytes, headers, language field), response/failure mapping, `DictationController` transitions with fake recorder/STT/clean-up/clock, "wrong field" handling, short-recording discard.
- HTTP goes through a small `HttpTransport` interface so tests use a fake; no network in unit tests.
- Device/emulator tests: lead only, after disk allows (not tonight).

## 3. iOS (after Android works) — outline only
iOS keyboard extensions cannot use the microphone. v1: main app records (big button + Action button / Shortcut "Dictate with Whisper") → ElevenLabs → copies to clipboard and shows the text. v2: keyboard extension with a mic key that opens the main app via URL scheme, records, returns; the keyboard reads the result from an App Group and inserts it (Wispr Flow pattern). Keys in Keychain (shared access group for v2). Simulator first; a real iPhone needs the owner's Apple ID.

## 4. Open decisions (owner)
- Clean-up model: lead's default = OpenAI-compatible endpoint, Groq llama, OFF by default. Owner may prefer Typhoon (Mac app's default) — endpoint is configurable either way.
- Real-device testing: which Android phone.
