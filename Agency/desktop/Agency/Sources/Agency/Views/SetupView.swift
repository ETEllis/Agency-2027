import SwiftUI

/// Setup is another composition of the office, including its compact, wide
/// and divided layouts. An unfinished setup never blocks access to the desk.
struct SetupView: View {
    @Environment(Desk.self) private var desk
    @Environment(OfficeLinks.self) private var links
    @Environment(\.studioInk) private var ink
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    @State private var flow: OfficeSetup
    @State private var compactVoice = false
    @State private var choosingVoice = false
    @AccessibilityFocusState private var readTitle: Bool

    init(studio: Studio) {
        _flow = State(initialValue: OfficeSetup(studio:studio))
    }

    private var studio: Studio { flow.studio }
    private var step: String {
        switch flow.page {
        case .account: flow.loginPending ? "Finish signing in" : flow.configured ? "Your office is here" : "Set up your office"
        case .model: flow.mode == .saved ? "Your model" : flow.selectedAccount?.name ?? flow.provider.name
        case .voice: "Your Director’s voice"
        }
    }

    var body: some View {
        OfficeStage { width, _ in
            VStack(alignment:.leading, spacing:18) {
                header
                VStack(alignment:.leading, spacing:14) {
                    Text(step).font(.title.bold()).tracking(-0.6)
                        .accessibilityAddTraits(.isHeader).accessibilityFocused($readTitle)
                    if !studio.online {
                        Label("Offline. Check your office connection.",systemImage:"wifi.slash").foregroundStyle(ink.warning)
                    }
                    if let issue = flow.issue { Text(issue).foregroundStyle(ink.warning) }
                    if let note = flow.note { Text(note).foregroundStyle(ink.verified).textSelection(.enabled) }
                    Group {
                        switch flow.page {
                        case .account: account
                        case .model: model
                        case .voice: voice
                        }
                    }
                    .disabled(flow.busy)
                    .transition(.opacity)
                }
                .id(flow.page)
                .accessibilityElement(children:.contain)
                if flow.busy {
                    ProgressView(flow.askInProgress ? "Waiting for permission…" : "Checking the connection…")
                        .controlSize(.small).accessibilityAddTraits(.updatesFrequently)
                }
            }
            .foregroundStyle(ink.ink)
            .font(.body)
            .textFieldStyle(.roundedBorder)
            .controlSize(.large)
            .padding(width < 405 ? 19 : 28)
            .frame(width:min(width,548),alignment:.leading)
            .modifier(Letterstock())
            .animation(reduce ? nil : .smooth(duration:0.22), value: flow.page)
            .padding(.bottom,18)
            .confirmationDialog(dialogTitle, isPresented:Binding(get:{ flow.consent != nil },
                set:{ if !$0 { flow.consent = nil } }), titleVisibility:.visible, presenting:flow.consent) { choice in
                switch choice {
                case .test: Button("Save and test") { flow.test() }
                case .synthesis: Button("Generate sample") { flow.preview() }
                }
            } message: { choice in
                switch choice {
                case .test:
                    Text("This sends a short test to the provider. It may use your plan allowance or incur a charge. No office work is included.")
                case .synthesis:
                    Text("Generating this sample uses your voice provider’s credits.")
                }
            }
        }
        .sheet(isPresented:$choosingVoice) { DetectedVoiceList(flow:flow).editorSheet() }
        .task {
            if !flow.scanning && flow.status == nil { flow.open() }
            #if os(iOS)
            if studio.usingEmbeddedDevice && studio.online && studio.owner {
                DeviceOffice.verifyLaunch("authenticated local office, setup visible")
            }
            #endif
        }
        #if os(iOS)
        .onChange(of: flow.status != nil) { _, loaded in
            if loaded && studio.usingEmbeddedDevice && studio.online && studio.owner {
                DeviceOffice.verifyLaunch("authenticated local office, setup visible, account options loaded")
            }
        }
        #endif
        .onChange(of: flow.page) {
            readTitle = true
            StudioFeedback.shared.signal(.mode)
        }
        .onChange(of: phase) { if phase == .background { flow.playback?.stop() } }
        .onDisappear { if (!choosingVoice && links.request == nil) || !flow.current { flow.finish() } }
    }

