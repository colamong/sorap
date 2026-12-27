import AppKit
import Foundation

/// One pasteboard representation, before it becomes a stored `HistoryItemContent`.
struct CopiedContent: Equatable {
  let type: String
  let value: Data?
}

/// A copied token that waits for the user's answer. It never touches the disk while it waits.
struct HeldSecret: Identifiable {
  let id = UUID()
  let detection: SecretDetector.Detection
  let text: String
  let contents: [CopiedContent]
  let application: String?
  let heldAt: Date
}

@Observable
final class HeldSecrets {
  static let shared = HeldSecrets { held in
    Clipboard.shared.record(held.contents, application: held.application)
  }

  static let lifetime: TimeInterval = 10 * 60

  private(set) var items: [HeldSecret] = []

  /// The token whose form is on the screen. It does not expire under the user's hands.
  private var beingAnswered: HeldSecret.ID?

  private let record: (HeldSecret) -> Void

  init(record: @escaping (HeldSecret) -> Void) {
    self.record = record
  }

  @discardableResult
  func hold(
    _ detection: SecretDetector.Detection,
    text: String,
    contents: [CopiedContent],
    application: String?,
    now: Date = .now
  ) -> HeldSecret {
    items.removeAll { $0.text == text }
    let held = HeldSecret(
      detection: detection, text: text, contents: contents, application: application, heldAt: now
    )
    items.insert(held, at: 0)
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(Self.lifetime))
      self?.expire()
    }
    return held
  }

  func startAnswering(_ held: HeldSecret) {
    beingAnswered = held.id
  }

  func stopAnswering(_ held: HeldSecret) {
    guard beingAnswered == held.id else { return }
    beingAnswered = nil
    expire()
  }

  /// Dropped without a trace: saved to the vault, or thrown away.
  func forget(_ held: HeldSecret) {
    items.removeAll { $0.id == held.id }
  }

  func keepInHistory(_ held: HeldSecret) {
    guard items.contains(where: { $0.id == held.id }) else { return }
    forget(held)
    record(held)
  }

  /// Unanswered: a known kind of token is dropped, a mere guess goes to History as if nothing happened.
  func expire(now: Date = .now) {
    release(items.filter { $0.id != beingAnswered && now.timeIntervalSince($0.heldAt) >= Self.lifetime })
  }

  func releaseAll() {
    release(items)
  }

  private func release(_ held: [HeldSecret]) {
    for item in held.reversed() {
      switch item.detection.confidence {
      case .certain: forget(item)
      case .likely: keepInHistory(item)
      }
    }
  }
}
