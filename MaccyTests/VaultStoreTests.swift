import CryptoKit
import LocalAuthentication
import XCTest
@testable import Maccy

@MainActor
final class VaultStoreTests: XCTestCase {
  private let value = "FAKE-value-1234"
  nonisolated(unsafe) private var folder: URL!
  private var url: URL { folder.appending(path: "vault.json") }
  private var trustedKeyURL: URL { folder.appending(path: "container/key") }

  override func setUpWithError() throws {
    try super.setUpWithError()
    try XCTSkipUnless(SecureEnclave.isAvailable)
    folder = FileManager.default.temporaryDirectory.appending(path: "vault-\(UUID().uuidString)")
  }

  override func tearDown() {
    if let folder {
      try? FileManager.default.removeItem(at: folder)
    }
    super.tearDown()
  }

  /// A Secure Enclave key without the fingerprint condition, so tests run unattended.
  private static func createVault() throws -> VaultFile {
    let key = try SecureEnclave.P256.KeyAgreement.PrivateKey()
    return VaultFile(key: key.dataRepresentation, publicKey: key.publicKey.x963Representation)
  }

  private func makeStore() -> VaultStore {
    let store = VaultStore(url: url, trustedKeyURL: trustedKeyURL, createVault: Self.createVault)
    store.load()
    return store
  }

  private func token(_ name: String, value: String? = nil) -> VaultStore.NewToken {
    .init(value: value ?? self.value, name: name, note: "")
  }

  func testNothingSavedYetIsNotAProblem() {
    let store = makeStore()
    XCTAssertNil(store.problem)
    XCTAssertTrue(store.entries.isEmpty)
  }

  func testSavedTokensOpenInANewStore() throws {
    try makeStore().save([token("b"), token("a", value: "FAKE-other-5678")])
    let store = makeStore()
    XCTAssertNil(store.problem)
    XCTAssertEqual(store.entries.map(\.name), ["a", "b"])
    XCTAssertEqual(try store.value(of: store.entries[1], approvedBy: LAContext()), value)
  }

  func testDuplicateNameSavesNothing() throws {
    let store = makeStore()
    try store.save([token("a")])
    XCTAssertThrowsError(try store.save([token("b"), token("a")])) {
      XCTAssertEqual($0 as? VaultError, .duplicateName)
    }
    XCTAssertEqual(makeStore().entries.map(\.name), ["a"])
  }

  func testSwappedKeyIsReportedAndGetsNoNewTokens() throws {
    let store = makeStore()
    try store.save([token("a")])
    let swapped = try Self.createVault()
    try swapped.write(to: url)

    store.load()
    XCTAssertEqual(store.problem, .keyMismatch)
    XCTAssertThrowsError(try store.save([token("b")])) { XCTAssertEqual($0 as? VaultError, .keyMismatch) }
    XCTAssertEqual(try VaultFile.load(from: url), swapped)
  }

  func testUserCanAcceptAVaultKeptThroughAReinstall() throws {
    try makeStore().save([token("a")])
    try FileManager.default.removeItem(at: trustedKeyURL)

    let store = makeStore()
    XCTAssertEqual(store.problem, .keyMismatch)
    XCTAssertEqual(store.entries.map(\.name), ["a"])
    try store.trustCurrentKey()
    XCTAssertNil(store.problem)
    try store.save([token("b")])
    XCTAssertEqual(store.entries.map(\.name), ["a", "b"])
  }

  func testVanishedVaultIsReportedBeforeANewOneStarts() throws {
    let store = makeStore()
    try store.save([token("a")])
    try FileManager.default.removeItem(at: url)

    store.load()
    XCTAssertEqual(store.problem, .missing)
    XCTAssertThrowsError(try store.save([token("b")]))
    try store.startOver()
    XCTAssertNil(store.problem)
    try store.save([token("b")])
    XCTAssertEqual(store.entries.map(\.name), ["b"])
  }

  func testDamagedFileIsNotOverwritten() throws {
    let store = makeStore()
    try store.save([token("a")])
    let damaged = Data("{ broken".utf8)
    try damaged.write(to: url)

    store.load()
    XCTAssertEqual(store.problem, .damaged)
    XCTAssertThrowsError(try store.save([token("b")]))
    XCTAssertThrowsError(try store.trustCurrentKey())
    XCTAssertEqual(try Data(contentsOf: url), damaged)
  }

  func testRenameKeepsTheValueAndRefusesTakenNames() throws {
    let store = makeStore()
    try store.save([token("a"), token("b", value: "FAKE-other-5678")])
    try store.rename(store.entries[0], to: "c", note: "new note", approvedBy: LAContext())
    let renamed = try XCTUnwrap(store.entries.first { $0.name == "c" })
    XCTAssertEqual(renamed.note, "new note")
    XCTAssertEqual(try store.value(of: renamed, approvedBy: LAContext()), value)

    XCTAssertThrowsError(try store.rename(renamed, to: "b", note: "", approvedBy: LAContext())) {
      XCTAssertEqual($0 as? VaultError, .duplicateName)
    }
    // Changing only the note keeps the same name.
    XCTAssertNoThrow(try store.rename(renamed, to: "c", note: "", approvedBy: LAContext()))
  }

  func testDelete() throws {
    let store = makeStore()
    try store.save([token("a"), token("b")])
    try store.delete(store.entries[0])
    XCTAssertEqual(makeStore().entries.map(\.name), ["b"])
  }
}
