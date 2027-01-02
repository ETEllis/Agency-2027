import SwiftUI

struct VoiceLibrary: View {
    @Environment(Studio.self) private var studio
    @State private var prefs: SpeechSettings?
    @State private var fast = ""
    @State private var deep = ""
    @State private var recognized = "local"
    @State private var issue: String?

    var body: some View {
        Form {
            if let issue { Text(issue) }
            if let prefs {
                Section("Conversation") {
                    ModelPicker(selected:$fast,inherit:true,label:"Spoken answer",empty:"Office default")
                    ModelPicker(selected:$deep,inherit:true,label:"Parallel review",empty:"Off")
                    Picker("Host transcription",selection:$recognized) {
                        ForEach(prefs.providers) { Text($0.name).tag($0.id).disabled(!$0.ready || !$0.stt) }
                    }
                    LabeledContent("Office voice",value:prefs.voice)
                    Text("Apple dictation stays on your device. The host choice applies to clients using the host microphone service.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if studio.owner {
                        Button("Save defaults") {
                            Task {
                                do {
                                    self.prefs = try await studio.api?.voiceSettings(SpeechUpdate(fast:fast,deep:deep,stt:recognized))
                                } catch { issue = error.localizedDescription }
                            }
                        }
                    }
                }.disabled(!studio.owner)
                Section("Libraries") {
                    ForEach(prefs.providers) { provider in
                        NavigationLink {
                            ProviderPage(providerID:provider.id)
                        } label: {
                            VStack(alignment:.leading,spacing:5) {
                                Text(provider.name).font(.headline)
                                Text(provider.ready ? "Available" : (provider.configured ? "Blocked by local policy" : "Not configured"))
                                    .font(.caption).foregroundStyle(.secondary)
                                Text(provider.detail).font(.subheadline)
                            }
                        }
                    }
                }
                if !prefs.assignments.isEmpty {
                    Section("Voice assignments") {
                        ForEach(prefs.assignments.keys.sorted(),id:\.self) { key in
                            LabeledContent(key,value:prefs.assignments[key] ?? "")
                        }
                    }
                }
            } else if issue == nil { ProgressView("Checking speech capabilities…") }
        }.formStyle(.grouped).navigationTitle("Voice").inlineTitle()
            .task { await load() }
            .refreshable { await load() }
    }
    private func load() async {
        issue = nil
        do {
            if let settings = try await studio.api?.voiceSettings() {
                prefs = settings
                fast = settings.fast
                deep = settings.deep
                recognized = settings.stt
            }
        } catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }
}

