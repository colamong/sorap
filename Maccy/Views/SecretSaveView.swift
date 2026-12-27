import SwiftUI

/// Names one or more tokens and saves them in the vault.
struct SecretSaveView: View {
  enum Source {
    case held(HeldSecret)
    /// The whole text of the item, as it was when the form opened.
    case history(String)
    case new
  }

  let source: Source

  @State private var values: [String]
  @State private var names: [String]
  @State private var note = ""
  @State private var problem: String?

  private static let width: CGFloat = 360

  init(source: Source) {
    self.source = source
    let values: [String]
    switch source {
    case .held(let held):
      values = held.detection.values
    case .history(let text):
      values = SecretDetector.detect(in: text)?.values ?? [text.trimmingCharacters(in: .whitespacesAndNewlines)]
    case .new:
      values = [""]
    }
    _values = State(initialValue: values)
    _names = State(initialValue: Array(repeating: "", count: values.count))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Label(title, systemImage: "key.fill")
        .font(.headline)

      ForEach(values.indices, id: \.self) { index in
        if case .new = source {
          SecureField(String(localized: "vault.field.value", table: "Sorap"), text: $values[index])
        } else {
          Text(values[index].maskedSecret)
            .font(.system(.body, design: .monospaced))
            .foregroundStyle(.secondary)
        }
        TextField(String(localized: "vault.field.name", table: "Sorap"), text: $names[index])
      }
      TextField(String(localized: "vault.field.note", table: "Sorap"), text: $note)

      Text("vault.noBackup", tableName: "Sorap")
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)

      if case .history = source {
        Text("vault.move.notice", tableName: "Sorap")
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }

      if let problem {
        Text(problem)
          .font(.caption)
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
      }

      HStack {
        if case .held(let held) = source {
          Button(String(localized: "vault.discard", table: "Sorap"), role: .destructive) {
            HeldSecrets.shared.forget(held)
            VaultPanel.close()
          }
          Button(String(localized: "vault.keepInHistory", table: "Sorap")) {
            HeldSecrets.shared.keepInHistory(held)
            VaultPanel.close()
          }
        }
        Spacer()
        if case .held = source {} else {
          Button(String(localized: "common.cancel", table: "Sorap"), role: .cancel) { VaultPanel.close() }
            .keyboardShortcut(.cancelAction)
        }
        Button(String(localized: "vault.save", table: "Sorap"), action: save)
          .keyboardShortcut(.defaultAction)
      }
    }
    .textFieldStyle(.roundedBorder)
    .padding(16)
    .frame(width: Self.width)
  }

  private var title: String {
    if case .held = source {
      return String(localized: "vault.detected", table: "Sorap")
    }
    return String(localized: "vault.save", table: "Sorap")
  }

  private func save() {
    do {
      try VaultStore.shared.save(zip(values, names).map { .init(value: $0, name: $1, note: note) })
    } catch {
      problem = (error as? VaultError ?? .cannotWrite).message
      return
    }

    // Only now that the vault has the token is it safe to drop the other copies.
    switch source {
    case .held(let held):
      HeldSecrets.shared.forget(held)
      Clipboard.shared.clear(ifHolding: held.text)
    case .history(let text):
      if !AppState.shared.history.deleteAfterMovingToVault(text) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "vault.move.incomplete", table: "Sorap")
        VaultPanel.close()
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
      }
    case .new:
      break
    }
    VaultPanel.close()
  }
}
