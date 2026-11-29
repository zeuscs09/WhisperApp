# Brief 01 — Android skeleton (for whisper-pi)

Read first: `docs/MOBILE-SPEC.md` (sections 2.1–2.7). This brief implements part of it. The spec wins if they disagree; if unsure, write the question in `android/QUESTIONS.md` and carry on with the rest.

## Rules
- Write ONLY under `android/`. Do not touch anything else in the repo.
- You cannot run Gradle. Write code that compiles by reading carefully: check every import, every override signature against the Android API 35 docs you know, every Gradle DSL line.
- Do not add dependencies beyond spec 2.1. Do not create a Gradle wrapper jar (the lead generates it). DO write `android/gradle/wrapper/gradle-wrapper.properties` with `distributionUrl=https\://services.gradle.org/distributions/gradle-8.12-all.zip`.
- No API keys, no real URLs other than the ElevenLabs endpoint in the spec.
- Kotlin style: small files, one public type per file, no `!!`, no `GlobalScope`.

## Deliverables
```
android/
  settings.gradle.kts            rootProject.name = "WhisperAndroid", include(":app"), google()+mavenCentral()
  build.gradle.kts               plugins apply false (AGP 8.7.3, Kotlin 2.0.21)
  gradle.properties              android.useAndroidX=true, kotlin.code.style=official, org.gradle.jvmargs=-Xmx2g
  gradle/libs.versions.toml      versions from spec 2.1 only
  gradle/wrapper/gradle-wrapper.properties
  .gitignore                     .gradle/, build/, local.properties, *.iml, .idea/
  app/build.gradle.kts           namespace/applicationId com.game.whisper, sdk 26/35/35, JVM 17, buildFeatures.buildConfig=false
  app/src/main/AndroidManifest.xml
  app/src/main/res/xml/method.xml
  app/src/main/res/layout/keyboard.xml, activity_settings.xml
  app/src/main/res/values/strings.xml, values-th/strings.xml
  app/src/main/java/com/game/whisper/...   (files below)
  app/src/test/java/com/game/whisper/...   (tests below)
  NOTES.md                       what you did, what you are unsure about, anything left undone
```

### Manifest
- Permissions: `RECORD_AUDIO`, `INTERNET`.
- `SettingsActivity`: launcher (MAIN/LAUNCHER), exported=true.
- `WhisperImeService`: `android:permission="android.permission.BIND_INPUT_METHOD"`, exported=true, intent-filter `android.view.InputMethod`, `<meta-data android:name="android.view.im" android:resource="@xml/method"/>`.
- `method.xml`: `settingsActivity` = `com.game.whisper.SettingsActivity`, one `<subtype>` with `imeSubtypeMode="keyboard"`, label from strings. (If you believe a different subtype setup is correct, explain in NOTES.md.)