struct ProviderPage: View {
    @Environment(Studio.self) private var studio
    let providerID: String
    @State private var prefs: SpeechSettings?
    @State private var options = SpeechOptions()
    @State private var apiKey = ""
    @State private var lookup = SetupLookup<SetupVoiceCatalog>()
    @State private var collection: [SpeakerChoice] = []
    @State private var query = ""
    @State private var cursor = ""
    @State private var favoritesOnly = false
    @State private var publicLibrary = false
    @State private var selecting: SpeakerChoice?
    @State private var creating = false
    @State private var removeKey = false
    @State private var errorText: String?
    @State private var busy = false
    @State private var playback = Playback()
    private var provider: SpeechProvider? { prefs?.providers.first { $0.id == providerID } }
    private var results: [SpeakerChoice] {
        collection.filter { voice in
            (!favoritesOnly || prefs?.favorites.contains(voice.id) == true)
            && (query.isEmpty || (voice.name+" "+voice.language+" "+voice.description).localizedStandardContains(query))
        }
    }
    var body: some View {
        Form {
            if let errorText { Text(errorText).foregroundStyle(.red) }
            if let provider {
                Section {
                    Text(provider.detail)
                    if providerID != "local" && studio.owner {
                        account(provider)
                    }
                } header: { Text(provider.name) }
                if provider.ready && provider.tts && apiKey.trimmed.isEmpty && (providerID == "local" || !studio.state.localOnly) {
                    if studio.owner { tuning(provider) }
                    Section {
                        TextField("Voice or language",text:$query)
                        Toggle("Favorites only",isOn:$favoritesOnly)
                        if providerID == "fish" { Toggle("Search public library",isOn:$publicLibrary) }
                        Button("Refresh voices",systemImage:"arrow.clockwise") {
                            if supportsLookup && !publicLibrary { inspectKey() }
                            else { Task { await loadPage("") } }
                        }.disabled(busy || lookup.loading)
                        if provider.design && studio.owner {
                            Button("Design a voice",systemImage:"waveform.badge.plus") { creating = true }
                        }
                        if busy { ProgressView() }
                    } footer: {
                        Text("Previews play existing samples. Generating a new voice requires confirmation.")
                    }
                    if !collection.isEmpty {
                        Section("Voices") {
                            ForEach(results) { item in voiceRow(item) }
                            if !cursor.isEmpty { Button("Load more") { Task { await loadPage(cursor) } }.disabled(busy) }
                            Button("Stop playback") { playback.stop() }
                        }
                    }
                } else if !studio.owner {
                    Text("The office owner can connect this service.")
                }
            }
        }
        .formStyle(.grouped).navigationTitle(provider?.name ?? "Voice library").inlineTitle()
        .task { await loadAccount() }
        .onChange(of:studio.state.localOnly) {
            if studio.state.localOnly && providerID != "local" {
                lookup.clear()
                apiKey = ""
                collection = []
                playback.stop()
            }
        }
        .onDisappear { playback.stop(); lookup.clear(); apiKey = "" }
        .confirmationDialog("Remove the host’s saved key?",isPresented:$removeKey) {
            Button("Remove",role:.destructive) { Task { await connect("") } }
        }
        .sheet(item:$selecting) { item in
            VoiceAssignment(voice:item) { updated in prefs = updated }.editorSheet()
        }
        .sheet(isPresented:$creating) { VoiceDesign(provider:providerID).editorSheet() }
    }
    @ViewBuilder private func account(_ provider: SpeechProvider) -> some View {
        if studio.state.localOnly {
            Text("Allow online services to check your voice account. Generating audio can use credits.")
            Button("Allow online services") {
                Task {
                    guard await studio.submit(.init(action:"localOnly",enabled:false)) != nil else { return }
                    await loadAccount()
                }
            }.disabled(!studio.canSubmit)
        } else {
            SecureField("\(provider.name) API key",text:Binding(get:{apiKey},set:editKey)).rawInput()
                .privacySensitive().disabled(busy)
            if supportsLookup {
                Text("Pasting a key checks available voices and speech models. Connect to save it with this office.")
                    .font(.footnote).foregroundStyle(.secondary)
                if lookup.loading { ProgressView("Checking the account…") }
                if let problem = lookup.problem {
                    Text(problem).foregroundStyle(.secondary)
                    Button("Try again") { inspectKey() }
                }
                if let detail = lookup.result?.detail { Text(detail).font(.footnote).foregroundStyle(.secondary) }
                if let result = lookup.result, !apiKey.trimmed.isEmpty {
                    DisclosureGroup("\(result.voices.count) voices") {
                        ForEach(result.voices) { item in Text(item.name).privacySensitive() }
                    }
                    DisclosureGroup("\(result.models.count) speech models") {
                        ForEach(result.models,id:\.self) { Text($0) }
                    }
                }
            }
            if !apiKey.trimmed.isEmpty {
                Button(provider.configured ? "Replace saved key" : "Connect") {
                    let key = apiKey
                    Task { await connect(key) }
                }.disabled(busy || !validKey || supportsLookup && lookup.result == nil)
            }
        }
        if provider.configured { Button("Remove saved key",role:.destructive) { removeKey = true } }
    }

    private var supportsLookup: Bool { SetupVoiceCatalog.supports(providerID) }
    private var validKey: Bool {
        let value = apiKey.trimmed
        return !value.isEmpty && !value.hasPrefix("abl_") && value.utf8.count <= 8192 &&
            !value.contains(where:{ $0.isNewline || $0 == "\0" })
    }
    private func editKey(_ input: String) {
        guard !busy, apiKey != input else { return }
        apiKey = input
        lookup.clear()
        errorText = nil
        if !input.trimmed.isEmpty && !validKey {
            errorText = "Paste one key for the selected voice account."
            return
        }
        inspectKey()
    }
    private func inspectKey() {
        guard studio.owner, !studio.state.localOnly, supportsLookup,
              validKey || apiKey.trimmed.isEmpty && provider?.ready == true,
              let api = studio.api else { return }
        let secret = apiKey.trimmed, office = studio.zone
        lookup.load(after:secret.isEmpty ? .zero : .milliseconds(400),
                    failure:"Couldn’t load voices. Check the key and try again.") {
            guard studio.zone == office, !studio.state.localOnly else { throw CancellationError() }
            let result = try await api.voiceCatalog(provider:providerID,secret:secret)
            guard studio.zone == office, !studio.state.localOnly, secret == apiKey.trimmed else { throw CancellationError() }
            return result
        } apply: { result in
            if secret.isEmpty { useCatalog(result) }
        }
    }
    private func useCatalog(_ result: SetupVoiceCatalog) {
        collection = result.voices
        cursor = ""
        if !result.models.contains(options.model ?? "") { options.model = result.models.first }
    }
    private func loadAccount() async {
        let zone = studio.zone
        do {
            let answer = try await studio.api?.voiceSettings()
            guard studio.zone == zone, !Task.isCancelled else { return }
            prefs = answer
            options = answer?.options[providerID] ?? SpeechOptions()
            if providerID == "local", provider?.tts == true { await loadPage("") }
            else if provider?.ready == true && supportsLookup { inspectKey() }
        } catch { if !Task.isCancelled { errorText = "Couldn’t load voice settings." } }
    }