    private var dialogTitle: String {
        switch flow.consent {
        case .test: "Test this hosted model?"
        case .synthesis: "Use a generated preview?"
        case nil: ""
        }
    }

    @ViewBuilder private var header: some View {
        HStack(spacing:10) {
            if flow.page != .account && studio.owner {
                Button { flow.back() } label: {
                    Image(systemName:"chevron.backward").symbolControl()
                }.buttonStyle(.glass).controlSize(.regular).accessibilityLabel("Back to connections")
                    .disabled(flow.busy)
            }
            if !typeSize.isAccessibilitySize || flow.page == .account {
                Signature().foregroundStyle(ink.dark ? Color.white : Color(hex:0x101114))
            }
            Spacer(minLength:0)
            Button("Later") { leave(.later) }.buttonStyle(.glass).controlSize(.regular)
                .keyboardShortcut(.cancelAction)
                .accessibilityHint("Return to setup in Settings.")
        }
    }

    private func leave(_ result: SetupPreferences.Result, speak: Bool = false) {
        guard flow.current else { return }
        flow.preferences.end(result)
        flow.finish()
        desk.showSetup = false
        if result == .complete {
            StudioFeedback.shared.signal(.complete)
            if desk.area == .settings { desk.compose() }
        }
        if speak {
            StudioFeedback.shared.signal(.lift)
            desk.talk = TalkContext(room:studio.owner ? nil : desk.assignedRoom.nonempty,handset:DirectorDock())
        }
    }

    @ViewBuilder private var account: some View {
        if flow.loginPending { deviceLogin }
        else {
            HStack(spacing:10) {
                if flow.scanning { ProgressView().controlSize(.small) }
                Text(flow.scanning ? "Finding models and voices…" :
                    "\(flow.modelCount) models · \(flow.voiceCount) voices")
                    .font(.subheadline.weight(.medium)).foregroundStyle(ink.muted)
                    .monospacedDigit().accessibilityAddTraits(.updatesFrequently)
                Spacer(minLength:0)
                Button { flow.open() } label: { Image(systemName:"arrow.clockwise").symbolControl() }
                    .buttonStyle(.glass).controlSize(.regular).disabled(flow.scanning)
                    .accessibilityLabel("Scan again")
            }
            if let problem = flow.scanIssue { footnote(problem) }
            if flow.mobileOffice {
                main("Link my device","link") { links.receive() }
                footnote("Link a Mac to use its ChatGPT plan, models and voices. Or choose a provider here.")
            } else if let login = flow.status?.codex, !login.available || login.method == "apikey" || login.method == "other" {
                footnote(login.message?.nonempty ?? "Use a model API or connect an existing office.")
            } else {
                main(flow.signedIn ? "Continue with ChatGPT" : "Sign in with ChatGPT","arrow.right") { flow.chatGPT() }
            }
            if !flow.scannedModels.isEmpty { modelList }
            voiceShelf
            providerShelf
            DisclosureGroup("Manual setup") {
                manualConnections.padding(.top,6)
            }.foregroundStyle(ink.ink)
            if !flow.mobileOffice { row("Use an existing office","link") { links.receive() } }
            if studio.owner {
                row(flow.mobileOffice ? "Link another device" : "Link my device","qrcode") { links.invite() }
            }
        }
    }

