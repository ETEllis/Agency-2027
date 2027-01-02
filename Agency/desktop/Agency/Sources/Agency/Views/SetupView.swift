import SwiftUI
#if os(iOS)
import SafariServices
#endif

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
    @State private var choosingModel = false
    @State private var explainChatGPT = false
    @State private var showingHosting = false
    @State private var showingContacts = false
    @State private var signingOut = false
    #if os(iOS)
    @State private var authorization: ChatGPTAuthorization?
    #endif
    @AccessibilityFocusState private var readTitle: Bool

    init(studio: Studio) {
        _flow = State(initialValue: OfficeSetup(studio:studio))
    }

    private var studio: Studio { flow.studio }
    private var step: String {
        switch flow.page {
        case .account: flow.loginPending ? "Finish signing in" : flow.configured ? "Models and voices" : "Let’s get started"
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
                if flow.starter?.installing == true && flow.page == .account {
                    Button(flow.pausingDownload ? "Pausing…" : "Pause download",systemImage:"pause.circle") {
                        flow.pauseDownload()
                    }.buttonStyle(.glass).disabled(flow.pausingDownload)
                }
                if flow.busy && !flow.startingDownload {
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
        .sheet(isPresented:$choosingModel) { AccountModelList(flow:flow).editorSheet() }
        .alert("You’re using your ChatGPT plan",isPresented:$explainChatGPT) {
            Button("Got it") { flow.preferences.acknowledgeChatGPT() }
        } message: {
            Text("Eligible requests in Agency use your ChatGPT plan or credits. You can manage usage in ChatGPT settings.")
        }
        .sheet(isPresented:$choosingVoice) { DetectedVoiceList(flow:flow).editorSheet() }
        .sheet(isPresented:$showingContacts) {
            NavigationStack { ContactDesk(studio:studio).toolbar { SheetTitle() } }.editorSheet()
        }
        .sheet(isPresented:$showingHosting) {
            NavigationStack { HostingPage().toolbar { SheetTitle() } }.editorSheet()
        }
        .confirmationDialog("Sign out of ChatGPT in Agency?",isPresented:$signingOut,titleVisibility:.visible) {
            Button("Sign out",role:.destructive) { flow.signOut() }
        } message: { Text("This disconnects your ChatGPT account from this office.") }
        #if os(iOS)
        .onChange(of:flow.browserRequest) { _, url in
            authorization = url.map { ChatGPTAuthorization(url:$0) }
        }
        .sheet(item:$authorization,onDismiss:{
            flow.browserClosed()
            flow.resumeSignIn()
        }) { request in
            SignInBrowser(url:request.url).ignoresSafeArea()
        }
        #else
        .onChange(of:flow.browserRequest) { _, url in
            guard let url else { return }
            openURL(url)
            flow.browserClosed()
        }
        #endif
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
            if flow.page == .model && flow.provider == .codex && flow.signedIn &&
                flow.mode != .saved && !flow.needsPolicy && flow.preferences.shouldExplainChatGPT() {
                explainChatGPT = true
            }
            StudioFeedback.shared.signal(.mode)
        }
        .onChange(of: phase) {
            if phase == .background { flow.playback?.stop() }
            if phase == .active { flow.resumeSignIn() }
        }
        .onDisappear {
            if (!choosingVoice && !choosingModel && !showingContacts && !showingHosting && links.request == nil && flow.browserRequest == nil) || !flow.current {
                flow.finish()
            }
        }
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
            Button("Later") { leave(.later) }
                .buttonStyle(.plain).foregroundStyle(ink.muted).controlSize(.regular)
                .padding(.horizontal,8).frame(minHeight:36)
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

    private var localPlace: String {
        if !studio.usingNativeOffice { return "your office computer" }
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .pad ? "this iPad" : "this iPhone"
        #else
        return "this Mac"
        #endif
    }
    private func openLocal(_ id: String) {
        desk.selectedModel = id
        leave(.complete)
    }

    @ViewBuilder private var account: some View {
        if flow.loginPending { deviceLogin }
        else {
            localStart
            if let warning = flow.starterIssue {
                footnote(warning)
                row("Check download","arrow.clockwise") { flow.checkStarter() }
            }
            Divider()
            accounts
            row("Choose a voice","waveform") { flow.selectVoice() }
                .accessibilityHint("Apple voices, ElevenLabs, Fish Audio and other connected voices.")
            row("Link an existing office","link") { links.receive() }
            row("Keep working while I’m away","moon.stars") { showingHosting = true }
            DisclosureGroup("Advanced") {
                VStack(alignment:.leading,spacing:8) {
                    if !flow.scannedModels.isEmpty {
                        label("Models found")
                        modelList
                    }
                    manualConnections
                    if studio.owner {
                        row("Contact Desk · Email, texts and calls","tray.full") { showingContacts = true }
                        row("Invite another device","qrcode") { links.invite() }
                    }
                    if flow.canLogOut {
                        row("Sign out of ChatGPT","person.crop.circle.badge.minus") { signingOut = true }
                    }
                }.padding(.top,8)
            }
            HStack {
                if flow.scanning || flow.checkingLogin { ProgressView().controlSize(.small) }
                Text(flow.scanning || flow.checkingLogin ? "Checking your devices and accounts…" :
                    flow.inventorySummary)
                    .font(.caption).foregroundStyle(ink.muted).monospacedDigit()
                    .accessibilityAddTraits(.updatesFrequently)
                Spacer(minLength:4)
                Button { flow.open() } label: { Image(systemName:"arrow.clockwise").symbolControl() }
                    .buttonStyle(.glass).controlSize(.regular)
                    .disabled(flow.scanning || flow.checkingLogin)
                    .accessibilityLabel("Check again")
            }
            if let problem = flow.scanIssue { footnote(problem) }
        }
    }

    @ViewBuilder private var localStart: some View {
        let choice = flow.recommendation
        if flow.startingDownload || flow.starter?.installing == true {
            let download = flow.starter
            Label("Getting \(download?.name ?? "your model") ready",systemImage:"arrow.down.circle")
                .font(.headline)
            if let progress = download?.progress, let size = download?.size {
                ProgressView(value:progress) {
                    Text(progress == 1 ? "Finishing setup…" : "\(progress.formatted(.percent.precision(.fractionLength(0)))) of \(size)")
                        .font(.subheadline).monospacedDigit()
                }.accessibilityAddTraits(.updatesFrequently)
            } else { ProgressView("Preparing your model…") }
            footnote("Keep Agency open while it finishes. Your device’s voice is ready to use.")
        } else if let choice {
            let apple = choice.id == "apple"
            Label("Free on \(localPlace)",systemImage:"checkmark.circle.fill")
                .foregroundStyle(ink.verified).font(.subheadline.weight(.semibold))
            footnote(apple ? "Apple Intelligence can answer on \(localPlace). Your device reads replies aloud when you call."
                : "\(choice.label) can answer on \(localPlace) with your device’s voice. No sign-in needed.")
            main(apple ? "Start with Apple Intelligence" : "Start for free","arrow.right") {
                flow.startLocal(choice,done:openLocal)
            }.disabled(!studio.canSubmit)
            otherFreeModels(excluding:choice.id)
        } else if studio.checkingDeviceModel || (studio.deviceModelAvailability == .ready && studio.deviceModelIssue == nil) {
            ProgressView("Checking Apple Intelligence…")
        } else if let download = flow.starter, download.canInstall && (flow.mobileOffice || !flow.scanning) {
            Label("Free on \(localPlace)",systemImage:"lock.fill").font(.subheadline.weight(.semibold))
            let installed = download.state == "installed"
            footnote((installed ? "Use " : "Download ") + download.name + " to work privately with your device’s voice. No account needed.")
            if download.state == "failed" { footnote(download.detail.nonempty ?? "The download stopped. Please try again.") }
            let suffix = download.size.map { " · " + $0 } ?? ""
            let title = installed ? "Use this model" : (download.state == "failed" ? "Resume download" : "Download and start") + suffix
            main(title,installed ? "arrow.right" : "arrow.down.circle") {
                flow.downloadStarter(openLocal)
            }.disabled(!studio.canSubmit)
            otherFreeModels(excluding:download.profileID,excludingID:download.id)
            if let hint = studio.deviceModelIssue ?? studio.deviceModelAvailability?.explanation { footnote(hint) }
        } else if flow.scanning {
            ProgressView("Finding a free model…")
        } else {
            if let hint = studio.deviceModelIssue ?? studio.deviceModelAvailability?.explanation { footnote(hint) }
            footnote(flow.starter?.detail.nonempty ?? "No free model was found. Check again or use an account below.")
            otherFreeModels(excluding:"")
        }
    }

    @ViewBuilder private func otherFreeModels(excluding profileID: String, excludingID: String? = nil) -> some View {
        let installed = flow.savedProfiles.filter { $0.id != profileID && SetupLocalChoice.permitted($0) }
        let choices = (flow.starter?.choices ?? []).filter { option in
            option.id != excludingID && option.usable && option.state != "ready"
                && !installed.contains(where:{ $0.id == option.profileID && $0.model == option.id })
        }
        if !choices.isEmpty || !installed.isEmpty {
            DisclosureGroup("Other free models") {
                VStack(alignment:.leading,spacing:12) {
                    ForEach(installed) { profile in
                        row(profile.name.nonempty ?? profile.model,"checkmark.circle") {
                            flow.startLocal(.ready(profile),done:openLocal)
                        }
                    }
                    ForEach(choices) { option in
                        VStack(alignment:.leading,spacing:3) {
                            let installed = option.state == "installed"
                            row((installed ? "Use " : "Download ") + option.name + (installed ? "" : option.size.map { " · " + $0 } ?? ""),
                                installed ? "checkmark.circle" : "arrow.down.circle") {
                                flow.downloadStarter(id:option.id,openLocal)
                            }
                            if !option.detail.isEmpty { footnote(option.detail) }
                        }
                    }
                }.padding(.top,8)
            }.disabled(!studio.canSubmit)
        }
    }

    @ViewBuilder private var accounts: some View {
        if flow.canSignIn {
            Button { flow.chatGPT() } label: {
                Text("Continue with ChatGPT").font(.headline)
            }.buttonStyle(SetupActionStyle(primary:false))
            if flow.signedIn {
                Label("Signed in with ChatGPT",systemImage:"checkmark.circle").font(.footnote).foregroundStyle(ink.verified)
            } else if flow.hasChatGPTApp {
                footnote("ChatGPT is installed. Sign in with OpenAI to connect your account to Agency.")
            } else {
                footnote("Use your ChatGPT account. OpenAI will ask you to approve access.")
            }
        } else if flow.checkingLogin {
            ProgressView("Checking ChatGPT…").controlSize(.small)
        } else if flow.status?.codex.method == "apikey" || flow.status?.codex.method == "other" {
            footnote("Your computer uses a different sign-in. Choose an account below or switch to ChatGPT in Codex.")
        } else {
            row("Use ChatGPT from another computer","desktopcomputer") { links.receive() }
            footnote("Link an office signed in to ChatGPT. Having the ChatGPT app alone doesn’t connect your account.")
        }
        providerShelf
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

    @ViewBuilder private var providerShelf: some View {
        let providers = flow.scanProviders.filter { !$0.local && $0.provider != "codex" }
        let connected = providers.filter(\.configured)
        let available = providers.filter { !$0.configured }
        ForEach(connected) { account in
            row("Continue with \(account.name)","checkmark.circle") { flow.chooseScanned(account) }
        }
        if !available.isEmpty {
            DisclosureGroup("Connect another account") {
                VStack(alignment:.leading,spacing:2) {
                    ForEach(available) { account in
                        row(account.name,"key") { flow.chooseScanned(account) }
                    }
                }.padding(.top,6)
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
                ForEach(SetupProvider.allCases.filter { !$0.localService && !$0.builtIn && $0 != .codex }) { provider in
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
        if flow.browserSignIn, flow.status?.codex.browserURL != nil {
            footnote("Approve Agency on OpenAI’s sign-in page, then return here.")
            main("Reopen OpenAI sign-in","arrow.up.right") { flow.openSignInPage() }
            row("Check sign-in","arrow.clockwise") { flow.resumeSignIn() }
        } else if let challenge = flow.status?.codex, let code = challenge.userCode?.nonempty, let url = challenge.verification {
            footnote("Open the OpenAI sign-in page and enter this one-time code. Only enter a code you requested yourself.")
            Text(code).font(.title.monospaced().weight(.semibold)).textSelection(.enabled)
                .frame(maxWidth:.infinity).padding(.vertical,12).privacySensitive()
                .background(ink.layer,in:.rect(cornerRadius:16))
            main("Open OpenAI","arrow.up.right") { openURL(url) }
            footnote("Waiting for sign-in. Return here when it’s complete.")
        } else if flow.status?.codex.state == "pending" {
            footnote("This sign-in link couldn’t be verified. Cancel and try again.")
        } else {
            ProgressView("Preparing sign-in…")
            footnote("If you started on another device, finish there.")
        }
        row("Cancel sign-in","xmark") { flow.cancelSignIn() }
    }

    @ViewBuilder private var model: some View {
        if flow.mode == .saved {
            if let profile = flow.saved {
                Text(profile.name).font(.headline)
                footnote(profile.local ? "Runs on \(localPlace)." : "Uses your connected account.")
                if let effort = profile.effectiveEffort.nonempty { footnote("Reasoning · \(effort)") }
            }
        } else if flow.manualConnection && flow.provider.customAddress {
            label("Server address")
            TextField(flow.provider.placeholder,text:Binding(get:{ flow.address },set:flow.updateAddress)).rawInput()
            if !flow.provider.accepts(flow.address) { footnote("Use HTTPS or a local address without passwords or query parameters.") }
            else if flow.provider.localService { footnote("The address is relative to the computer running your office.") }
        }
        if flow.needsPolicy { enableHosted }
        else if flow.provider == .codex && flow.mode != .saved && !flow.signedIn {
            main("Continue with ChatGPT","arrow.up.right") { flow.chatGPT() }
        } else {
            if flow.mode != .saved {
                if flow.provider == .codex {
                    chatGPTUsage
                } else if flow.manualConnection || (flow.requiresKey && flow.connectedID.isEmpty) {
                    modelKey
                }
                modelFields
            }
            if let profile = flow.effective, profile.ready {
                if flow.testedID == profile.id {
                    Label("Connected",systemImage:"checkmark.circle.fill")
                        .foregroundStyle(ink.verified).font(.subheadline.weight(.medium))
                }
                main("Continue with this model","arrow.right") {
                    flow.useModel { id in desk.selectedModel = id }
                }
                row("Test again","arrow.clockwise") { test() }
            } else if flow.mode == .saved || !flow.selectedModel.isEmpty {
                main(flow.mode == .saved || !flow.connectedID.isEmpty ? "Test connection" : "Connect and test","bolt") { test() }
                    .disabled(!flow.canTest)
                footnote(flow.hosted ? "A short test can use your plan or credits. You’ll confirm before it runs." :
                    "Agency will ask for a short reply to check this model.")
            }
        }
    }

    private var chatGPTUsage: some View {
        VStack(alignment:.leading,spacing:6) {
            label("Using ChatGPT plan")
            if let url = URL(string:"https://chatgpt.com/settings/usage") {
                Link("Manage usage",destination:url)
            }
        }
    }

    @ViewBuilder private var modelKey: some View {
        let account = flow.selectedAccount?.name ?? flow.provider.name
        if let url = SetupScan.accountURL(flow.selectedAccount?.loginURL) {
            Link("Get a key from \(account) ↗",destination:url).font(.subheadline.weight(.medium))
        }
        SecureField(flow.requiresKey ? "\(account) API key" : "API key, if needed",
            text:Binding(get:{flow.key},set:flow.updateKey)).rawInput().privacySensitive()
        let destination = URLComponents(string:flow.address)?.host ?? account
        footnote("Pasting a key checks your models with \(destination). Agency saves the key only when you connect.")
        if !studio.usingNativeOffice { footnote("This key goes through the linked office on \(studio.state.host).") }
    }

    private func test() {
        if flow.hosted { flow.consent = .test } else { flow.test() }
    }

    @ViewBuilder private var modelFields: some View {
        if flow.modelLookup.loading {
            ProgressView("Looking up your models…").controlSize(.small)
        } else if let problem = flow.modelLookup.problem { footnote(problem) }
        if !flow.models.isEmpty && flow.mode == .choose {
            if flow.models.count > 12 {
                row(flow.metadata?.label ?? "Choose a model","cpu") { choosingModel = true }
                    .accessibilityLabel("Model, \(flow.metadata?.label ?? "Choose a model")")
            } else {
                Picker("Model",selection:Binding(get:{flow.modelID},set:flow.selectModel)) {
                    ForEach(flow.models) { model in Text(model.label).tag(model.id) }
                }.pickerStyle(.menu)
            }
        }
        if let model = flow.metadata {
            if !model.levels.isEmpty {
                Picker("Reasoning",selection:Binding(get:{ flow.effort },set:{ next in
                    flow.effort = next
                    flow.clearCheck()
                })) {
                    Text(model.supportedDefault.map { "Automatic · " + model.levelLabel($0,provider:flow.provider.id) } ?? "Automatic").tag("auto")
                    ForEach(model.levels,id:\.self) { level in Text(model.levelLabel(level, provider:flow.provider.id)).tag(level) }
                }.pickerStyle(.menu)
                .id(model.id)
            } else { footnote("This model manages reasoning automatically.") }
        }
        if flow.mode == .manual {
            TextField("Model ID",text:Binding(get:{flow.manual},set:{ next in
                flow.manual = next
                flow.effort = "auto"
                flow.clearCheck()
            })).rawInput()
            Button("Choose from the list") { flow.manualEntry(false); flow.loadModels() }
                .buttonStyle(.plain).foregroundStyle(ink.relay)
        } else if !flow.modelLookup.loading {
            if flow.models.isEmpty && (flow.modelLookup.problem != nil || flow.manualConnection && !flow.requiresKey || flow.provider == .codex) {
                row("Check models","arrow.clockwise") { flow.loadModels() }
                    .disabled(!flow.provider.accepts(flow.address) || (flow.requiresKey && flow.key.trimmed.isEmpty))
            }
            if flow.provider != .codex || flow.metadata != nil {
                DisclosureGroup("Advanced") {
                    VStack(alignment:.leading,spacing:8) {
                        if let model = flow.metadata {
                            if model.id != model.label { Text(model.id).font(.caption.monospaced()).textSelection(.enabled) }
                            if let count = model.context, count > 0 {
                                let actual = SetupCatalog.Model.contextLimit(count, local:!flow.hosted)
                                footnote(actual < count ? "\(actual.formatted()) tokens selected · \(count.formatted()) available" :
                                    "\(count.formatted()) token context")
                            }
                            if model.source == "adapter" { footnote("Test the connection to verify these reasoning options.") }
                            if !flow.requiresKey || !flow.key.trimmed.isEmpty {
                                row("Refresh models","arrow.clockwise") { flow.loadModels() }
                            }
                        }
                        if flow.provider != .codex { row("Enter a model ID","keyboard") { flow.manualEntry(true) } }
                    }.padding(.top,6)
                }
            }
        }
    }

    private var enableHosted: some View {
        let signIn = flow.page == .model && flow.provider == .codex && flow.mode != .saved && !flow.signedIn
        return VStack(alignment:.leading,spacing:12) {
            footnote("This office is set to work locally. Allow online services to check linked accounts and send requests you choose. Your provider may charge for use.")
            main(signIn ? "Allow and continue with ChatGPT" : "Allow online services","network") { flow.allowHosted() }
                .disabled(!studio.canSubmit)
            row("Keep working locally","lock") { flow.back() }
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
                    ForEach(flow.voices?.providers.filter({ $0.tts }) ?? []) {
                        Text($0.id == "local" ? "Office voices" : $0.name).tag($0.id)
                    }
                }.pickerStyle(.menu)
            } else if !flow.busy {
                row("Check the voice service","arrow.clockwise") { flow.selectVoice() }
            }
        } else { footnote("Select a voice for this device. Your office owner manages model and provider access.") }
        if !flow.voiceGroups.isEmpty && flow.voiceProvider == "device" { voiceShelf }
        if flow.voiceProvider == "device" {
            Picker("Apple voice",selection:$value.speaker) {
                Text("System voice").tag("")
                ForEach(flow.speakers) { item in Text("\(item.name) · \(item.language)").tag(item.id) }
            }.pickerStyle(.menu)
            preview
        } else {
            if let choice = flow.selectedVoice, !flow.usableChoice, flow.voiceKey.isEmpty {
                Text(choice.name).font(.headline).privacySensitive()
                footnote("Selected from your library. Connect the account to check availability and play a sample.")
            }
            if flow.needsPolicy { enableHosted }
            else if let provider = flow.selectedVoiceProvider { voiceFields(provider) }
        }
        if studio.owner, let prefs = flow.voices {
            DisclosureGroup("Advanced", isExpanded:$compactVoice) {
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
            main("Open my office","arrow.right") { flow.saveVoice { leave(.complete) } }
            if flow.localHandsFree {
                row("Save and talk","phone") { flow.saveVoice { leave(.complete,speak:true) } }
                footnote("Save and talk opens your microphone. Pauses send your words to the local model.")
            } else if studio.owner { footnote("You can review online requests before sending.") }
        }
    }

    @ViewBuilder private func voiceFields(_ provider: SpeechProvider) -> some View {
        @Bindable var value = flow
        if provider.id != "local" {
            if provider.configured {
                Label("Account connected",systemImage:"checkmark.circle").font(.subheadline)
                DisclosureGroup("Use a different key") { voiceKeyField(provider).padding(.top,8) }
            } else { voiceKeyField(provider) }
        }
        if flow.voiceLookup.loading {
            ProgressView("Finding voices and speech models…").controlSize(.small)
        } else if let error = flow.voiceLookup.problem {
            footnote(error)
            row("Check again","arrow.clockwise") { flow.loadSpeakers() }
        } else if provider.ready && flow.voiceKey.isEmpty || flow.voiceLookup.result != nil {
            if let detail = flow.voiceLookup.result?.detail { footnote(detail) }
            if !flow.voiceVersions.isEmpty && provider.id != "local" {
                Picker("Speech model",selection:$value.voiceModel) {
                    ForEach(flow.voiceVersions,id:\.self) { version in Text(version).tag(version) }
                }.pickerStyle(.menu)
            }
            if !flow.choices.isEmpty || !flow.voiceID.isEmpty {
                if flow.choices.count > 8 { TextField("Find a voice or language",text:$value.voiceSearch) }
                let matching = flow.matchingVoices
                if matching.isEmpty && !flow.voiceSearch.isEmpty {
                    footnote("No matching voices. Try another name or language.")
                } else {
                    Picker("Voice",selection:$value.voiceID) {
                        if !matching.contains(where:{ $0.id == flow.voiceID }) {
                            Text(flow.voiceID == "local:default" ? "System default" :
                                 flow.selectedVoice?.name ?? "Choose a voice").tag(flow.voiceID)
                        }
                        ForEach(matching) { item in Text(item.name + (item.language.isEmpty ? "" : " · " + item.language)).tag(item.id) }
                    }.pickerStyle(.menu).privacySensitive()
                }
                if !flow.nextPage.isEmpty { Button("More voices") { flow.loadSpeakers(more:true) } }
                if flow.usableChoice { preview }
            } else if flow.voiceLookup.result != nil { footnote("This account didn’t return any voices.") }
            if provider.ready && flow.voiceKey.isEmpty {
                row("Refresh voices","arrow.clockwise") { flow.loadSpeakers() }
            }
        } else if provider.id == "local" { footnote("Choose This device to use Apple speech.") }
        if flow.canConnectVoice {
            main(provider.configured ? "Replace saved key" : "Connect \(provider.name)","key") { flow.configureVoice() }
        }
    }

    private func voiceKeyField(_ provider: SpeechProvider) -> some View {
        VStack(alignment:.leading,spacing:10) {
            if let url = SetupScan.accountURL(flow.currentGroup?.loginURL) {
                Link("Get a key from \(provider.name) ↗",destination:url).font(.subheadline.weight(.medium))
            }
            SecureField("\(provider.name) API key",text:Binding(get:{flow.voiceKey},set:flow.updateVoiceKey))
                .rawInput().privacySensitive()
            footnote(flow.hasVoiceCatalog ?
                "Pasting a key checks your voices and speech models. Only Connect saves the key with this office." :
                "Your voice key is separate from ChatGPT sign-in. Connect to save it with this office.")
            if !studio.usingNativeOffice { footnote("This key goes through the linked office on \(studio.state.host).") }
        }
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
        }.buttonStyle(SetupActionStyle(primary:true))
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

/// Explicit fills keep the two main choices legible in an inactive window
/// and when the system reduces transparency.
private struct SetupActionStyle: ButtonStyle {
    @Environment(\.studioInk) private var ink
    @Environment(\.isEnabled) private var enabled
    let primary: Bool
    func makeBody(configuration: Configuration) -> some View {
        let face = ink.dark ? Color.white : Color(hex:0x121416)
        let text = ink.dark ? Color.black : Color.white
        return configuration.label
            .foregroundStyle(primary ? text : ink.ink)
            .padding(.horizontal,20).padding(.vertical,10)
            .frame(maxWidth:.infinity,minHeight:48)
            .background(primary ? face : ink.layer,in:.capsule)
            .overlay(Capsule().strokeBorder(ink.line,lineWidth:1))
            .contentShape(.capsule)
            .opacity(enabled ? configuration.isPressed ? 0.74 : 1 : 0.45)
    }
}

private struct AccountModelList: View {
    let flow: OfficeSetup
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    private var matches: [SetupCatalog.Model] {
        guard let query = search.nonempty else { return flow.models }
        return flow.models.filter { $0.label.localizedStandardContains(query) || $0.id.localizedStandardContains(query) }
    }
    var body: some View {
        NavigationStack {
            List(matches) { model in
                Button {
                    dismiss()
                    flow.selectModel(model.id)
                } label: {
                    HStack {
                        Text(model.label).foregroundStyle(.primary)
                        Spacer()
                        if model.id == flow.modelID { Image(systemName:"checkmark") }
                    }.frame(minHeight:36).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            .navigationTitle("Choose a model").inlineTitle()
            .searchable(text:$search,prompt:"Model name")
            .toolbar { SheetTitle() }
        }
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

#if os(iOS)
private struct ChatGPTAuthorization: Identifiable {
    let id = UUID()
    let url: URL
}

/// The official authorization website is entirely in Safari. Agency never
/// observes the browser, cookies, credentials or returned authorization code.
private struct SignInBrowser: UIViewControllerRepresentable {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    func makeCoordinator() -> Coordinator { Coordinator(dismiss:dismiss) }
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let browser = SFSafariViewController(url:url)
        browser.delegate = context.coordinator
        return browser
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let dismiss: DismissAction
        init(dismiss: DismissAction) { self.dismiss = dismiss }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
            Task { @MainActor [dismiss] in dismiss() }
        }
    }
}
#endif
