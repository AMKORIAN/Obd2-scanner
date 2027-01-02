import AppIntents
import CoreLocation

// What Siri and the Shortcuts app can ask for. The answers come from the same place as the microphone button's.

struct CarHealthIntent: AppIntent {
    static let title: LocalizedStringResource = "Check car health"
    static let description = IntentDescription("Says how your Kluger is doing, if it's connected.")
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog { .result(dialog: IntentDialog(stringLiteral: await AppModel.shared.siri(.engine))) }
}

struct FuelRangeIntent: AppIntent {
    static let title: LocalizedStringResource = "Check fuel range"
    static let description = IntentDescription("Says how much petrol is left and how far it should go.")
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog { .result(dialog: IntentDialog(stringLiteral: await AppModel.shared.siri(.fuel))) }
}

struct TakeMeHomeIntent: AppIntent {
    static let title: LocalizedStringResource = "Take me home"
    static let description = IntentDescription("Starts directions to the home you've set.")
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog { .result(dialog: IntentDialog(stringLiteral: await AppModel.shared.siri(.goHome))) }
}

struct FindPetrolIntent: AppIntent {
    static let title: LocalizedStringResource = "Find petrol"
    static let description = IntentDescription("Shows the petrol stations around you.")
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog { .result(dialog: IntentDialog(stringLiteral: await AppModel.shared.siri(.nearby("petrol station")))) }
}

struct WhereIParkedIntent: AppIntent {
    static let title: LocalizedStringResource = "Where I parked"
    static let description = IntentDescription("Opens walking directions back to your car.")
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog { .result(dialog: IntentDialog(stringLiteral: await AppModel.shared.siri(.parked))) }
}

/// For the automation that runs when the phone joins the car's Bluetooth.
struct StartDriveIntent: AppIntent {
    static let title: LocalizedStringResource = "Start my drive"
    static let description = IntentDescription("Opens Kluger Drive, connects to the car and starts your music.")
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        Task { await AppModel.shared.startDrive() }
        return .result()
    }
}

/// For the automation that runs when the phone leaves the car's Bluetooth.
struct SaveParkingIntent: AppIntent {
    static let title: LocalizedStringResource = "Save parking spot"
    static let description = IntentDescription("Remembers where your Kluger is, without opening the app.")
    @Parameter(title: "Place", description: "Choose Current Location, so it also works when Kluger Drive is closed.") var place: CLPlacemark?
    static var parameterSummary: some ParameterSummary { Summary("Save parking spot at \(\.$place)") }
    @MainActor func perform() async throws -> some IntentResult {
        _ = await AppModel.shared.parkedFromShortcut(place?.location)
        return .result()
    }
}

struct KlugerShortcuts: AppShortcutsProvider {
    static let shortcutTileColor = ShortcutTileColor.navy
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartDriveIntent(), phrases: ["Start my drive with \(.applicationName)", "Start driving with \(.applicationName)"], shortTitle: "Start my drive", systemImageName: "car")
        AppShortcut(intent: CarHealthIntent(), phrases: ["How's my \(.applicationName)", "How is my \(.applicationName)", "Check my \(.applicationName)", "\(.applicationName) health"], shortTitle: "Car health", systemImageName: "gauge.with.needle")
        AppShortcut(intent: FuelRangeIntent(), phrases: ["\(.applicationName) fuel range", "How far can my \(.applicationName) go", "How much fuel is in my \(.applicationName)", "How much petrol is in my \(.applicationName)"], shortTitle: "Fuel range", systemImageName: "fuelpump")
        AppShortcut(intent: TakeMeHomeIntent(), phrases: ["Take me home with \(.applicationName)", "Take me home in \(.applicationName)", "\(.applicationName) take me home"], shortTitle: "Take me home", systemImageName: "house")
        AppShortcut(intent: FindPetrolIntent(), phrases: ["Find petrol with \(.applicationName)", "Find petrol for my \(.applicationName)", "\(.applicationName) find petrol"], shortTitle: "Find petrol", systemImageName: "mappin.and.ellipse")
        AppShortcut(intent: WhereIParkedIntent(), phrases: ["Where did I park my \(.applicationName)", "Where is my \(.applicationName)", "Where's my \(.applicationName)", "Where did I park with \(.applicationName)"], shortTitle: "Where I parked", systemImageName: "parkingsign.circle")
    }
}
