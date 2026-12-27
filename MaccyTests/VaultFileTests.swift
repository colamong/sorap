import CryptoKit
import XCTest
@testable import Maccy

/// Uses a software key: the real one lives in the Secure Enclave and asks for a fingerprint.
final class VaultFileTests: XCTestCase {
  private let key = P256.KeyAgreement.PrivateKey()
  private let value = "FAKE-value-1234"
  private var folder: URL!
  private var url: URL { folder.appending(path: "vault.json") }

  override func setUp() {
    super.setUp()
    folder = FileManager.default.temporaryDirectory.appending(path: "vault-\(UUID().uuidString)")
  }

  override func tearDown() {
    try? FileManager.default.removeItem(at: folder)
    super.tearDown()
  }

  private func entry(_ value: String? = nil, name: String = "token", note: String = "note") throws -> VaultEntry {
    try VaultEntry(value: value ?? self.value, name: name, note: note, publicKey: key.publicKey.x963Representation)
  }

  private func file(_ entries: [VaultEntry]) -> VaultFile {
    VaultFile(key: Data(), publicKey: key.publicKey.x963Representation, entries: entries)
  }

  func testSavedValueOpensAfterReload() throws {
    try file([entry()]).write(to: url)
    let loaded = try VaultFile.load(from: url)
    XCTAssertEqual(try loaded.entry(named: "token")?.value(openedWith: key), value)
  }

  func testFileHoldsNoPlaintextAndIsPrivate() throws {
    try file([entry()]).write(to: url)
    let text = try String(contentsOf: url, encoding: .utf8)
    XCTAssertFalse(text.contains(value))
    XCTAssertFalse(text.contains(Data(value.utf8).base64EncodedString()))
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["vault.json"])
  }

  func testEditedDetailsDoNotOpen() throws {
    for (field, original, edited) in [("name", "token", "other"), ("note", "note", "changed")] {
      try file([entry()]).write(to: url)
      let text = try String(contentsOf: url, encoding: .utf8)
      let changed = text.replacingOccurrences(of: "\"\(field)\" : \"\(original)\"", with: "\"\(field)\" : \"\(edited)\"")
      XCTAssertNotEqual(text, changed)
      try changed.write(to: url, atomically: true, encoding: .utf8)
      XCTAssertThrowsError(try VaultFile.load(from: url).entries[0].value(openedWith: key), field)
    }
  }

  func testTextMovedBetweenFieldsDoesNotOpen() throws {
    let original = try entry(name: "ab", note: "c")
    let json = try JSONEncoder().encode(original)
    var object = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
    object["name"] = "a"
    object["note"] = "bc"
    let moved = try JSONDecoder().decode(VaultEntry.self, from: JSONSerialization.data(withJSONObject: object))
    XCTAssertEqual(try original.value(openedWith: key), value)
    XCTAssertThrowsError(try moved.value(openedWith: key))
  }

  func testAnotherKeyDoesNotOpen() throws {
    XCTAssertThrowsError(try entry().value(openedWith: P256.KeyAgreement.PrivateKey()))
  }

  func testSurroundingWhitespaceIsDropped() throws {
    let entry = try entry("  \(value)\n", name: " token \n")
    XCTAssertEqual(entry.name, "token")
    XCTAssertEqual(try entry.value(openedWith: key), value)
  }

  func testPrivateKeyKeepsItsLastLineBreak() throws {
    let key = "-----BEGIN " + "PRIVATE KEY-----\nFAKE\n-----END PRIVATE KEY-----"
    XCTAssertEqual(try entry(key).value(openedWith: self.key), key + "\n")
  }

  func testEmptyNameAndValueAreRefused() {
    XCTAssertThrowsError(try entry(name: " ")) { XCTAssertEqual($0 as? VaultError, .emptyName) }
    XCTAssertThrowsError(try entry("\n")) { XCTAssertEqual($0 as? VaultError, .emptyValue) }
  }

  func testMissingAndDamagedFilesAreToldApart() throws {
    XCTAssertThrowsError(try VaultFile.load(from: url)) { XCTAssertEqual($0 as? VaultError, .missing) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("{".utf8).write(to: url)
    XCTAssertThrowsError(try VaultFile.load(from: url)) { XCTAssertEqual($0 as? VaultError, .damaged) }
  }
}
