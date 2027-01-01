import SwiftUI

/// A notebook belongs to this window and the current office and room. Only a
/// deliberate handoff copies text into the ordinary, still editable brief.
struct FieldNotesDraft {
    struct Scope: Equatable {
        let zone: UUID
        let room: String
    }

    enum Format: String, CaseIterable {
        case episode = "Episode outline"
        case shots = "Shot list"
        case guide = "Written guide"
        case sponsor = "Sponsor update"

        var team: String {
            switch self {
            case .episode, .shots: "launch"
            case .guide: "research"
            case .sponsor: "director"
            }
        }

        var direction: String {
            switch self {
            case .episode:
                "Outline an episode in my voice. Open on a specific moment, build three story beats with sound cues, and close with a question worth following."
            case .shots:
                "Build a shot list by location and light. Separate footage I already have from pickups. Include framing, action, natural sound and one weather fallback."
            case .guide:
                "Draft a practical guide in my voice. Trace the route, distinguish firsthand tips from secondhand claims, and flag dates, prices and access details to recheck."
            case .sponsor:
                "Draft a short sponsor update. Separate delivered work from planned work, use only recorded metrics, and end with the decision I need and any disclosure still required."
            }
        }
    }

    private(set) var scope: Scope?
    var text = ""
    var format = Format.episode

    mutating func open(in destination: Scope) {
        if scope != destination { self = FieldNotesDraft(scope: destination) }
    }

    func brief(keeping existing: String = "") -> String? {
        guard let notes = text.nonempty else { return nil }
        var parts = existing.nonempty == nil ? [] : [existing]
        if notes != existing.nonempty { parts.append("Field notes\n" + notes) }
        parts.append(format.direction)
        parts.append("List missing facts and any rights or consent to confirm for people, places, images and audio. Never invent quotes or permissions. Draft only. Do not send or publish.")
        let result = parts.joined(separator: "\n\n")
        return result.utf8.count <= 64_000 ? result : nil
    }
}

struct FieldNotesButton: View {
    @Environment(Studio.self) private var studio
    @Environment(Desk.self) private var desk
    @Environment(\.studioInk) private var ink

    private var scope: FieldNotesDraft.Scope {
        .init(zone: studio.zone, room: desk.assignedRoom)
    }

    var body: some View {
        @Bindable var route = desk
        let saved = desk.fieldNotes.scope == scope && !desk.fieldNotes.text.isEmpty
        Button {
            desk.openNotes(in: studio.zone)
        } label: {
            Label("Field notes", systemImage: saved ? "book.closed.fill" : "book.closed")
                .labelStyle(.iconOnly).font(.callout).symbolControl()
        }
        .buttonStyle(.plain)
        .foregroundStyle(saved ? ink.gold : ink.muted)
        .accessibilityValue(saved ? "Unsent notes" : "")
        .help("Field notes")
        .sheet(isPresented: $route.showingNotes) {
            if desk.fieldNotes.scope == scope {
                FieldNotebook(desk: desk).editorSheet()
            }
        }
        .onChange(of: scope) { desk.showingNotes = false }
    }
}

private struct FieldNotebook: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.studioInk) private var ink
    @Environment(Studio.self) private var studio
    @Bindable var desk: Desk
    @State private var changeTeam = false
    @State private var chooseMerge = false

    private var suggestion: Preset? {
        guard let team = studio.state.preset(desk.fieldNotes.format.team),
              !team.custom, team.id != desk.selectedTeam else { return nil }
        return team
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    notebook
                    if desk.fieldNotes.text.isEmpty, desk.intent.nonempty != nil {
                        Button("Copy current brief into notes") { desk.fieldNotes.text = desk.intent }
                            .font(.subheadline)
                    }
                    Picker("Turn into", selection: $desk.fieldNotes.format) {
                        ForEach(FieldNotesDraft.Format.allCases, id: \.self) { format in
                            Text(format.rawValue).tag(format)
                        }
                    }
                    .pickerStyle(.menu)
                    .onChange(of: desk.fieldNotes.format) { changeTeam = false }
                    Text(desk.fieldNotes.format.direction)
                        .font(.body).foregroundStyle(ink.ink)
                    if let suggestion {
                        Toggle("Switch to \(suggestion.name)", isOn: $changeTeam)
                            .toggleStyle(.switch)
                    }
                    if desk.fieldNotes.text.nonempty != nil && desk.fieldNotes.brief() == nil {
                        Text("Shorten the notes to fit the office’s 64,000-byte limit.").foregroundStyle(ink.warning)
                    }
                    Text("Notes stay in this window. Review and edit the brief before you press Go.")
                        .font(.footnote).foregroundStyle(ink.muted)
                }
                .padding(22)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(ink.paper)
            .navigationTitle("Field notes")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Make brief") {
                        if desk.intent.nonempty != nil { chooseMerge = true }
                        else { prepare(keeping: false) }
                    }
                    .disabled(desk.fieldNotes.brief() == nil)
                    .confirmationDialog("Keep your current brief?", isPresented: $chooseMerge, titleVisibility: .visible) {
                        Button("Add to brief") { prepare(keeping: true) }
                            .disabled(desk.fieldNotes.brief(keeping: desk.intent) == nil)
                        Button("Replace brief", role: .destructive) { prepare(keeping: false) }
                    }
                }
            }
        }
    }

    private var notebook: some View {
        TextField("Where are you? What caught your eye?", text: $desk.fieldNotes.text, axis: .vertical)
            .font(.system(.body, design: .serif)).lineSpacing(6)
            .textFieldStyle(.plain).lineLimit(6...18)
            .accessibilityLabel("Field notes")
            .privacySensitive()
            .padding(.leading, 32).padding(.trailing, 14).padding(.vertical, 18)
            .background {
                let sheet = RoundedRectangle(cornerRadius: 12)
                sheet.fill(ink.layer)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(ink.gold.opacity(0.38)).frame(width: 1).padding(.leading, 19)
                    }
                    .overlay(sheet.strokeBorder(ink.line))
                    .shadow(color: .black.opacity(0.08), radius: 4, y: 3)
            }
    }

    private func prepare(keeping: Bool) {
        guard desk.fieldNotes.scope == .init(zone: studio.zone, room: desk.assignedRoom),
              let brief = desk.fieldNotes.brief(keeping: keeping ? desk.intent : "") else { return }
        desk.intent = brief
        if changeTeam, let suggestion { desk.selectedTeam = suggestion.id }
        desk.fieldNotes = FieldNotesDraft()
        dismiss()
    }
}
