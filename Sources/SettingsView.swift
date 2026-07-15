import SwiftUI

struct SettingsView: View {
    // Hotkey
    @State private var hotkeyConfig = HotkeyManager.shared.currentConfig
    @State private var isRecordingHotkey = false

    // Speech to text
    @State private var sttProviderID = STTSettings.providerID
    @State private var sttKey = ""
    @State private var sttModel = ""
    @State private var sttEndpoint = ""
    @State private var sttMsg = ""

    // A/B speech to text
    @State private var compareEnabled = STTComparisonSettings.isEnabled
    @State private var comparisonProviderID = STTComparisonSettings.providerID
    @State private var comparisonKey = ""
    @State private var comparisonModel = ""
    @State private var comparisonEndpoint = ""
    @State private var comparisonMsg = ""

    // Polish text
    @State private var polishProviderID = LLMSettings.providerID
    @State private var polishKey = ""
    @State private var polishModel = ""
    @State private var polishEndpoint = ""
    @State private var polishMsg = ""

    private var sttProvider: STTProvider { STTRegistry.provider(id: sttProviderID) }
    private var comparisonProvider: STTProvider { STTRegistry.provider(id: comparisonProviderID) }
    private var polishProvider: LLMProvider { LLMRegistry.provider(id: polishProviderID) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Whisper Settings")
                    .font(.title3).bold()

                hotkeySection

                Divider()

                sttSection

                Divider()

                polishSection

                Text("💡 Fix words the STT keeps mis-transcribing via Dictionary…")
                    .font(.caption2).foregroundColor(.secondary)

                Spacer(minLength: 0)
            }
            .padding(20)
        }
        .frame(width: 520, height: 640)
        .onAppear {
            loadSTTFields()
            loadComparisonFields()
            loadPolishFields()
        }
    }

    private var hotkeySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Global Hotkey", systemImage: "keyboard")
                .font(.subheadline).bold()

            HStack(spacing: 12) {
                Text("Shortcut:").font(.caption)
                HotkeyRecorderView(hotkey: $hotkeyConfig, isRecording: $isRecordingHotkey)
                    .frame(width: 180, height: 30)
                Button(isRecordingHotkey ? "Listening…" : "Change") {
                    isRecordingHotkey.toggle()
                }
                .disabled(isRecordingHotkey)
                Button("Reset") {
                    hotkeyConfig = .default
                    HotkeyManager.shared.updateConfig(hotkeyConfig)
                }
            }

            Toggle("Hold to talk (press & hold to record, release to stop)", isOn: $hotkeyConfig.isHoldMode)
                .font(.caption)
                .onChange(of: hotkeyConfig.isHoldMode) { _ in
                    HotkeyManager.shared.updateConfig(hotkeyConfig)
                }

            Text("Toggle mode: double-tap to start, single tap to stop (modifier keys like Fn) · Hold mode: press and hold to record")
                .font(.caption2).foregroundColor(.secondary)
        }
        .onChange(of: hotkeyConfig.keyCode) { _ in HotkeyManager.shared.updateConfig(hotkeyConfig) }
        .onChange(of: hotkeyConfig.modifiers) { _ in HotkeyManager.shared.updateConfig(hotkeyConfig) }
    }

    private var sttSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Speech to Text", systemImage: "waveform")
                .font(.subheadline).bold()

            Picker("Provider", selection: $sttProviderID) {
                ForEach(STTRegistry.all) { provider in
                    Text(provider.name).tag(provider.id)
                }
            }
            .onChange(of: sttProviderID) { _ in
                loadSTTFields()
                loadComparisonFields()
            }

            SecureField(sttProvider.envKey, text: $sttKey)
                .textFieldStyle(.roundedBorder)

            TextField("Model", text: $sttModel)
                .textFieldStyle(.roundedBorder)

            TextField("Endpoint", text: $sttEndpoint)
                .textFieldStyle(.roundedBorder)

            HStack {
                Button("Save STT") { saveSTTSettings() }.buttonStyle(.borderedProminent)
                Button("Test") { testSTTKey() }
                if !sttMsg.isEmpty { Text(sttMsg).font(.caption) }
            }

            Text("Default: Groq \(STTRegistry.provider(id: "groq").defaultModel). Typhoon ASR is available as \(STTRegistry.provider(id: "typhoon").defaultModel).")
                .font(.caption2).foregroundColor(.secondary)

            Divider().padding(.vertical, 4)

            Toggle(isOn: $compareEnabled) {
                Label("A/B STT Comparison", systemImage: "arrow.left.arrow.right")
                    .font(.subheadline).bold()
            }
            .onChange(of: compareEnabled) { enabled in
                STTComparisonSettings.isEnabled = enabled
            }

            if compareEnabled {
                Picker("Compare with", selection: $comparisonProviderID) {
                    ForEach(STTRegistry.all.filter { $0.id != sttProviderID }) { provider in
                        Text(provider.name).tag(provider.id)
                    }
                }
                .onChange(of: comparisonProviderID) { _ in loadComparisonFields() }

                SecureField(comparisonProvider.envKey, text: $comparisonKey)
                    .textFieldStyle(.roundedBorder)

                TextField("Comparison model", text: $comparisonModel)
                    .textFieldStyle(.roundedBorder)

                TextField("Comparison endpoint", text: $comparisonEndpoint)
                    .textFieldStyle(.roundedBorder)

                HStack {
                    Button("Save A/B") { saveComparisonSettings() }
                        .buttonStyle(.borderedProminent)
                    Button("Test") { testComparisonKey() }
                    if !comparisonMsg.isEmpty { Text(comparisonMsg).font(.caption) }
                }
            }
        }
    }

    private var polishSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Polish Text", systemImage: "sparkles")
                .font(.subheadline).bold()

            Picker("Provider", selection: $polishProviderID) {
                ForEach(LLMRegistry.all) { provider in
                    Text(provider.name).tag(provider.id)
                }
            }
            .onChange(of: polishProviderID) { _ in loadPolishFields() }

            SecureField(polishProvider.envKey, text: $polishKey)
                .textFieldStyle(.roundedBorder)

            TextField("Model", text: $polishModel)
                .textFieldStyle(.roundedBorder)

            TextField("Endpoint", text: $polishEndpoint)
                .textFieldStyle(.roundedBorder)

            HStack {
                Button("Save Polish") { savePolishSettings() }.buttonStyle(.borderedProminent)
                Button("Test") { testPolishKey() }
                if !polishMsg.isEmpty { Text(polishMsg).font(.caption) }
            }

            Text("Default: Typhoon \(LLMRegistry.provider(id: "typhoon").defaultModel). Use OPENTYPHOON_API_KEY or paste a key here.")
                .font(.caption2).foregroundColor(.secondary)
        }
    }

    // MARK: Speech to text

    private func loadSTTFields() {
        let provider = sttProvider
        sttKey = STTSettings.savedKeyFile(for: provider)
        sttModel = STTSettings.model(for: provider)
        sttEndpoint = STTSettings.endpointString(for: provider)
        sttMsg = ""
    }

    private func loadComparisonFields() {
        if comparisonProviderID == sttProviderID {
            comparisonProviderID = sttProviderID == "gemini" ? "groq" : "gemini"
            STTComparisonSettings.providerID = comparisonProviderID
        }
        let provider = comparisonProvider
        comparisonKey = STTSettings.savedKeyFile(for: provider)
        comparisonModel = STTSettings.model(for: provider)
        comparisonEndpoint = STTSettings.endpointString(for: provider)
        comparisonMsg = ""
    }

    private func saveSTTSettings() {
        let provider = sttProvider
        STTSettings.providerID = provider.id
        STTSettings.saveKey(sttKey, for: provider)
        STTSettings.saveModel(sttModel, for: provider)
        STTSettings.saveEndpoint(sttEndpoint, for: provider)
        sttMsg = "✅ Saved"
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { sttMsg = "" }
    }

    private func testSTTKey() {
        saveSTTSettings()
        let provider = sttProvider
        guard STTSettings.key(for: provider) != nil else {
            sttMsg = "⚠️ Enter API key first"
            return
        }
        sttMsg = "⏳ Testing…"
        testSTTProvider(
            provider,
            key: STTSettings.key(for: provider)!,
            model: sttModel,
            endpoint: sttEndpoint
        ) { code in
            sttMsg = code == 200 ? "✅ Key is valid" : "❌ Invalid key (code \(code))"
        }
    }

    private func saveComparisonSettings() {
        let provider = comparisonProvider
        STTComparisonSettings.isEnabled = compareEnabled
        STTComparisonSettings.providerID = provider.id
        STTSettings.saveKey(comparisonKey, for: provider)
        STTSettings.saveModel(comparisonModel, for: provider)
        STTSettings.saveEndpoint(comparisonEndpoint, for: provider)
        comparisonMsg = "✅ Saved"
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { comparisonMsg = "" }
    }

    private func testComparisonKey() {
        saveComparisonSettings()
        let provider = comparisonProvider
        guard let key = STTSettings.key(for: provider) else {
            comparisonMsg = "⚠️ Enter API key first"
            return
        }
        comparisonMsg = "⏳ Testing…"
        testSTTProvider(
            provider,
            key: key,
            model: comparisonModel,
            endpoint: comparisonEndpoint
        ) { code in
            comparisonMsg = code == 200 ? "✅ Key is valid" : "❌ Invalid key (code \(code))"
        }
    }

    // MARK: Polish text

    private func loadPolishFields() {
        let provider = polishProvider
        polishKey = LLMSettings.savedKeyFile(for: provider)
        polishModel = LLMSettings.model(for: provider)
        polishEndpoint = LLMSettings.endpointString(for: provider)
        polishMsg = ""
    }

    private func savePolishSettings() {
        let provider = polishProvider
        LLMSettings.providerID = provider.id
        LLMSettings.saveKey(polishKey, for: provider)
        LLMSettings.saveModel(polishModel, for: provider)
        LLMSettings.saveEndpoint(polishEndpoint, for: provider)
        polishMsg = "✅ Saved"
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { polishMsg = "" }
    }

    private func testPolishKey() {
        savePolishSettings()
        let provider = polishProvider
        guard LLMSettings.key(for: provider) != nil else {
            polishMsg = "⚠️ Enter API key first"
            return
        }
        guard provider.style == .openAI, let url = URL(string: polishEndpoint) else {
            polishMsg = "✅ Saved"
            return
        }
        polishMsg = "⏳ Testing…"
        testChatKey(url: url, key: LLMSettings.key(for: provider)!, model: polishModel) { code in
            polishMsg = code == 200 ? "✅ Key is valid" : "❌ Invalid key (code \(code))"
        }
    }

    private func modelsURL(from endpoint: String) -> URL? {
        var base = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in ["/chat/completions", "/audio/transcriptions"] {
            if base.hasSuffix(suffix) {
                base.removeLast(suffix.count)
                break
            }
        }
        if base.hasSuffix("/") { base.removeLast() }
        guard !base.isEmpty else { return nil }
        return URL(string: base + "/models")
    }

    private func testBearerKey(url: URL, key: String, completion: @escaping (Int) -> Void) {
        var req = URLRequest(url: url)
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            DispatchQueue.main.async { completion(code) }
        }.resume()
    }

    private func testSTTProvider(
        _ provider: STTProvider,
        key: String,
        model: String,
        endpoint: String,
        completion: @escaping (Int) -> Void
    ) {
        switch provider.style {
        case .openAI:
            guard let url = modelsURL(from: endpoint) else { completion(0); return }
            testBearerKey(url: url, key: key, completion: completion)
        case .gemini:
            let base = endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard let url = URL(string: "\(base)/\(model)") else { completion(0); return }
            var request = URLRequest(url: url)
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            URLSession.shared.dataTask(with: request) { _, response, _ in
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                DispatchQueue.main.async { completion(code) }
            }.resume()
        case .elevenlabs:
            completion(200)
        }
    }

    private func testChatKey(url: URL, key: String, model: String, completion: @escaping (Int) -> Void) {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 30
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "model": model,
            "max_tokens": 1,
            "messages": [
                ["role": "user", "content": "ping"],
            ],
        ])
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            DispatchQueue.main.async { completion(code) }
        }.resume()
    }
}