    private func tuning(_ provider: SpeechProvider) -> some View {
        DisclosureGroup("Voice controls") {
            Picker("Voice model",selection:Binding(get:{options.model ?? ""},set:{options.model = $0})) {
                ForEach(lookup.result?.models ?? provider.models,id:\.self) { Text($0).tag($0) }
            }
            if provider.id != "openai" { slider("Speed",field:\.speed,base:1,range:0.8...1.2) }
            if provider.id == "elevenlabs" {
                slider("Stability",field:\.stability,base:0.5,range:0...1)
                slider("Similarity",field:\.similarity,base:0.75,range:0...1)
            }
            if provider.id == "fish" {
                slider("Temperature",field:\.temperature,base:0.7,range:0.1...1)
                slider("Top P",field:\.topP,base:0.8,range:0.1...1)
            }
            Button("Save voice controls") { Task { await apply(SpeechUpdate(options:[provider.id:options])) } }
        }
    }
    private func slider(_ title: String,field:WritableKeyPath<SpeechOptions,Double?>,base:Double,range:ClosedRange<Double>) -> some View {
        let value = Binding(get:{options[keyPath:field] ?? base},set:{ options[keyPath:field] = $0 })
        return LabeledContent(title) {
            Slider(value:value,in:range,step:0.05) { Text(title) }
            Text(value.wrappedValue,format:.number.precision(.fractionLength(2))).monospacedDigit()
        }
    }
    private func voiceRow(_ voice: SpeakerChoice) -> some View {
        VStack(alignment:.leading,spacing:8) {
            Text(voice.name).font(.headline)
            Text([voice.language,voice.description].filter { !$0.isEmpty }.joined(separator:" · ")).lineLimit(3).font(.caption)
            HStack {
                if voice.preview || providerID == "local" {
                    Button("Preview") { Task { await play(voice) } }
                }
                if studio.owner {
                    Button("Assign") { selecting = voice }
                    Button {
                        Task { await apply(SpeechUpdate(favorite:voice.id)) }
                    } label: {
                        let picked = prefs?.favorites.contains(voice.id) == true
                        Label(picked ? "Remove favorite" : "Add favorite",systemImage:picked ? "star.fill" : "star").labelStyle(.iconOnly)
                    }
                }
            }.buttonStyle(.bordered).disabled(busy)
        }
    }

    private func connect(_ key: String) async {
        guard !busy, let api = studio.api, studio.owner,
              key.isEmpty || key == apiKey && validKey && !studio.state.localOnly && (!supportsLookup || lookup.result != nil) else { return }
        let zone = studio.zone
        let verified = lookup.result
        errorText = nil
        busy = true
        defer { busy = false }
        do {
            let body = try JSONEncoder().encode(["provider":providerID,"key":key.trimmed])
            let answer: SpeechSettings = try await api.fetch("voice/key",body:body)
            guard zone == studio.zone, !Task.isCancelled else { return }
            prefs = answer
            options = answer.options[providerID] ?? SpeechOptions()
            apiKey = ""
            cursor = ""
            collection.removeAll()
            if key.isEmpty { lookup.clear() }
            else if let verified { useCatalog(verified); inspectKey() }
            else if provider?.ready == true { await loadPage("") }
        } catch { errorText = "Couldn’t update the voice account. Check the connection and try again." }
    }
    private func apply(_ update: SpeechUpdate) async {
        errorText = nil
        do { prefs = try await studio.api?.voiceSettings(update) }
        catch { errorText = error.localizedDescription }
    }
    private func play(_ voice: SpeakerChoice) async {
        errorText = nil
        do {
            let request = SpeechRequest(voice:voice.id,text:"Agency. Your intent, multiplied.",preview:providerID != "local")
            if let audio = try await studio.api?.spoken(request) { try playback.play(audio) }
        } catch { errorText = error.localizedDescription }
    }
    private func loadPage(_ after: String) async {
        guard let api = studio.api else { return }
        let params = [
            URLQueryItem(name:"provider",value:providerID),URLQueryItem(name:"q",value:query),
            URLQueryItem(name:"cursor",value:after),URLQueryItem(name:"public",value:publicLibrary ? "true" : "false")
        ]
        errorText = nil;busy = true
        defer {busy = false}
        do {
            let page: SpeakerPage = try await api.fetch("voice/voices",query:params)
            var ids = Set<String>()
            collection = ((after.isEmpty ? [] : collection)+page.voices).filter { ids.insert($0.id).inserted }
            cursor = page.next
        } catch { errorText = error.localizedDescription }
    }
}

