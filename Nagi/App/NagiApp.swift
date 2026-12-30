import SwiftUI

@main
struct NagiApp: App {
    @Environment(\.scenePhase) private var phase
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    var body: some Scene {
        WindowGroup { RootView().environment(Library.shared) }
            .onChange(of: phase, initial: true) { _, value in
                if value == .active { Library.shared.foreground() }
                if value == .background { Library.shared.background() }
            }
    }
}

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey:Any]? = nil) -> Bool {
        Continuation.shared.register()
        return true
    }

    func applicationWillTerminate(_ application: UIApplication) {
        Library.shared.terminate()
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == URLSessionDownloadEngine.identifier else { completionHandler(); return }
        let library = Library.shared
        if library.startupError != nil { completionHandler() }
        else { library.backgroundCompletion = completionHandler }
    }
}
