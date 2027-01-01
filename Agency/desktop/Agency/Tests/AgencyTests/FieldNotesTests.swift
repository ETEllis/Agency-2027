import Foundation
import Testing
@testable import Agency

@Test func fieldNotesStayWithinTheirOfficeAndRoom() {
    let first = FieldNotesDraft.Scope(zone: UUID(), room: "editing")
    var draft = FieldNotesDraft()
    draft.open(in: first)
    draft.text = "Unsent"
    draft.format = .shots
    draft.open(in: first)
    #expect(draft.text == "Unsent")
    #expect(draft.format == .shots)
    draft.open(in: .init(zone: first.zone, room: "review"))
    #expect(draft.text.isEmpty)
    #expect(draft.format == .episode)
    draft.text = "Private"
    draft.open(in: .init(zone: UUID(), room: "review"))
    #expect(draft.text.isEmpty)
}

@Test func fieldNotesKeepDraftAndFlagOpenQuestions() throws {
    var draft = FieldNotesDraft()
    draft.text = "  \n"
    #expect(draft.brief(keeping: "Existing work") == nil)
    draft.text = "Fog over the ferry\nInterview awaiting permission."
    for format in FieldNotesDraft.Format.allCases {
        draft.format = format
        let result = try #require(draft.brief(keeping: "Existing work"))
        #expect(result.hasPrefix("Existing work\n\n"))
        #expect(result.contains(draft.text))
        #expect(result.contains(format.direction))
        #expect(result.contains("missing facts"))
        #expect(result.contains("rights or consent"))
        #expect(result.contains("Do not send or publish"))
    }
    let copied = try #require(draft.brief(keeping: draft.text))
    #expect(copied.components(separatedBy: draft.text).count == 2)
}

@Test func fieldNotesCheckUTF8SizeAfterCombining() {
    var draft = FieldNotesDraft()
    draft.text = String(repeating: "海", count: 20_000)
    #expect(draft.brief() != nil)
    #expect(draft.brief(keeping: String(repeating: "a", count: 4_000)) == nil)
    draft.text = String(repeating: "海", count: 22_000)
    #expect(draft.brief() == nil)
}

@Test @MainActor func openingTheNotebookPreservesUnsentWork() {
    let desk = Desk()
    let zone = UUID()
    desk.selectedTeam = "research"
    desk.intent = "An unfinished guide"
    desk.openNotes(in: zone)
    desk.fieldNotes.text = "Get permission for interview audio"
    desk.showingNotes = false
    desk.openNotes(in: zone)
    #expect(desk.showingNotes)
    #expect(desk.intent == "An unfinished guide")
    #expect(desk.selectedTeam == "research")
    #expect(desk.fieldNotes.text == "Get permission for interview audio")
    desk.openNotes(in: UUID())
    #expect(desk.fieldNotes.text.isEmpty)
}
