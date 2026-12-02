import SwiftUI

/// Catalog lookup forced to English — Anything I want does not ship in-app
/// translations. `Text("Save")` also follows `.environment(\.locale)`.
func L(_ value: String.LocalizationValue) -> String {
    String(localized: value, locale: Locale(identifier: "en"))
}

@main
struct AnythingIWantApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = RecipeStore()
    @State private var pantryStore = PantryStore()
    @State private var medicineStore = MedicineStore()
    @State private var taskStore = TaskStore()
    @State private var connectivity = Connectivity()

    init() {
        BundledFonts.register()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(pantryStore)
                .environment(medicineStore)
                .environment(taskStore)
                .environment(connectivity)
                .environment(\.locale, Locale(identifier: "en"))
                .onOpenURL { url in
                    store.pendingRoute = Self.route(for: url)
                }
                .onAppear {
                    // A tapped expiry reminder routes like a deep link.
                    let recipes = store
                    NotificationRouter.shared.onRoute = { route in
                        recipes.pendingRoute = route
                    }
                }
        }
    }

    /// Parses an anything-i-want:// deep link, e.g. from a Shortcuts action:
    /// anything-i-want://cupboard, anything-i-want://surprise,
    /// anything-i-want://have?items=chicken,rice
    static func route(for url: URL) -> DeepLinkRoute? {
        guard url.scheme?.lowercased() == "anything-i-want" else { return nil }
        switch url.host?.lowercased() {
        case "cupboard", "pantry", "plan":
            return .pantry
        case "surprise":
            return .surprise
        case "have":
            let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "items" })?.value ?? ""
            let items = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return .have(items)
        default:
            return nil
        }
    }
}
