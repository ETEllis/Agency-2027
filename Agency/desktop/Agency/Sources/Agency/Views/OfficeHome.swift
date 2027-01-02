import SwiftUI

struct PairOffice: View {
    @Environment(OfficeLinks.self) private var links
    @AppStorage(OfficeWindow.preference) private var window: OfficeWindow = .observatory
    @Environment(Studio.self) private var studio
    @Environment(\.studioInk) private var ink
    #if os(macOS)
    @State private var address = "http://127.0.0.1:7463"
    #else
    @State private var address = ""
    #endif
    @State private var token = ""
    @State private var pin = ""
    @State private var remember = true
    @State private var advanced = false

    var body: some View {
        OfficeStage { width, vertical in
            VStack(alignment: .leading, spacing: 22) {
                Signature()
                    .foregroundStyle(ink.dark || (window != .observatory) ? Color.white : Color(hex: 0x101114))
                    .shadow(color: window != .observatory ? .black.opacity(0.4) : .clear, radius: 6)
                VStack(alignment: .leading, spacing: 19) {
                    Text("Open your office").font(.title2.weight(.semibold))
                    #if os(macOS)
                    if PackagedOffice.shared.available {
                        Button("Work on this Mac", systemImage:"desktopcomputer") {
                            Task { await studio.openLocal() }
                        }.buttonStyle(.glassProminent).disabled(studio.openingLocal || studio.isValidating)
                    }
                    #else
                    Button("Work on this device", systemImage:"house") {
                        Task { await studio.openDeviceOffice() }
                    }.buttonStyle(.glassProminent).disabled(studio.openingLocal || studio.isValidating)
                    #endif
                    Button("Use an invitation",systemImage:"link") { links.receive() }.buttonStyle(.glass)
                    Text("To link a computer you already use, open Agency on it and choose Settings → Devices and access.")
                        .foregroundStyle(ink.muted).font(.subheadline)
                    DisclosureGroup("Advanced", isExpanded:$advanced) {
                        VStack(alignment:.leading,spacing:12) {
                            #if os(macOS)
                            if !PackagedOffice.shared.available {
                                Text("To run an office in Terminal on this Mac, start the service first.").font(.subheadline)
                                Text("agency studio serve").font(.body.monospaced()).textSelection(.enabled)
                            }
                            #endif
                            credentials
                            Text("For a private certificate, verify the SHA-256 fingerprint with the other computer before pairing.")
                                .font(.footnote).foregroundStyle(ink.muted)
                            TextField("SHA-256 · optional", text:$pin).rawInput()
                            Toggle("Remember in Keychain", isOn:$remember).toggleStyle(.switch)
                            Button {
                                Task { await connect() }
                            } label: {
                                Text(studio.isValidating ? "Connecting…" : "Connect")
                                    .font(.headline).frame(maxWidth:.infinity).padding(.vertical,5)
                            }
                            .buttonStyle(.glassProminent).tint(StudioInk.enamel)
                            .keyboardShortcut(.defaultAction)
                            .disabled(studio.isValidating || address.trimmed.isEmpty || token.trimmed.isEmpty)
                        }.padding(.top,6)
                    }
                }
                .padding(width > 405 ? 30 : 20)
                .textFieldStyle(.roundedBorder).controlSize(.large)
                .modifier(Letterstock())
            }.frame(maxWidth: 488, alignment: .leading)
        }
    }

    private var credentials: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Office address").font(.subheadline.weight(.medium))
            TextField("https://office.example", text: $address)
                .textContentType(.URL).rawInput()
                #if os(iOS)
                .keyboardType(.URL)
                #endif
            Text("Device token").font(.subheadline.weight(.medium)).padding(.top, 10)
            SecureField("Paste a device token", text: $token).rawInput().privacySensitive()
        }
    }

    private func connect() async {
        do { try await studio.connect(OfficeIdentity(address, token: token, pin: pin), remember: remember) }
        catch { studio.show("Check pairing",error) }
    }
}

