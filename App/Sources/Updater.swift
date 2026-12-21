import Sparkle

/// Sparkle, started once for the running app. Demo mode never creates one, so screenshots make no network request.
@MainActor
final class Updater {
    private let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    var checksAutomatically: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    func check() { controller.checkForUpdates(nil) }
}
