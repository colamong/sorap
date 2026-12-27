import Sparkle

@Observable
class SoftwareUpdater {
  /// Checks for updates on its own from the moment it is created.
  static let shared = SoftwareUpdater()

  var automaticallyChecksForUpdates = false {
    didSet {
      // Writing back a value that was only read would store "off" as the user's choice,
      // and Sparkle would never ask whether to check automatically.
      guard updater.automaticallyChecksForUpdates != automaticallyChecksForUpdates else { return }
      updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates
    }
  }

  private var updater: SPUUpdater
  private var automaticallyChecksForUpdatesObservation: NSKeyValueObservation?

  private let updaterController = SPUStandardUpdaterController(
    startingUpdater: true,
    updaterDelegate: nil,
    userDriverDelegate: nil
  )

  private init() {
    updater = updaterController.updater
    automaticallyChecksForUpdatesObservation = updater.observe(
      \.automaticallyChecksForUpdates,
      options: [.initial, .new, .old]
    ) { [unowned self] _, change in
      guard change.newValue != change.oldValue, let newValue = change.newValue else {
        return
      }

      MainActor.assumeIsolated {
        self.automaticallyChecksForUpdates = newValue
      }
    }
  }

  func checkForUpdates() {
    updater.checkForUpdates()
  }
}