struct OfficeHome: View {
    @AppStorage(OfficeWindow.preference) private var window: OfficeWindow = .observatory
    @Environment(Studio.self) private var studio
    @Environment(Desk.self) private var desk
    @Environment(\.studioInk) private var ink
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @FocusState private var focus: Bool
    @State private var includeHistory = false
    @State private var accessExpanded = false
    @State private var askHosted = false
    @State private var needsBrief = false
    @AppStorage(OfficeFinish.preference) private var finish: OfficeFinish = .limestone
    @Namespace private var shelf
    @ScaledMetric(relativeTo: .title2) private var briefSize = 23
    private var current: Preset? { studio.state.preset(desk.selectedTeam) ?? studio.state.presets.first }
    private var quick: [Preset] {
        let fixed = ["director", "pair", "studio", "research", "launch"]
        let choices = fixed.contains(desk.selectedTeam) ? fixed : [desk.selectedTeam] + fixed
        return choices.compactMap(studio.state.preset)
    }

    private var runs: [Job] {
        let recent = studio.state.latest
        let prioritized = recent.filter { !$0.finished } + recent.filter(\.finished)
        return includeHistory ? prioritized : Array(prioritized.prefix(2))
    }

    var body: some View {
        OfficeStage(floating: true) { width, vertical in
            VStack(alignment: .leading, spacing: 15) {
                if vertical || !studio.state.pending.isEmpty {
                    HStack {
                        if vertical {
                            Signature().foregroundStyle(ink.dark || window != .observatory ? Color.white : Color(hex: 0x101114))
                                .shadow(color: window != .observatory ? .black.opacity(0.55) : .clear, radius: 6)
                        }
                        Spacer()
                        if !studio.state.pending.isEmpty {
                            Button {
                                desk.reviewPath = []
                                desk.area = .decisions
                            } label: {
                                Label("\(studio.state.pending.count) to review", systemImage: "hand.raised.fill")
                                    .font(.subheadline.weight(.medium))
                            }
                            .buttonStyle(.glass).controlSize(.large)
                            .accessibilityHint("Review pending decisions").deskControl()
                        }
                    }
                }
                machine(width)
                if studio.owner && !studio.state.available.contains(where:\.ready) {
                    Button("Finish setup",systemImage:"wand.and.stars") { desk.showSetup = true }
                        .buttonStyle(.glass).controlSize(.large).deskControl()
                }
                if !studio.state.jobs.isEmpty { recentWork }
                else if studio.state.preset("checkout") != nil {
                    HStack {
                        Spacer()
                        Button {
                            if current?.id != "checkout" { StudioFeedback.shared.signal(.select) }
                            desk.selectedTeam = "checkout"
                            if desk.intent.trimmed.isEmpty {
                                desk.intent = "Test one-tap checkout with two discounts. Apply the better discount once."
                            }
                            focus = true
                        } label: {
                            Label("Try the checkout rehearsal", systemImage: "play.circle.fill")
                                .font(.body.weight(.medium)).padding(.horizontal, 4)
                        }
                        .buttonStyle(.glass).controlSize(.large).deskControl()
                        Spacer()
                    }
                }
            }
        }
        .onChange(of: desk.focus) { focus = true }
        .onChange(of: desk.talk?.id) { _, id in if id != nil { focus = false } }
        .onChange(of: desk.intent) { if !desk.intent.isEmpty { needsBrief = false } }
        .refreshable { await studio.refresh(force: true) }
        .confirmationDialog("Use this hosted profile?", isPresented: $askHosted) {
            Button("Send brief and run") { launch() }
        } message: {
            Text("This sends the brief to the selected provider. Usage charges may apply.")
        }
        #if os(iOS)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .toolbarVisibility(.hidden, for: .navigationBar)
        #endif
    }