### Kotlin (package `com.game.whisper`, sub-packages allowed: `audio`, `stt`, `core`, `ime`, `settings`)
1. `audio/WavEncoder` — `fun encode(pcm: ShortArray, sampleRate: Int = 16000): ByteArray` (mono, 16-bit, little-endian, 44-byte header).
2. `audio/AudioRecorder` interface: `start(): Boolean` (false if mic unavailable), `stop(): ShortArray`, `val level: Float`, `val elapsedMs: Long`. Plus `audio/AndroidAudioRecorder` implementing it with `AudioRecord` (16 kHz, MONO, PCM_16BIT, read loop on its own thread, 120 s cap, RMS level).
3. `stt/SttResult` sealed: `Text(String)`, `Empty`, `Failure(SttFailure)`. `stt/SttFailure` sealed/enum per spec 2.4 table (`Http` carries the code).
4. `stt/HttpTransport` interface: `fun post(url: String, headers: Map<String,String>, body: ByteArray, connectTimeoutMs: Int, readTimeoutMs: Int): HttpResponse` (`HttpResponse(code: Int, body: ByteArray)`), throws `IOException`. `stt/UrlConnectionTransport` implements it with `HttpURLConnection` (reads error stream for non-2xx).
5. `stt/SttClient` interface: `suspend fun transcribe(wav: ByteArray, language: Language): SttResult`.
6. `stt/ElevenLabsSttClient(transport, keyProvider: () -> String?, modelId: () -> String)` — builds the multipart request exactly per spec 2.4, maps responses per the table. Parse JSON with `org.json.JSONObject` (on-device) — BUT `org.json` is stubbed in JVM unit tests, so put the parsing behind `stt/TranscriptParser` that does NOT use org.json (a minimal, correct extraction of the top-level string field `text`, handling `\"`, `\\`, `\n`, `\uXXXX` escapes incl. Thai). Explain your parser choice in NOTES.md.
7. `core/Language` enum: `AUTO`, `THAI`, `ENGLISH` with `elevenLabsCode: String?` (`null`, `"tha"`, `"eng"`).
8. `core/DictationState` sealed: `Idle`, `Recording(level)`, `Transcribing`, `Cleaning`, `Inserting`, `Message(msg: UiMessage, pendingText: String? = null)`. `core/UiMessage` is an enum (one value per status-line text in spec 2.4/2.5, plus `NO_SPEECH` and `TAP_TO_PASTE`); `Http` code travels as a field. The IME maps `UiMessage` to string resources, so the controller has no Android types.
9. `core/DictationController(recorder, stt, cleanup: CleanupClient?, textSink, scope, clock)` — `onMicDown()`, `onMicUp()`, `onFieldChanged()`, `state: StateFlow<DictationState>`; rules from spec 2.3 (0.3 s discard, clean-up failure falls back to raw text, wrong-field → pending text). `textSink` is an interface (`insert(text: String)`, `charBeforeCursor(): Char?`) so the controller has no `InputConnection`.
10. `core/CleanupClient` interface only (`suspend fun clean(text: String, language: Language): String?`). No implementation yet.
11. `settings/SecretStore` interface (`get/put/clear(name)`) + `settings/KeystoreSecretStore` (AndroidKeyStore, AES/GCM/NoPadding, 256-bit key alias `whisper_secrets`, random IV stored with ciphertext, Base64 in SharedPreferences `whisper_secrets`).
12. `settings/AppSettings` — language, cleanup flag, model ids in plain SharedPreferences.
13. `ime/WhisperImeService` — inflates `keyboard.xml`, wires MIC (hold via `OnTouchListener`), SPACE, BACKSPACE (`deleteSurroundingText(1,0)`, long-press repeat not needed), ENTER (`sendDefaultEditorAction`/newline per `EditorInfo`), globe (`switchToNextInputMethod(false)` falling back to `InputMethodManager.showInputMethodPicker()`), status line, mic-permission check. Collect controller state on the main thread; cancel its scope in `onDestroy`.
14. `SettingsActivity` — spec 2.6 minus the clean-up fields (show them disabled with "coming soon"). Requests `RECORD_AUDIO` with `requestPermissions`.

### Unit tests (JUnit 4, `kotlinx-coroutines-test`, JVM only)
- `WavEncoderTest`: header bytes (RIFF size, fmt chunk 16/1/1/16000/32000/2/16, data size), sample order little-endian.
- `ElevenLabsSttClientTest` with a fake transport: URL; `xi-api-key` header; `model_id`, `tag_audio_events=false`, file part with filename + content type; `language_code` present for THAI (`tha`) and ENGLISH (`eng`), ABSENT for AUTO; every row of the failure table incl. quota wording on a 400 and on a 429; empty text → `Empty`; key missing → no HTTP call at all.
- `TranscriptParserTest`: Thai text, escaped quotes/backslashes/`\n`, `ส`, nested objects before `text`, missing `text`.
- `DictationControllerTest` with fakes and a virtual clock: happy path order of states and inserted text; leading space rule; &lt;0.3 s discard; STT failure → Error then Idle after 4 s; Empty → message then Idle after 1.5 s; clean-up throws/returns null → raw text inserted; field changed while transcribing → nothing inserted, pending text kept; mic unavailable → Error.

For each test file, also write in NOTES.md ONE concrete line of production code that, if broken, that test would catch (the lead will break it and check).

## Done when
All files above exist, NOTES.md lists open doubts, and you reply in the pane with: the file list, line counts, and your top 3 risks of compile errors.