struct VoiceAssignment: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Studio.self) private var studio
    let voice: SpeakerChoice
    let changed: (SpeechSettings) -> Void
    @State private var target = ""
    @State private var issue: String?
    var body: some View {
        NavigationStack {
            Form {
                Text(voice.name).font(.headline)
                Picker("Assign to",selection:$target) {
                    Text("Office default").tag("")
                    ForEach(studio.state.participants) { Text("\($0.role) · \($0.name)").tag($0.id) }
                }
                if let issue { Text(issue) }
                Button("Use voice") {
                    Task {
                        do {
                            let change = target.isEmpty ? SpeechUpdate(voice:voice.id) : SpeechUpdate(agent:target,assigned:voice.id)
                            if let update = try await studio.api?.voiceSettings(change) { changed(update);dismiss() }
                        } catch { issue = error.localizedDescription }
                    }
                }
            }.formStyle(.grouped).navigationTitle("Assign voice").inlineTitle().toolbar { SheetTitle() }
        }
    }
}

struct VoiceDesign: View {
    struct Candidate: Decodable, Identifiable { let id: String; let audio: Data; let type: String }
    struct DesignResult: Decodable, Sendable { let previews: [Candidate] }
    @Environment(Studio.self) private var studio
    let provider: String
    @State private var description = ""
    @State private var script = ""
    @State private var model = ""
    @State private var approve = false
    @State private var working = false
    @State private var issue: String?
    @State private var choices: [Candidate] = []
    @State private var player = Playback()
    var body: some View {
        NavigationStack {
            Form {
                TextField("Describe an original voice",text:$description,axis:.vertical).lineLimit(3...8)
                TextField("Optional script",text:$script,axis:.vertical).lineLimit(3...8)
                Picker("Model",selection:$model) {
                    Text("Provider default").tag("")
                    if provider == "elevenlabs" {
                        ForEach(["eleven_ttv_v4","eleven_ttv_v3","eleven_multilingual_ttv_v2"],id:\.self) { Text($0).tag($0) }
                    } else { Text("voice-design-1").tag("voice-design-1") }
                }
                Text(provider=="fish" ? "Use up to 150 script characters." : "Describe your voice in 20–1,000 characters. Leave the script blank or use 100–1,000 characters.").font(.footnote)
                Button("Generate previews") { approve = true }.disabled(working || description.trimmed.isEmpty)
                if let issue { Text(issue) }
                if working { ProgressView() }
                ForEach(Array(choices.enumerated()),id:\.offset) { index,candidate in
                    Button("Play preview \(index+1)") {
                        do { try player.play(candidate.audio) }
                        catch { issue = error.localizedDescription }
                    }
                }
            }.formStyle(.grouped).navigationTitle("Design a voice").inlineTitle().toolbar { SheetTitle() }
                .confirmationDialog("Generate hosted previews?",isPresented:$approve) {
                    Button("Send for voice design") { Task { await make() } }
                } message:{ Text("Your description and script go to the selected provider. This can consume credits. No account voice is created.") }
        }.onDisappear { player.stop() }
    }
    private func make() async {
        guard let api = studio.api else { return }
        issue = nil;working = true
        defer { working = false }
        do {
            let body = try JSONEncoder().encode(["provider":provider,"description":description,"text":script,"model":model])
            let response: DesignResult = try await api.fetch("voice/design",body:body)
            choices = response.previews
        } catch { issue = error.localizedDescription }
    }
}
