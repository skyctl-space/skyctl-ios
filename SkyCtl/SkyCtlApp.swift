import SwiftUI

extension Color {
    /// The page's own background, so nothing flashes white at night.
    static let skyBackground = Color(red: 14 / 255, green: 12 / 255, blue: 11 / 255)
    static let skyAccent = Color(red: 242 / 255, green: 102 / 255, blue: 44 / 255)
}

@main
struct SkyCtlApp: App {
    @StateObject private var store = BoxStore()
    @StateObject private var finder = BoxFinder()
    @StateObject private var news = NewsStore()
    var body: some Scene {
        WindowGroup { HomeView().environmentObject(store).environmentObject(finder).environmentObject(news).preferredColorScheme(.dark).tint(.skyAccent).task { await WebStorage.sweep(store) } }
    }
}