    private var modelList: some View {
        @Bindable var value = flow
        let filtered = flow.quickModels
        return VStack(alignment:.leading,spacing:5) {
            if flow.modelCount > 5 {
                TextField("Filter models or providers",text:$value.modelQuery)
                    .textFieldStyle(.plain).padding(.horizontal,12).frame(minHeight:36)
            }
            if filtered.isEmpty { footnote("No matching models.").padding(12) }
            else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(filtered) { item in
                            Button {
                                flow.chooseScanned(item.provider, selected:item.model.id)
                            } label: {
                                HStack(spacing:10) {
                                    Image(systemName:item.provider.local ? "desktopcomputer" : "network")
                                        .foregroundStyle(ink.relay).frame(width:20)
                                    VStack(alignment:.leading,spacing:2) {
                                        Text(item.model.label).font(.body.weight(.medium))
                                            .lineLimit(2).truncationMode(.middle)
                                        Text(item.provider.name + (item.provider.local ? " · Local" : ""))
                                            .font(.caption).foregroundStyle(ink.muted)
                                    }
                                    Spacer(minLength:0)
                                    if item.model.id == studio.state.profile(studio.preferredModel)?.model &&
                                        item.provider.profileID == studio.preferredModel {
                                        Image(systemName:"checkmark").foregroundStyle(ink.verified)
                                    }
                                    Image(systemName:"chevron.forward").font(.caption.bold()).foregroundStyle(ink.muted)
                                }.padding(.horizontal,12).frame(minHeight:52)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            if item.id != filtered.last?.id { Divider().padding(.leading,42) }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.visible)
                .frame(height: CGFloat(min(4,filtered.count)) * (typeSize.isAccessibilitySize ? 82 : 53))
            }
        }
        .background(ink.layer,in:.rect(cornerRadius:18))
        .overlay(RoundedRectangle(cornerRadius:18).stroke(ink.line,lineWidth:0.75))
    }

    private var apiOptions: [SetupScan.Provider] {
        flow.scanProviders.filter { $0.provider != "codex" && $0.entries.isEmpty && ($0.configured || !$0.local) }
    }
    @ViewBuilder private var providerShelf: some View {
        let configured = apiOptions.filter(\.configured)
        let more = apiOptions.filter { !$0.configured }
        ForEach(configured) { item in
            row("Continue with \(item.name)","checkmark.circle") { flow.chooseScanned(item) }
        }
        if !more.isEmpty {
            VStack(alignment:.leading,spacing:6) {
                Text("Connect a provider").font(.subheadline.weight(.medium))
                ScrollView(.horizontal) {
                    HStack(spacing:8) {
                        ForEach(more) { item in
                            Button(item.name) { flow.chooseScanned(item) }
                                .buttonStyle(.glass).controlSize(.regular).frame(minHeight:44)
                        }
                    }.padding(.horizontal,2)
                }.scrollIndicators(.hidden)
            }
        }
    }