    private func machine(_ width: CGFloat) -> some View {
        let pad: CGFloat = width < 430 ? 10 : 14
        let span = max(1, width - 2 * pad)
        let compact = width < 445
        let rail: CGFloat = compact ? 52 : 77
        let vertical = textSize.isAccessibilitySize || width < 316
        return VStack(alignment: .leading, spacing: compact ? 11 : 14) {
            if vertical {
                letter(span)
                HStack {
                    directorPhone(52)
                    Spacer()
                    DeskViewFinder { EmptyView() }
                    Spacer()
                    enamel(88)
                }
            } else {
                HStack(spacing: pad) {
                    letter(span - rail - pad)
                    VStack(spacing: compact ? 18 : 23) {
                        directorPhone(rail)
                        DeskViewFinder {
                            SpeakerGrille().frame(width: rail * 0.53, height: rail * 0.40).accessibilityHidden(true)
                        }
                        enamel(rail)
                    }
                    .frame(width: rail)
                }
            }
            shelfView(span)
            if let current {
                Text(current.summary)
                    .font(.subheadline).multilineTextAlignment(.center)
                    .foregroundStyle(ink.muted).lineLimit(textSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 7).padding(.bottom, 4)
            }
        }
        .padding(pad)
        .modifier(Letterstock())
    }

    private func letter(_ width: CGFloat) -> some View {
        @Bindable var route = desk
        let pad: CGFloat = width < 300 ? 13 : 20
        return VStack(alignment: .leading, spacing: 14) {
            if let current {
                HStack(spacing: 7) {
                    NavigationLink(value: Destination.team(current.id)) {
                        HStack(spacing: 8) {
                            Medallion(index: current.sealIndex, mode: .emblem, diameter: 23)
                                .id(current.id)
                                .transition(reduce ? .identity : .scale(scale: 0.77).combined(with: .opacity))
                            Text(current.name).font(.headline).foregroundStyle(ink.ink).lineLimit(2)
                            Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(ink.muted)
                        }.contentShape(Rectangle()).multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Inspect people, roles and permissions").deskControl()
                    Spacer(minLength: 0)
                    if width > 362 && !textSize.isAccessibilitySize {
                        Text(current.peopleCaption).font(.subheadline).foregroundStyle(ink.muted)
                    }
                    Button {
                        withAnimation(reduce ? nil : .snappy) { accessExpanded.toggle() }
                    } label: {
                        Label(accessExpanded ? "Hide access" : "Check access", systemImage: accessExpanded ? "chevron.up" : "info.circle")
                            .labelStyle(.iconOnly).font(.title3).symbolControl()
                    }
                    .buttonStyle(.plain).foregroundStyle(ink.ink)
                    .help("What this team can access").deskControl()
                }
                if accessExpanded {
                    Text(current.peopleCaption + " · " + current.access.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(ink.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
            }
            TextField(
                "New brief", text: $route.intent,
                prompt: Text(needsBrief ? "Write a brief to get started." : "What’s on your mind?")
                    .foregroundColor(ink.muted),
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(.system(size: width < 310 && !textSize.isAccessibilitySize ? 20 : briefSize, weight: .regular))
            .foregroundStyle(ink.ink)
            .lineSpacing(4).lineLimit(2...8)
            .focused($focus).accessibilityLabel("New brief")
            .frame(maxWidth: .infinity, minHeight: width < 300 ? 68 : 96, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture { focus = true }
            .deskControl(focusBlankBrief: !focus && desk.intent.isEmpty ? { @MainActor in focus = true } : nil)
            if !studio.owner {
                Picker("Room", selection: $route.assignedRoom) {
                    Text("Choose a permitted room").tag("")
                    ForEach(studio.state.rooms) { Text($0.name).tag($0.id) }
                }.pickerStyle(.menu).deskControl()
            }
            if studio.state.profile(desk.selectedModel.nonempty ?? studio.preferredModel)?.provider == "codex",
               let usage = URL(string:"https://chatgpt.com/settings/usage") {
                ViewThatFits(in:.horizontal) {
                    HStack { Text("Using ChatGPT plan"); Link("Manage usage",destination:usage).deskControl() }
                    VStack(alignment:.leading) { Text("Using ChatGPT plan"); Link("Manage usage",destination:usage).deskControl() }
                }.font(.caption)
            }
            HStack(spacing: width < 300 ? 2 : 6) {
                modelMenu.deskControl()
                Spacer(minLength: 0)
                FieldNotesButton().deskControl()
                Button {
                    Task { await studio.refresh(force: true) }
                } label: {
                    Label("Refresh office", systemImage: "arrow.triangle.2.circlepath")
                        .labelStyle(.iconOnly).font(.callout).symbolControl()
                }.buttonStyle(.plain).foregroundStyle(ink.muted).help("Refresh office").deskControl()
            }
        }
        .padding(.horizontal, pad).padding(.top, 13).padding(.bottom, 7)
        .frame(width: max(width, 1))
        .background {
            let well = RoundedRectangle(cornerRadius: 22, style: .continuous)
            well.fill(finish.paper(dark: ink.dark)
                        .shadow(.inner(color: .black.opacity(ink.dark ? 0.55 : 0.17), radius: 3.5, y: 2)))
                .overlay(well.strokeBorder(focus ? ink.relay.opacity(0.52) : ink.line, lineWidth: focus ? 1.25 : 0.7))
        }
    }

    private func directorPhone(_ diameter: CGFloat) -> some View {
        DirectorPhoneKey(context: TalkContext(room: studio.owner ? nil : desk.assignedRoom.nonempty),
                         diameter: diameter).deskControl()
    }

    private func enamel(_ width: CGFloat) -> some View {
        Button(action: submit) {
            HStack(spacing: 4) {
                if studio.sending {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Go").font(.system(size: width < 60 ? 14 : 18, weight: .bold))
                    Image(systemName: "arrow.right").font(.system(size: width < 60 ? 11 : 15, weight: .medium))
                }
            }
            .foregroundStyle(Color(hex: 0x2B160A))
            .frame(width: width - 6, height: max(44, width * 0.83))
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: 0xFFCA74), Color(hex: 0xFF8A26)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.58), lineWidth: 1))
                    .shadow(color: Color(hex: 0x733610), radius: 0.4, y: 2)
            }
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .glassEffect(.clear.tint(StudioInk.enamel.opacity(0.4)).interactive(), in: .rect(cornerRadius: 16))
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 19).fill(ink.line.shadow(.inner(color: .black.opacity(0.38), radius: 1, y: 1))))
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(!studio.canSubmit || current == nil)
        .accessibilityLabel("Give the brief to your team")
        .help("Start assignment (⌘ Return)").deskControl()
    }

