# Try Pim on your phone (Android / iPhone, early test builds)

Both apps send your voice to a speech-to-text service with **your own API key** (ElevenLabs or Gemini). Nothing else is uploaded.
Branches: `mobile/android` (Android keyboard), `mobile/ios` (iOS app + keyboard; contains the Android code too).

## Android
1. Needs: Android Studio (or JDK 17 + Android SDK 35), a phone with USB debugging on.
2. `git checkout mobile/android && cd android && ./gradlew assembleDebug`, then `adb install -r app/build/outputs/apk/debug/app-debug.apk`.
3. Open the Pim app: allow the microphone, enable the keyboard, paste your API key, pick the keyboard in any text field. Tap the mic, speak, tap again to send.

## iPhone / iPad
1. Needs: a Mac with Xcode, `brew install xcodegen`, a free Apple ID added in Xcode → Settings → Accounts, the device in Developer Mode.
2. `git checkout mobile/ios && cd ios && xcodegen generate`, open `Whisper.xcodeproj`, set your own Team on both targets (`Whisper` and `WhisperKeyboard` — the app now shows as "Pim"), run on the device.
3. A free Apple ID build expires after 7 days (re-run to reinstall). On the device: trust the developer, open Pim once (allow the microphone, save your API key), then Settings → General → Keyboard → Keyboards → add Pim → **Allow Full Access**. In a text field, switch to Pim and tap the mic.

Known limits: see `docs/MOBILE-STATE.md`. The iOS keyboard talks to the app over localhost (a free Apple ID cannot use App Groups), so treat it as a test build.
