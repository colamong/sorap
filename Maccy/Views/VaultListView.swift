import LocalAuthentication
import SwiftUI

/// The vault tab: names and notes only. Values show up nowhere in Sorap's windows.
struct VaultListView: View {
  private var store = VaultStore.shared

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Button(action: SecretPrompt.createToken) {
        Label(String(localized: "vault.new", table: "Sorap"), systemImage: "plus")
          .font(.system(size: 12))
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: Popup.cornerRadius))
      }
      .buttonStyle(.plain)

      if let problem = store.problem {
        VStack(alignment: .leading, spacing: 6) {
          Label(problem.message, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
          if problem == .keyMismatch {
            Button(String(localized: "vault.trust", table: "Sorap")) { attempt(store.trustCurrentKey) }
          } else if problem == .missing {
            Button(String(localized: "vault.startOver", table: "Sorap")) { attempt(store.startOver) }
          }
        }
        .font(.system(size: 12))
        .padding(10)
      } else if store.entries.isEmpty {
        Text("vault.empty", tableName: "Sorap")
          .font(.system(size: 12))
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .padding(10)
      }

      ForEach(store.entries) { entry in
        row(entry)
      }
    }
    .onAppear {
      store.load()
      AppState.shared.popup.needsResize = true
    }
    .onChange(of: store.entries.count) {
      AppState.shared.popup.needsResize = true
    }
  }

  private func row(_ entry: VaultEntry) -> some View {
    HStack(spacing: 8) {
      Image(systemName: "key")
        .foregroundStyle(.secondary)
      Text(entry.name)
        .lineLimit(1)
      Text(entry.note)
        .foregroundStyle(.secondary)
        .lineLimit(1)
      Spacer()
      Text(entry.createdAt, format: .dateTime.month().day())
        .foregroundStyle(.secondary)
    }
    .font(.system(size: 12))
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .contentShape(Rectangle())
    .contextMenu {
      Button(String(localized: "vault.copy", table: "Sorap")) { copy(entry) }
      Button(String(localized: "vault.rename", table: "Sorap")) {
        VaultPanel.show(VaultRenameView(entry: entry), placement: .center, takesKeyboard: true)
      }
      Divider()
      Button(String(localized: "item.delete", table: "Sorap"), role: .destructive) { delete(entry) }
    }
  }

  private func copy(_ entry: VaultEntry) {
    Task {
      let reason = String(format: String(localized: "vault.reason.copy", table: "Sorap"), entry.name)
      guard let context = await VaultApproval.request(reason: reason) else { return }
      attempt { Clipboard.shared.copySecret(try store.value(of: entry, approvedBy: context)) }
      context.invalidate()
    }
  }

  private func delete(_ entry: VaultEntry) {
    let alert = NSAlert()
    alert.messageText = String(format: String(localized: "vault.delete.title", table: "Sorap"), entry.name)
    alert.informativeText = String(localized: "vault.delete.message", table: "Sorap")
    alert.addButton(withTitle: String(localized: "item.delete", table: "Sorap")).hasDestructiveAction = true
    alert.addButton(withTitle: String(localized: "common.cancel", table: "Sorap"))
    if run(alert) == .alertFirstButtonReturn {
      attempt { try store.delete(entry) }
    }
  }

  private func attempt(_ action: () throws -> Void) {
    do {
      try action()
    } catch {
      let alert = NSAlert()
      alert.alertStyle = .warning
      alert.messageText = (error as? VaultError ?? .keyUnavailable).message
      run(alert)
    }
  }

  @discardableResult
  private func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
    alert.window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    NSApp.activate(ignoringOtherApps: true)
    return alert.runModal()
  }
}

struct VaultRenameView: View {
  let entry: VaultEntry

  @State private var name: String
  @State private var note: String
  @State private var problem: String?

  private static let width: CGFloat = 320

  init(entry: VaultEntry) {
    self.entry = entry
    _name = State(initialValue: entry.name)
    _note = State(initialValue: entry.note)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      TextField(String(localized: "vault.field.name", table: "Sorap"), text: $name)
      TextField(String(localized: "vault.field.note", table: "Sorap"), text: $note)
      if let problem {
        Text(problem).font(.caption).foregroundStyle(.red)
      }
      HStack {
        Spacer()
        Button(String(localized: "common.cancel", table: "Sorap"), role: .cancel) { VaultPanel.close() }
          .keyboardShortcut(.cancelAction)
        Button(String(localized: "common.save", table: "Sorap"), action: save)
          .keyboardShortcut(.defaultAction)
      }
    }
    .textFieldStyle(.roundedBorder)
    .padding(16)
    .frame(width: Self.width)
  }

  private func save() {
    Task {
      let reason = String(format: String(localized: "vault.reason.rename", table: "Sorap"), entry.name)
      guard let context = await VaultApproval.request(reason: reason) else { return }
      defer { context.invalidate() }
      do {
        try VaultStore.shared.rename(entry, to: name, note: note, approvedBy: context)
        VaultPanel.close()
      } catch {
        problem = (error as? VaultError ?? .keyUnavailable).message
      }
    }
  }
}

/// Copied tokens still waiting for an answer, shown above History.
struct HeldSecretsView: View {
  private var secrets = HeldSecrets.shared

  var body: some View {
    ForEach(secrets.items) { held in
      Button {
        SecretPrompt.answer(held)
      } label: {
        HStack(spacing: 8) {
          Image(systemName: "key.fill")
          Text(held.detection.values[0].maskedSecret)
            .font(.system(size: 12, design: .monospaced))
            .lineLimit(1)
          Spacer()
          Text("vault.held", tableName: "Sorap")
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: Popup.cornerRadius))
      }
      .buttonStyle(.plain)
      .padding(.top, Popup.verticalSeparatorPadding)
    }
  }
}
