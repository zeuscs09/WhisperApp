# QUESTIONS — brief 10 (iOS app)

1. **`ios/project.yml` — nothing needed, I believe.** The target sources `App` as a
   folder, so new `.swift` files and `Localizable.xcstrings` are picked up with no edit.
   I did not touch it. If `xcodegen` needs `defaultLocalization` or a known-regions list
   for Thai, that is a one-line addition — please say and I will send it.

2. **`CFBundleLocalizations` / `CFBundleDevelopmentRegion`.** `project.yml` sets
   `INFOPLIST_KEY_*` for the generated Info.plist but nothing for localisation. The
   catalog should be enough (Xcode adds `CFBundleLocalizations` from the catalog at build
   time), but if the Thai strings do not appear on a Thai simulator, that is the first
   place to look.

3. **The mic button is disabled while transcribing** (`isTranscribing`), which also
   means the effect of the core's "`start()` while transcribing is ignored" rule is not
   reachable from the UI. Say if you would rather keep it enabled and let the core decide.

4. **Result card content.** It shows `lastResult` from `PasteboardSink` (the exact text
   that was copied). The brief's "after a result: text is copied to the clipboard
   automatically" is covered, but there is no re-read of the pasteboard: if the owner
   copies something else, the card still shows the last transcript. Fine for v1?

5. **`noSpeech` after a 0.3 s take with no audio.** On iOS the recorder returns `[]` only
   when nothing was captured at all (or the fake WAV is empty), which the core drops to
   `.idle` silently (no message). Android behaves the same. Nothing to do, just noting it.

6. **`AVAudioApplication.requestRecordPermission` has no `NSMicrophoneUsageDescription`
   fallback**: without the plist key the request fails and iOS kills the app. The key is
   in `project.yml` (`INFOPLIST_KEY_NSMicrophoneUsageDescription`) already — do not drop
   it when the Info.plist is regenerated.