    private var modelMenu: some View {
        @Bindable var route = desk
        let provider = studio.state.profile(desk.selectedModel.nonempty ?? studio.preferredModel)
        return Menu {
            Picker("Model profile", selection: $route.selectedModel) {
                Text("Office default").tag("")
                ForEach(studio.state.available.filter { studio.owner || $0.local }) { item in
                    Text(item.name + (item.local ? " · Local" : " · Hosted")).tag(item.id)
                }
            }
            Divider()
            if studio.owner {
                Button("Set up models and voice", systemImage:"slider.horizontal.3") { desk.showSetup = true }
            }
            Button("Check connections", systemImage: "network") { desk.settingsPath = [.models]; desk.area = .settings }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: provider?.local == true ? "desktopcomputer" : "cpu")
                Text(provider?.name.nonempty ?? "Office default").lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.caption2.bold())
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(ink.muted)
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel("Model profile, \(provider?.name ?? "Office default")")
    }

    private func shelfView(_ width: CGFloat) -> some View {
        let fit = width / CGFloat(max(1, quick.count + 1))
        let size: CGFloat = textSize.isAccessibilitySize ? max(116, briefSize * 3.3) : min(96, max(51, fit))
        let total = size * CGFloat(quick.count + 1)
        let spacing: CGFloat = max(0, (width - total) / CGFloat(max(1, quick.count)))
        return ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 7) {
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(quick) { team in
                        let selected = current?.id == team.id
                        Button {
                            if current?.id != team.id { StudioFeedback.shared.signal(.select) }
                            withAnimation(reduce ? nil : .snappy(duration: 0.26)) {
                                desk.selectedTeam = team.id
                                accessExpanded = false
                            }
                        } label: {
                            VStack(spacing: 8) {
                                ZStack {
                                    let well = min(55, size - 3)
                                    Circle().fill(ink.line.shadow(.inner(color: .black.opacity(0.28), radius: 1.8, y: 1.1)))
                                        .frame(width: well, height: well)
                                    Medallion(index: team.sealIndex, mode: .emblem, diameter: min(size-12, selected ? 44 : 40))
                                        .scaleEffect(selected ? 1.02 : 1)
                                    if selected {
                                        Circle().strokeBorder(ink.engraving, lineWidth: 1.65)
                                            .frame(width: well, height: well)
                                            .overlay(alignment: .bottom) {
                                                Capsule().fill(StudioInk.enamel)
                                                    .frame(width: 13, height: 4)
                                                    .overlay(Capsule().stroke(ink.engraving, lineWidth: 1.1))
                                                    .offset(y: 1.2)
                                            }
                                            .matchedGeometryEffect(id: "lens", in: shelf)
                                    }
                                }.frame(width: min(size, 58), height: min(size, 58))
                                Text(team.shelfName)
                                    .font(.caption.weight(selected ? .bold : .medium))
                                    .foregroundStyle(ink.engraving)
                                    .lineLimit(2).multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(width: size).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(team.name)
                        .accessibilityValue(team.summary)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .help(team.name + " · " + team.summary)
                    }
                    Button {
                        desk.area = .teams
                        desk.teamsPath = []
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: "square.grid.2x2")
                                .font(.system(size: 18, weight: .medium))
                                .frame(width: 43, height: 43)
                                .glassEffect(finish.control(opaque: opaque || ink.strong), in: .circle)
                                .frame(width: min(size, 58), height: min(size, 58))
                            Text("More").font(.caption.weight(.medium)).foregroundStyle(ink.engraving)
                        }.frame(width: size).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }.padding(.vertical, 2)
            }
        }
        .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollClipDisabled()
        .accessibilityElement(children: .contain).accessibilityLabel("Ready teams").deskControl()
    }

    private var recentWork: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(studio.state.active.isEmpty ? "Recent work" : "In progress").font(.headline)
                Spacer()
                if studio.state.jobs.count > 2 {
                    Button(includeHistory ? "Show recent" : "See all") { includeHistory.toggle() }.deskControl()
                        .font(.subheadline.weight(.medium)).buttonStyle(.plain)
                }
            }.foregroundStyle(ink.engraving)
            ForEach(runs) { job in
                NavigationLink(value: Destination.run(job.id)) {
                    HStack(spacing: 11) {
                        Image(systemName: StatusWord(word: job.status).icon)
                            .font(.subheadline.bold())
                            .foregroundStyle(ink.engraving)
                            .frame(width: 20)
                        Text(job.label).lineLimit(1).truncationMode(.tail)
                            .font(.body.weight(.medium))
                        Spacer(minLength: 6)
                        Text(job.finished ? job.status.capitalized : "\(job.progress)%")
                            .monospacedDigit().font(.subheadline).foregroundStyle(ink.etched)
                        Image(systemName: "arrow.up.right").font(.caption.weight(.semibold))
                    }
                    .frame(minHeight: 40).contentShape(Rectangle())
                    .foregroundStyle(ink.engraving)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Inspect \(job.status) assignment at \(job.progress) percent").deskControl()
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background {
            let stock = RoundedRectangle(cornerRadius: 18, style: .continuous)
            stock.fill(finish.paper(dark: ink.dark).opacity(opaque || ink.strong ? 1 : 0.87))
                .overlay(stock.strokeBorder(.white.opacity(0.28)))
        }
    }

    private func submit() {
        guard !desk.intent.trimmed.isEmpty else { needsBrief = true; focus = true; return }
        guard studio.owner || !desk.assignedRoom.isEmpty else {
            studio.notice = StudioNotice(title: "Choose a room", text: "Select one of the rooms shared with this device.")
            return
        }
        let choice = desk.selectedModel.nonempty ?? studio.preferredModel
        if studio.owner && !studio.state.available.contains(where:{ $0.id == choice && $0.ready }) {
            desk.showSetup = true
            return
        }
        if studio.state.profile(choice)?.local == false || (choice.isEmpty && !studio.state.localOnly) {
            askHosted = true
        } else { launch() }
    }

    private func launch() {
        let prompt = desk.intent
        let action = OfficeAction(action: "run", room: studio.owner ? nil : desk.assignedRoom.nonempty,
                                  preset: current?.id, model: desk.selectedModel.nonempty ?? studio.preferredModel.nonempty, brief: prompt.trimmed)
        Task {
            guard let reply = await studio.submit(action) else { return }
            if desk.intent == prompt { desk.intent = "" }
            desk.select(job: reply.id)
        }
    }
}

