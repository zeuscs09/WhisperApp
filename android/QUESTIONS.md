# QUESTIONS — brief 01 (android skeleton)

Open doubts. No blockers; each has a working default in the code, noted with what I chose.

1. **`method.xml` subtype locale.** The brief only requires one `<subtype imeSubtypeMode="keyboard">`. I
   added `android:imeSubtypeLocale="th_TH"` and `android:label="@string/subtype_label"` so the keyboard shows
   a readable name in the picker. If the lead wants a language-neutral single subtype, drop the locale or use
   `"auto"`. Chosen default: `th_TH` (owner's primary language), label from strings.

2. **No launcher icon.** `AndroidManifest.xml` has **no** `android:icon`. The brief requires no binary assets
   and `-o` forbids creating PNGs I cannot verify. Consequence: the launcher entry shows the default Android
   robot icon and AAPT is happy. If the lead wants the paper-cut mic, it must be added as `res/mipmap-*/` by
   whoever can run aapt. Default: no icon attribute at all (removed `@mipmap/ic_launcher`).

3. **`<Switch>` in the settings layout.** Spec 2.6 says "switch"; `android.widget.Switch` is what I used
   (AppCompat/Material are out of scope, `SwitchCompat` needs AppCompat). It is enabled="false" per the brief
   ("show them disabled with coming soon"). If the lead prefers `SwitchMaterial`, that adds a dependency we
   are not allowed to add.

4. **Status-line tap targets.** The brief gives the IME a status line and tap-to-paste. I made the whole
   status `TextView` clickable and dispatch by `UiMessage`: `TAP_TO_PASTE` → commit; `NO_MIC_PERMISSION` and
   `MISSING_KEY` → open SettingsActivity. `MISSING_KEY` opening Settings is my addition (spec 2.5 only says
   the mic-permission message taps to Settings). If unwanted, remove the `MISSING_KEY` branch in
   `WhisperImeService.handleMessageTap`.

5. **`onFieldChanged` on every `onStartInput`.** Spec 2.3 step 7 says "a different field / `onFinishInput`".
   I compare `EditorInfo.fieldId` + `packageName` and also call `onFieldChanged()` unconditionally in
   `onFinishInput`. Risk: some apps send `onFinishInput`/`onStartInput` for the *same* field (e.g. after a
   dialog), which would drop a pending "tap to paste" text and force the user to re-record. Alternative:
   only clear pending text when the package/fieldId really changed. Chosen default: follow the brief literally.

6. **`AndroidAudioRecorder` + `MAX_MS`.** The recorder stops capturing its own read loop at 120 s but the
   *controller* still waits for `ACTION_UP` to call `stop()` and send the audio. The spec says "120 s limit hit
   → stop and transcribe what was recorded". Today, if the user keeps holding the mic past 120 s, capture
   stops silently and the transcription only begins when they release. If the lead wants auto-transcribe at
   120 s, the recorder needs a callback (extra API on the interface, not in the brief). Default: capture caps,
   flow continues on release.

7. **Language sent to the polish step.** `CleanupClient.clean(text, language)` receives the same `Language`
   enum as STT (Auto/Thai/English). Brief 2 can decide whether Auto means "send no language hint".

8. **`UiMessage.HTTP_ERROR` code plumbing.** The brief says "`Http` code travels as a field" — but `UiMessage`
   is an enum, and enums cannot carry per-instance data. I put `httpCode: Int?` on
   `DictationState.Message` instead. The enum stays a plain enum. If the lead prefers a wrapper type, that is
   a small refactor of `DictationState.Message` + `WhisperImeService.messageText`.

9. **`SecretStore.KEY_CLEANUP`** exists for brief 2 but no clean-up client reads it yet.

10. **`Imes.IME_ID` string** is `"com.game.whisper/.ime.WhisperImeService"`, which matches the manifest. Nothing
    uses it yet (Settings only checks "any enabled IME whose package is ours"). Kept for later exact matching.
