import AppKit
import LocalAuthentication
import SwiftUI

/// The small window behind every vault form. Non-activating, so the app in front stays in front.
enum VaultPanel {
  enum Placement {
    case center
    /// Where notifications appear.
    case topTrailing
  }

  private final class Panel: NSPanel {
    var onClose: () -> Void = {}
    /// Set once the user clicked into it. From then on it neither hides nor gives way to another prompt.
    private(set) var wasUsed = false

    override var canBecomeKey: Bool { true }

    override func becomeKey() {
      super.becomeKey()
      wasUsed = true
    }

    override func cancelOperation(_ sender: Any?) {
      VaultPanel.close()
    }

    /// The close button.
    override func close() {
      VaultPanel.close()
    }
  }

  private static let margin: CGFloat = 16
  private static let unansweredLifetime: Duration = .seconds(15)
  private static var panel: Panel?

  /// A panel that opens by itself must not take the keyboard: a paste meant for the app in front would land
  /// in the name field. It takes it once clicked, and hides when ignored.
  static func show(
    _ view: some View, placement: Placement, takesKeyboard: Bool, onClose: @escaping () -> Void = {}
  ) {
    close()
    let hosting = NSHostingView(rootView: view)
    let newPanel = Panel(
      contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
      styleMask: [.titled, .closable, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    newPanel.title = String(localized: "vault.title", table: "Sorap")
    newPanel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    newPanel.hidesOnDeactivate = false
    newPanel.isReleasedWhenClosed = false
    newPanel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    newPanel.contentView = hosting
    newPanel.onClose = onClose
    position(newPanel, placement)
    panel = newPanel

    if takesKeyboard {
      newPanel.makeKeyAndOrderFront(nil)
    } else {
      newPanel.orderFrontRegardless()
      Task { [weak newPanel] in
        try? await Task.sleep(for: unansweredLifetime)
        if let newPanel, newPanel === panel, !newPanel.wasUsed {
          close()
        }
      }
    }
  }

  static func close() {
    guard let closing = panel else { return }
    panel = nil
    closing.orderOut(nil)
    closing.onClose()
  }

  /// True while the user is filling in a form.
  static var isInUse: Bool { panel?.wasUsed == true }

  private static func position(_ panel: NSPanel, _ placement: Placement) {
    let pointer = NSEvent.mouseLocation
    guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? .main else {
      return
    }
    let visible = screen.visibleFrame
    let size = panel.frame.size
    switch placement {
    case .center:
      panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2))
    case .topTrailing:
      panel.setFrameOrigin(NSPoint(x: visible.maxX - size.width - margin, y: visible.maxY - size.height - margin))
    }
  }
}

/// Asks for a fingerprint or the Mac password. Nil means the user refused.
enum VaultApproval {
  static func request(reason: String) async -> LAContext? {
    let context = LAContext()
    let approved = (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    return approved ? context : nil
  }
}