private extension Preset {
    var shelfName: String {
        switch id {
        case "director": "Director"
        case "pair": "Code"
        case "studio": "Studio"
        case "research": "Research"
        case "launch": "Launch"
        default: name
        }
    }

    var peopleCaption: String {
        let n = roles.reduce(0) { $0 + $1.partners.count }
        if n == 1 { return "One specialist" }
        if roles.allSatisfy({ $0.partners.count == 2 }) { return "\(roles.count) pairs · \(edges.count) paths" }
        return "\(n) specialists · \(edges.count) paths"
    }

    var sealIndex: Int {
        switch id {
        case "director": 0
        case "pair": 1
        case "studio", "checkout": 2
        case "research": 3
        case "launch": 4
        case "watch": 1
        case "life": 8
        case "operations": 5
        case "inbox": 9
        default: 4
        }
    }
}

struct RunLink: View {
    @Environment(\.studioInk) private var ink
    @Environment(Studio.self) private var studio
    let job: Job
    var body: some View {
        NavigationLink(value: Destination.run(job.id)) {
            HStack(spacing:13) {
                Image(systemName: studio.state.preset(job.preset)?.glyph ?? "tray")
                    .foregroundStyle(ink.relay).font(.title3).frame(width:28)
                VStack(alignment:.leading,spacing:5) {
                    Text(job.label).font(.headline).lineLimit(2).foregroundStyle(ink.ink)
                    Text(studio.state.preset(job.preset)?.name ?? job.preset).font(.caption).foregroundStyle(ink.muted)
                }
                Spacer()
                VStack(alignment:.trailing,spacing:5) {
                    StatusWord(word:job.status)
                    Text("\(job.progress)%").font(.caption.monospacedDigit()).foregroundStyle(ink.muted)
                }
                Image(systemName:"chevron.right").font(.caption).foregroundStyle(ink.muted)
            }.padding(.vertical,14).contentShape(Rectangle()).multilineTextAlignment(.leading)
        }.buttonStyle(.plain)
    }
}


private struct SpeakerGrille: View {
    var body: some View {
        Canvas { context, size in
            for row in 0..<4 {
                for column in 0..<6 {
                    let p = CGPoint(x: (CGFloat(column) + 0.5) * size.width / 6,
                                    y: (CGFloat(row) + 0.5) * size.height / 4)
                    let hole = CGRect(x: p.x - 1.25, y: p.y - 1.25, width: 2.5, height: 2.5)
                    context.fill(Path(ellipseIn: hole.offsetBy(dx: 0, dy: 1)), with: .color(.white.opacity(0.48)))
                    context.fill(Path(ellipseIn: hole), with: .color(.black.opacity(0.41)))
                }
            }
        }
    }
}
