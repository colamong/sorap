import AppKit
import Defaults

/// Catches copied tokens before they reach History and offers to save them in the vault.
enum SecretPrompt {
  /// Replaced in tests, which must not open windows.
  static var present: (HeldSecret) -> Void = { held in
    // The new token waits in the list above History while the user finishes the open form.
    if !VaultPanel.isInUse {
      answer(held, placement: .topTrailing, takesKeyboard: false)
    }
  }

  static func answer(_ held: HeldSecret) {
    answer(held, placement: .center, takesKeyboard: true)
  }

  private static func answer(_ held: HeldSecret, placement: VaultPanel.Placement, takesKeyboard: Bool) {
    // Closing the form that was open can let its token expire, even when it is this one.
    VaultPanel.close()
    guard HeldSecrets.shared.items.contains(where: { $0.id == held.id }) else { return }
    VaultPanel.show(SecretSaveView(source: .held(held)), placement: placement, takesKeyboard: takesKeyboard) {
      HeldSecrets.shared.stopAnswering(held)
    }
    HeldSecrets.shared.startAnswering(held)
  }

  /// Returns true when the copy was held back, so the caller must not record it.
  static func intercept(
    _ contents: [CopiedContent],
    application: String?,
    holding secrets: HeldSecrets = .shared
  ) -> Bool {
    guard Defaults[.secretPrompt],
          // Something picked from Sorap was already recorded or approved.
          !contents.contains(where: { $0.type == NSPasteboard.PasteboardType.fromMaccy.rawValue }),
          let data = contents.first(where: { $0.type == NSPasteboard.PasteboardType.string.rawValue })?.value,
          let text = String(data: data, encoding: .utf8),
          let detection = SecretDetector.detect(in: text) else { return false }

    present(secrets.hold(detection, text: text, contents: contents, application: application))
    return true
  }

  /// Saves tokens from an item that is already in History, then removes the item.
  static func move(_ item: HistoryItemDecorator) {
    guard let text = item.item.text else { return }
    VaultPanel.show(SecretSaveView(source: .history(text)), placement: .center, takesKeyboard: true)
  }

  static func createToken() {
    VaultPanel.show(SecretSaveView(source: .new), placement: .center, takesKeyboard: true)
  }
}

extension String {
  private static let bullets = String(repeating: "•", count: 12)

  /// Enough to recognize a token, never enough to use it.
  var maskedSecret: String {
    switch count {
    case 20...: prefix(4) + Self.bullets + suffix(4)
    case 12...: prefix(2) + Self.bullets
    default: Self.bullets
    }
  }
}

extension VaultError {
  var message: String {
    switch self {
    case .missing: String(localized: "vault.error.missing", table: "Sorap")
    case .notFound: String(localized: "vault.error.notFound", table: "Sorap")
    case .damaged: String(localized: "vault.error.damaged", table: "Sorap")
    case .keyUnavailable: String(localized: "vault.error.keyUnavailable", table: "Sorap")
    case .keyMismatch: String(localized: "vault.error.keyMismatch", table: "Sorap")
    case .emptyName: String(localized: "vault.error.emptyName", table: "Sorap")
    case .emptyValue: String(localized: "vault.error.emptyValue", table: "Sorap")
    case .nameRevealsValue: String(localized: "vault.error.nameRevealsValue", table: "Sorap")
    case .duplicateName: String(localized: "vault.error.duplicateName", table: "Sorap")
    case .cannotWrite: String(localized: "vault.error.cannotWrite", table: "Sorap")
    }
  }
}
