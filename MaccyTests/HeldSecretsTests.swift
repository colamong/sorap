import Defaults
import SwiftData
import XCTest
@testable import Maccy

/// Tokens are handed over as text. Putting them on the pasteboard would leave them in the tester's own history.
@MainActor
final class HeldSecretsTests: XCTestCase {
  private let certain = "ghp_FAKE0000FAKE1111FAKE2222FAKE3333FAKE"
  private let likely = "aB3xK9mQ2vR7tL5nW8pZ4c"
  nonisolated(unsafe) private var recorded: [String] = []
  nonisolated(unsafe) private var shown: [String] = []
  private var secrets: HeldSecrets!
  private let savedPrompt = Defaults[.secretPrompt]
  private let savedPresent = SecretPrompt.present

  override func setUp() async throws {
    try await super.setUp()
    Defaults[.secretPrompt] = true
    recorded = []
    shown = []
    secrets = HeldSecrets { [unowned self] in recorded.append($0.text) }
    SecretPrompt.present = { [unowned self] in shown.append($0.text) }
  }

  override func tearDown() async throws {
    Defaults[.secretPrompt] = savedPrompt
    SecretPrompt.present = savedPresent
    try await super.tearDown()
  }

  private func contents(_ text: String, extra: [NSPasteboard.PasteboardType] = []) -> [CopiedContent] {
    [CopiedContent(type: NSPasteboard.PasteboardType.string.rawValue, value: Data(text.utf8))]
      + extra.map { CopiedContent(type: $0.rawValue, value: Data()) }
  }

  private func intercept(_ text: String, extra: [NSPasteboard.PasteboardType] = []) -> Bool {
    SecretPrompt.intercept(contents(text, extra: extra), application: nil, holding: secrets)
  }

  func testTokensAreHeldAndOrdinaryTextIsNot() {
    XCTAssertTrue(intercept(certain))
    XCTAssertTrue(intercept(likely))
    XCTAssertFalse(intercept("just a sentence"))
    XCTAssertEqual(shown, [certain, likely])
    XCTAssertEqual(secrets.items.map(\.text), [likely, certain])
    XCTAssertEqual(recorded, [])
  }

  func testTurnedOffOrPickedFromSorapIsNotHeld() {
    XCTAssertFalse(intercept(certain, extra: [.fromMaccy]))
    Defaults[.secretPrompt] = false
    XCTAssertFalse(intercept(certain))
    XCTAssertEqual(secrets.items.count, 0)
  }

  func testCopyingTheSameTokenTwiceHoldsItOnce() {
    _ = intercept(certain)
    _ = intercept(certain)
    XCTAssertEqual(secrets.items.count, 1)
  }

  func testUnansweredTokensLeaveAfterTheirLifetime() {
    _ = intercept(certain)
    _ = intercept(likely)
    secrets.expire()
    XCTAssertEqual(secrets.items.count, 2)

    secrets.expire(now: .now + HeldSecrets.lifetime)
    XCTAssertEqual(secrets.items.count, 0)
    XCTAssertEqual(recorded, [likely], "a known kind of token never reaches History by itself")
  }

  func testAnswers() {
    _ = intercept(certain)
    secrets.keepInHistory(secrets.items[0])
    XCTAssertEqual(recorded, [certain])

    _ = intercept(likely)
    let held = secrets.items[0]
    secrets.forget(held)
    secrets.keepInHistory(held)
    XCTAssertEqual(recorded, [certain], "an answered token cannot come back")
  }

  func testOpenFormKeepsItsTokenFromExpiring() {
    _ = intercept(likely)
    let held = secrets.items[0]
    secrets.startAnswering(held)
    secrets.expire(now: .now + HeldSecrets.lifetime)
    XCTAssertEqual(secrets.items.count, 1)
    XCTAssertEqual(recorded, [])

    secrets.stopAnswering(held)
    secrets.expire(now: .now + HeldSecrets.lifetime)
    XCTAssertEqual(recorded, [likely])
  }

  func testMaskShowsTooLittleToUse() {
    XCTAssertEqual(certain.maskedSecret, "ghp_••••••••••••FAKE")
    XCTAssertEqual("short-secret".maskedSecret, "sh••••••••••••")
    XCTAssertEqual("short".maskedSecret, "••••••••••••")
  }

  func testCopiedVaultValueIsNotRecordedAndIsClearedOnlyWhileItIsStillThere() {
    let pasteboard = NSPasteboard.general
    var copies = 0
    Clipboard.shared.onNewCopy { _ in copies += 1 }
    defer { Clipboard.shared.clearHooks() }

    Clipboard.shared.copySecret("stand-in")
    Clipboard.shared.checkForChangesInPasteboard()
    XCTAssertEqual(copies, 0)
    XCTAssertEqual(pasteboard.string(forType: .string), "stand-in")
    Clipboard.shared.clearCopiedSecret()
    XCTAssertNil(pasteboard.string(forType: .string))

    Clipboard.shared.copySecret("stand-in")
    pasteboard.clearContents()
    pasteboard.setString("foo", forType: .string)
    Clipboard.shared.clearCopiedSecret()
    XCTAssertEqual(pasteboard.string(forType: .string), "foo")
  }

  func testMovingToTheVaultDeletesTheHistoryItem() {
    let history = History.shared
    history.clearAll()
    func add(_ text: String) -> HistoryItemDecorator {
      let item = HistoryItem()
      Storage.shared.context.insert(item)
      item.contents = [HistoryItemContent(type: NSPasteboard.PasteboardType.string.rawValue, value: Data(text.utf8))]
      item.title = item.generateTitle()
      return history.add(item)
    }
    let other = add("other")
    _ = add("bar")
    // Copied again while the form was open: the first item is gone and a new one holds the text.
    _ = add("bar")
    XCTAssertTrue(history.deleteAfterMovingToVault("bar"))
    XCTAssertEqual(history.unpinnedItems, [other])
  }

  func testScrubRemovesDeletedTextFromTheStoreFiles() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "scrub-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "Storage.sqlite")
    let container = try ModelContainer(
      for: HistoryItem.self, Board.self, configurations: ModelConfiguration(url: url)
    )
    let marker = "FAKE-marker-\(UUID().uuidString)"
    func storedCopies() throws -> Int {
      try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        .filter { !$0.hasDirectoryPath }
        .count { try Data(contentsOf: $0).range(of: Data(marker.utf8)) != nil }
    }

    let item = HistoryItem(contents: [
      HistoryItemContent(type: NSPasteboard.PasteboardType.string.rawValue, value: Data(marker.utf8))
    ])
    container.mainContext.insert(item)
    item.title = marker
    try container.mainContext.save()
    XCTAssertGreaterThan(try storedCopies(), 0)

    container.mainContext.delete(item)
    try container.mainContext.save()
    XCTAssertTrue(Storage.scrub(url))
    XCTAssertEqual(try storedCopies(), 0)
  }
}