    private var voiceShelf: some View {
        let library = flow.voiceGroups.first { !$0.entries.isEmpty && $0.source == "library" }
            ?? flow.voiceGroups.first { !$0.entries.isEmpty && $0.id == "elevenlabs" }
            ?? flow.voiceGroups.first { !$0.entries.isEmpty }
        return Button { choosingVoice = true } label: {
            HStack(spacing:12) {
                Image(systemName:"waveform").font(.title3).foregroundStyle(ink.relay)
                VStack(alignment:.leading,spacing:3) {
                    Text("Choose a voice").font(.body.weight(.semibold))
                    if let group = library {
                        Text("\(group.name) · \(group.entries.count) voices" + (group.verified ? "" : " · Key needed"))
                            .font(.caption).foregroundStyle(ink.muted)
                        Text(group.entries.prefix(3).map(\.name).joined(separator:"  ·  "))
                            .lineLimit(1).font(.caption).foregroundStyle(ink.muted).privacySensitive()
                    } else {
                        Text("\(flow.speakers.count) on this device").font(.caption).foregroundStyle(ink.muted)
                    }
                }
                Spacer(minLength:0)
                Image(systemName:"chevron.forward").font(.caption.bold()).foregroundStyle(ink.muted)
            }.frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var manualConnections: some View {
        VStack(alignment:.leading,spacing:8) {
            Menu {
                ForEach(SetupProvider.allCases.filter { !$0.localService && $0 != .codex }) { provider in
                    Button(provider.name) { flow.choose(provider) }
                }
            } label: { rowLabel("Model API or custom server","key") }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
            if !flow.mobileOffice {
                Menu {
                    ForEach(SetupProvider.allCases.filter(\.localService)) { provider in
                        Button(provider.name) { flow.choose(provider) }
                    }
                } label: { rowLabel("Local server","desktopcomputer") }
                    .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
            }
            if flow.savedProfiles.contains(where:{ !flow.mobileOffice || $0.ready }) {
                Menu {
                    ForEach(flow.savedProfiles.filter { !flow.mobileOffice || $0.ready }) { item in
                        Button(item.name) { flow.selectExisting(item.id) }
                    }
                } label: { rowLabel("Saved profiles","tray.full") }
                    .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
            }
            row("Voice services","waveform") { flow.selectVoice() }
        }
    }

    @ViewBuilder private var deviceLogin: some View {
        if let challenge = flow.status?.codex, let code = challenge.userCode?.nonempty, let url = challenge.verification {
            footnote("Open the OpenAI sign-in page and enter this one-time code. Only enter a code you requested yourself.")
            Text(code).font(.title.monospaced().weight(.semibold)).textSelection(.enabled)
                .frame(maxWidth:.infinity).padding(.vertical,12).privacySensitive()
                .background(ink.layer,in:.rect(cornerRadius:16))
            main("Open OpenAI","arrow.up.right") { openURL(url) }
            footnote("Waiting for sign-in. Return here when it’s complete.")
        } else {
            ProgressView("Waiting for a sign-in code…")
            footnote("If you started on another device, finish there.")
        }
        row("Cancel sign-in","xmark") { flow.cancelSignIn() }
    }

    @ViewBuilder private var model: some View {
        if flow.mode == .saved {
            if let profile = flow.saved {
                Text(profile.name).font(.headline)
                footnote("\(profile.model) · \(profile.local ? "On the office host" : "Hosted")")
                if let effort = profile.effectiveEffort.nonempty { footnote("Reasoning · \(effort)") }
            }
        } else {
            if let account = flow.selectedAccount {
                if !account.detail.isEmpty && flow.models.isEmpty { footnote(account.detail) }
                if let host = URLComponents(string:account.baseURL)?.host, flow.requiresKey {
                    footnote("API destination · " + host)
                }
            }
            if flow.manualConnection && flow.provider.customAddress {
                label("Server address")
                TextField(flow.provider.placeholder,text:Binding(get:{flow.address},set:{ next in
                    flow.address = next
                    flow.key = ""
                    flow.resetModel()
                })).rawInput()
                if !flow.provider.accepts(flow.address) { footnote("Use HTTPS or a loopback address. Leave out passwords and query parameters.") }
                else if flow.provider.localService { footnote("Loopback points to the office host.") }
            }
            if flow.provider != .codex && (flow.manualConnection || flow.requiresKey && flow.connectedID.isEmpty) {
                if let url = SetupScan.accountURL(flow.selectedAccount?.loginURL) {
                    Link("Open provider key settings ↗",destination:url).font(.subheadline.weight(.medium))
                }
                SecureField(flow.requiresKey ? "API key" : "API key, if required",text:Binding(get:{flow.key},set:{ next in
                    flow.key = next
                    flow.resetModel()
                })).rawInput().privacySensitive()
                footnote("This key is for \(flow.selectedAccount?.name ?? flow.provider.name). Saving a profile stores its key with the office host.")
            }
        }
        if flow.needsPolicy { enableHosted }
        else {
            if flow.mode != .saved { modelFields }
            if let profile = flow.effective, profile.ready {
                if flow.testedID == profile.id {
                    Label("Verified · \(profile.effectiveEffort.nonempty ?? "Provider default")",systemImage:"checkmark.circle.fill")
                        .foregroundStyle(ink.verified).font(.subheadline.weight(.medium))
                }
                main("Use for new briefs","arrow.right") {
                    flow.useModel { id in desk.selectedModel = id }
                }
                row("Test again","arrow.clockwise") { test() }
            } else if flow.mode == .saved || !flow.selectedModel.isEmpty {
                main(flow.mode == .saved || !flow.connectedID.isEmpty ? "Test model" : "Save and test","bolt") { test() }
                    .disabled(!flow.canTest)
                footnote(flow.hosted ? "A hosted test may use your plan or API credits." : "The test asks the model for a short reply.")
            }
        }
    }

    private func test() {
        if flow.hosted { flow.consent = .test } else { flow.test() }
    }

    @ViewBuilder private var modelFields: some View {
        if flow.models.isEmpty && flow.mode == .choose {
            main("Find models","magnifyingglass") { flow.loadModels() }
                .disabled(!flow.provider.accepts(flow.address) || (flow.requiresKey && flow.key.trimmed.isEmpty))
        }
        if !flow.models.isEmpty && flow.mode == .choose {
            Picker("Model",selection:Binding(get:{flow.modelID},set:{ flow.selectModel($0) })) {
                ForEach(flow.models) { model in Text(model.label).tag(model.id) }
            }.pickerStyle(.menu)
        }
        if flow.mode == .manual {
            TextField("Model ID",text:Binding(get:{flow.manual},set:{ next in
                flow.manual = next
                flow.effort = "auto"
                flow.clearCheck()
            })).rawInput()
        }
        if flow.provider != .codex {
            Button(flow.mode == .manual ? "Use catalog" : "Enter a model ID") {
                if flow.mode == .manual { flow.manualEntry(false); flow.loadModels() }
                else { flow.manualEntry(true) }
            }.buttonStyle(.plain).foregroundStyle(ink.relay)
        }
        if let model = flow.metadata {
            if model.id != model.label { Text(model.id).font(.caption.monospaced()).textSelection(.enabled) }
            Picker("Reasoning",selection:Binding(get:{ flow.effort },set:{ next in
                flow.effort = next
                flow.clearCheck()
            })) {
                Text(model.defaultEffort?.nonempty.map { "Automatic · " + model.levelLabel($0,provider:flow.provider.id) } ?? "Automatic").tag("auto")
                ForEach(model.levels,id:\.self) { level in Text(model.levelLabel(level, provider:flow.provider.id)).tag(level) }
            }.pickerStyle(.menu)
            if model.levels.isEmpty { footnote("This connection reports no adjustable reasoning levels.") }
            else if model.source == "adapter" { footnote("Levels reflect the connector. Test the model to verify the selection.") }
            if let n = model.context, n > 0 {
                let actual = SetupCatalog.Model.contextLimit(n, local:!flow.hosted)
                footnote(actual < n
                    ? "\(actual.formatted()) tokens selected · \(n.formatted()) available"
                    : "\(n.formatted()) token context")
            }
        } else if flow.mode == .manual {
            footnote("The provider chooses the reasoning level.")
        }
    }

    private var enableHosted: some View {
        VStack(alignment:.leading,spacing:12) {
            footnote("Hosted access is off. Enabling it lets this office contact configured providers. Work you send may incur charges.")
            main("Allow hosted services","network") { flow.allowHosted() }
                .disabled(!studio.canSubmit)
        }
    }

    @ViewBuilder private var voice: some View {
        @Bindable var value = flow
        if studio.owner {
            if flow.voices != nil {
                let ready = flow.savedProfiles.filter(\.ready)
                if ready.isEmpty {
                    footnote("Connect and test a model before making a call. You can still preview a voice.")
                    row("Choose a model","cpu") { flow.back() }
                } else {
                    Picker("Director model",selection:$value.fast) {
                        if !ready.contains(where: { $0.id == flow.fast }) { Text("Choose a model").tag(flow.fast) }
                        ForEach(ready) { item in Text(item.name + (item.local ? " · Local" : " · Hosted")).tag(item.id) }
                    }.pickerStyle(.menu)
                }
                Picker("Voice",selection:Binding(get:{ flow.voiceProvider },set:{ flow.setVoice($0) })) {
                    Text("This device").tag("device")
                    ForEach(flow.voices?.providers.filter({ $0.tts && (!flow.mobileOffice || $0.id != "local") }) ?? []) {
                        Text($0.name).tag($0.id)
                    }
                }.pickerStyle(.menu)
            } else if !flow.busy {
                row("Check the voice service","arrow.clockwise") { flow.selectVoice() }
            }
        } else { footnote("Select a voice for this device. Your office owner manages model and provider access.") }
        if !flow.voiceGroups.isEmpty { voiceShelf }
        if flow.voiceProvider == "device" {
            Picker("Apple voice",selection:$value.speaker) {
                Text("System voice").tag("")
                ForEach(flow.speakers) { item in Text("\(item.name) · \(item.language)").tag(item.id) }
            }.pickerStyle(.menu)
            preview
        } else {
            if let choice = flow.selectedVoice, !flow.usableChoice {
                Text(choice.name).font(.headline).privacySensitive()
                footnote("Selected from your library. Connect the account to check availability and play a sample.")
            }
            if flow.needsPolicy { enableHosted }
            else if let provider = flow.selectedVoiceProvider { voiceFields(provider) }
        }
        if studio.owner, let prefs = flow.voices {
            DisclosureGroup("Conversation settings", isExpanded:$compactVoice) {
                VStack(alignment:.leading, spacing:10) {
                    Picker("Parallel review",selection:$value.review) {
                        Text("Off").tag("")
                        ForEach(flow.savedProfiles.filter(\.ready)) { item in Text(item.name).tag(item.id) }
                        if !flow.review.isEmpty && !flow.savedProfiles.contains(where:{ $0.ready && $0.id == flow.review }) {
                            Text("Unavailable").tag(flow.review)
                        }
                    }.pickerStyle(.menu)
                    if !flow.mobileOffice {
                        Picker("Host transcription",selection:$value.stt) {
                            ForEach(prefs.providers) { provider in
                                Text(provider.name).tag(provider.id).disabled(!provider.ready || !provider.stt)
                            }
                        }.pickerStyle(.menu)
                        footnote("The host setting applies to clients that use its speech service. Apple dictation stays on this device.")
                    }
                }.padding(.top,10)
            }
        }
        row("Check microphone access","mic") { flow.checkPermissions() }
        if let warning = flow.voiceIssue { Text(warning).font(.footnote).foregroundStyle(ink.warning) }
        else if !flow.voiceHelp.isEmpty { footnote(flow.voiceHelp) }
        if flow.canApplyVoice {
            if flow.localHandsFree {
                main("Save and talk","phone") { flow.saveVoice { leave(.complete,speak:true) } }
                footnote("Your microphone opens when you choose Save and talk. Pauses send turns to local models.")
                row("Save and open office","arrow.right") { flow.saveVoice { leave(.complete) } }
            } else {
                main("Save and open office","arrow.right") { flow.saveVoice { leave(.complete) } }
                if studio.owner { footnote("Use the phone key to dictate. You review hosted requests before sending.") }
            }
        }
    }

    @ViewBuilder private func voiceFields(_ provider: SpeechProvider) -> some View {
        @Bindable var value = flow
        footnote(provider.detail)
        if provider.id != "local" {
            if provider.configured {
                Label("Key configured",systemImage:"key.fill").font(.subheadline)
                footnote("To replace this key, open Voices and playback in Settings.")
            } else {
                if let url = SetupScan.accountURL(flow.currentGroup?.loginURL) {
                    Link("Open provider key settings ↗",destination:url).font(.subheadline.weight(.medium))
                }
                SecureField("\(provider.name) voice API key",text:$value.voiceKey).rawInput().privacySensitive()
                footnote("Voice API access is separate from ChatGPT sign-in. The office host stores this key.")
                main("Save voice key","key") { flow.configureVoice() }.disabled(flow.voiceKey.trimmed.isEmpty)
            }
        }
        if provider.ready {
            if !provider.models.isEmpty {
                Picker("Voice model",selection:$value.voiceModel) {
                    ForEach(provider.models,id:\.self) { Text($0).tag($0) }
                }.pickerStyle(.menu)
            }
            if provider.id == "elevenlabs" || provider.id == "fish" {
                TextField("Name or language",text:$value.voiceSearch)
            }
            row(flow.choices.isEmpty ? "Check voices" : "Refresh voices","waveform") { flow.loadSpeakers() }
            if !flow.choices.isEmpty || !flow.voiceID.isEmpty {
                Picker("Speaker",selection:$value.voiceID) {
                    if !flow.choices.contains(where:{ $0.id == flow.voiceID }) {
                        Text(flow.voiceID == "local:default" ? "System default" : flow.voiceID).tag(flow.voiceID)
                    }
                    ForEach(flow.choices) { item in Text(item.name).tag(item.id) }
                }.pickerStyle(.menu)
                if !flow.nextPage.isEmpty { Button("More voices") { flow.loadSpeakers(more:true) } }
                if flow.usableChoice { preview }
            }
        } else if provider.id == "local" { footnote("No speech service is available on this host. Use This device for Apple speech.") }
    }

    private var preview: some View {
        HStack(spacing:12) {
            Button {
                if flow.hasPreview { flow.preview() } else { flow.consent = .synthesis }
            } label: {
                Label(flow.hasPreview ? "Play sample" : "Generate sample",systemImage:"play.fill")
            }.buttonStyle(.glass)
            Button { flow.playback?.stop() } label: {
                Image(systemName:"stop.fill").symbolControl()
            }.buttonStyle(.glass).accessibilityLabel("Stop sample")
        }
    }
    private func main(_ title:String, _ icon:String, _ action:@escaping () -> Void) -> some View {
        Button(action:action) {
            HStack(spacing:12) {
                Text(title).font(.headline).multilineTextAlignment(.leading)
                Spacer(minLength:0)
                Image(systemName:icon).font(.body.weight(.semibold))
            }
            .foregroundStyle(ink.dark ? Color.black : Color.white)
            .padding(.horizontal,8).padding(.vertical,5).frame(minHeight:34).frame(maxWidth:.infinity)
        }.buttonStyle(.glassProminent).tint(ink.dark ? .white : Color(hex:0x121416))
    }
    private func rowLabel(_ title:String,_ symbol:String) -> some View {
        HStack(spacing:13) {
            Image(systemName:symbol).frame(width:22)
            Text(title).font(.body.weight(.medium)).multilineTextAlignment(.leading)
            Spacer(minLength:0)
            Image(systemName:"chevron.forward").font(.footnote.bold()).foregroundStyle(ink.muted)
        }.frame(minHeight:44).contentShape(Rectangle())
    }
    private func row(_ title:String,_ symbol:String,_ action:@escaping () -> Void) -> some View {
        Button(action:action) { rowLabel(title,symbol) }.buttonStyle(.plain)
    }
    private func label(_ text:String) -> some View { Text(text).font(.subheadline.weight(.medium)) }
    private func footnote(_ text:String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(ink.muted).fixedSize(horizontal:false,vertical:true)
    }
}

private struct DetectedVoiceList: View {
    let flow: OfficeSetup
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    private func matches(_ fields:String...) -> Bool {
        search.trimmed.isEmpty || fields.contains { $0.localizedStandardContains(search.trimmed) }
    }
    private func choose(_ provider:String, id:String) {
        dismiss()
        if flow.page == .voice { flow.chooseVoice(provider,id:id) }
        else { flow.selectVoice(provider,id:id) }
    }
    var body: some View {
        NavigationStack {
            List {
                if flow.page != .voice {
                    Button("Set up voice services",systemImage:"slider.horizontal.3") {
                        dismiss()
                        flow.selectVoice()
                    }
                }
                ForEach(flow.voiceGroups.sorted(by:{ $0.source == "library" && $1.source != "library" })) { group in
                    let items = group.entries.filter { matches($0.name,$0.language,group.name) }
                    if !items.isEmpty {
                        Section {
                            ForEach(items) { voice in
                                entry(group.id,voice.id,voice.name,voice.language)
                            }
                        } header: {
                            Text(group.name + " · \(items.count)" + (group.verified ? "" : " · Connect to play"))
                        }
                    }
                }
                Section("This device · \(flow.speakers.count)") {
                    if matches("System voice") { entry("device","","System voice","") }
                    ForEach(flow.speakers.filter { matches($0.name,$0.language,"This device") }) { item in
                        entry("device",item.id,item.name,item.language)
                    }
                }
            }
            .searchable(text:$search,prompt:"Name, language or provider")
            .navigationTitle("Choose a voice").inlineTitle()
            .toolbar { SheetTitle() }
        }
    }
    private func entry(_ provider:String, _ id:String, _ name:String, _ language:String) -> some View {
        Button { choose(provider,id:id) } label: {
            HStack {
                Text(name).foregroundStyle(.primary).privacySensitive()
                Spacer()
                if !language.isEmpty { Text(language).foregroundStyle(.secondary).font(.caption) }
                if flow.voiceProvider == provider && id == (provider == "device" ? flow.speaker : flow.voiceID) {
                    Image(systemName:"checkmark")
                }
            }.frame(minHeight:34).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
