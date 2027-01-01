#if os(iOS)
import AppIntents
import SwiftUI

extension OfficeWindow: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Office view" }
    static var caseDisplayRepresentations: [OfficeWindow: DisplayRepresentation] {
        [.observatory: "Observatory", .coast: "Coast", .seoul: "Seoul at night",
         .anafi: "Anafi ferry", .bernina: "Bernina Express", .kyoto: "Kyoto garden", .wadi: "Wadi Rum"]
    }
}

// Retain only a navigation destination while the foreground window restores.
// A shortcut can never include a draft, credentials or a request to run work.
@MainActor @Observable final class DeskShortcutRequest {
    static let shared = DeskShortcutRequest()
    enum Destination: Equatable {
        case notes
        case view(OfficeWindow)
    }
    var destination: Destination?
}

struct OpenFieldNotes: AppIntent {
    static var title: LocalizedStringResource { "Open Field Notes" }
    static var supportedModes: IntentModes { .foreground }
    @MainActor func perform() async throws -> some IntentResult {
        DeskShortcutRequest.shared.destination = .notes
        return .result()
    }
}

struct ChooseOfficeView: AppIntent {
    static var title: LocalizedStringResource { "Choose Office View" }
    static var supportedModes: IntentModes { .foreground }
    @Parameter(title: "View") var view: OfficeWindow

    @MainActor func perform() async throws -> some IntentResult {
        DeskShortcutRequest.shared.destination = .view(view)
        return .result()
    }
}

struct AgencyShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenFieldNotes(), phrases: ["Open field notes in \(.applicationName)"],
                    shortTitle: "Open Field Notes", systemImageName: "book.closed")
        AppShortcut(intent: ChooseOfficeView(), phrases: ["Choose a view in \(.applicationName)"],
                    shortTitle: "Choose Office View", systemImageName: "photo.on.rectangle.angled")
    }
}

struct DeskShortcutHandler: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @Environment(\.appearsActive) private var active
    let desk: Desk
    let studio: Studio
    let reviewOnly: Bool

    private var pending: DeskShortcutRequest.Destination? {
        guard !reviewOnly, phase == .active, active, studio.paired, !desk.showSetup,
              desk.talk == nil else { return nil }
        return DeskShortcutRequest.shared.destination
    }

    func body(content: Content) -> some View {
        content.onChange(of: pending, initial: true) { _, value in
            guard let value, DeskShortcutRequest.shared.destination == value else { return }
            DeskShortcutRequest.shared.destination = nil
            desk.officePath = []
            desk.area = .office
            switch value {
            case .notes:
                desk.openNotes(in: studio.zone)
            case .view(let scene):
                UserDefaults.standard.set(scene.rawValue, forKey: OfficeWindow.preference)
            }
        }
    }
}
#endif
