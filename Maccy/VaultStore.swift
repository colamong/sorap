import Foundation
import LocalAuthentication

/// Reads and changes the token vault. Only this class writes the file; the `sorap` command just reads it.
@Observable
final class VaultStore {
  struct NewToken {
    let value: String
    let name: String
    let note: String
  }

  static let shared = VaultStore(
    url: VaultFile.defaultURL,
    trustedKeyURL: URL.applicationSupportDirectory.appending(path: "Sorap/\(VaultFile.folderName).publickey"),
    createVault: VaultFile.create
  )

  private(set) var entries: [VaultEntry] = []
  /// Why the vault cannot be used right now; nil when it can, or when nothing was saved yet.
  private(set) var problem: VaultError?

  private let url: URL
  /// Anyone can write the vault file, so a copy of the public key stays in Sorap's container, which macOS
  /// guards. A different key in the file would let its owner read every token saved from then on.
  private let trustedKeyURL: URL
  private let createVault: () throws -> VaultFile

  init(url: URL, trustedKeyURL: URL, createVault: @escaping () throws -> VaultFile) {
    self.url = url
    self.trustedKeyURL = trustedKeyURL
    self.createVault = createVault
  }

  func load() {
    do {
      let file = try VaultFile.load(from: url)
      entries = file.entries.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
      problem = isTrusted(file) ? nil : .keyMismatch
    } catch {
      entries = []
      let error = error as? VaultError ?? .damaged
      problem = error == .missing && !hasTrustedKey ? nil : error
    }
  }

  func save(_ tokens: [NewToken]) throws {
    defer { load() }
    var file = try fileForWriting()
    for token in tokens {
      let entry = try VaultEntry(
        value: token.value, name: token.name, note: token.note, publicKey: file.publicKey
      )
      guard file.entry(named: entry.name) == nil else { throw VaultError.duplicateName }
      file.entries.append(entry)
    }
    try file.write(to: url)
  }

  func delete(_ entry: VaultEntry) throws {
    defer { load() }
    var file = try VaultFile.load(from: url)
    file.entries.removeAll { $0.id == entry.id }
    try file.write(to: url)
  }

  /// The name is sealed to the value, so a new name means opening and encrypting it again.
  func rename(_ entry: VaultEntry, to name: String, note: String, approvedBy context: LAContext) throws {
    defer { load() }
    var file = try fileForWriting()
    guard let index = file.entries.firstIndex(where: { $0.id == entry.id }) else { throw VaultError.notFound }
    let value = try file.entries[index].value(openedWith: file.privateKey(approvedBy: context))
    let renamed = try VaultEntry(
      value: value, name: name, note: note, id: entry.id, createdAt: entry.createdAt, publicKey: file.publicKey
    )
    guard file.entry(named: renamed.name).map({ $0.id == entry.id }) ?? true else { throw VaultError.duplicateName }
    file.entries[index] = renamed
    try file.write(to: url)
  }

  func value(of entry: VaultEntry, approvedBy context: LAContext) throws -> String {
    let file = try VaultFile.load(from: url)
    guard let current = file.entries.first(where: { $0.id == entry.id }) else { throw VaultError.notFound }
    return try current.value(openedWith: file.privateKey(approvedBy: context))
  }

  /// For a vault kept through a reinstall, after the user confirmed it is theirs.
  func trustCurrentKey() throws {
    defer { load() }
    try trust(VaultFile.load(from: url))
  }

  /// After the vault file disappeared: the next token starts a new one.
  func startOver() throws {
    defer { load() }
    guard !FileManager.default.fileExists(atPath: url.path) else { return }
    try FileManager.default.removeItem(at: trustedKeyURL)
  }

  private var hasTrustedKey: Bool {
    FileManager.default.fileExists(atPath: trustedKeyURL.path)
  }

  private func fileForWriting() throws -> VaultFile {
    do {
      let file = try VaultFile.load(from: url)
      guard isTrusted(file) else { throw VaultError.keyMismatch }
      return file
    } catch VaultError.missing where !hasTrustedKey {
      let file = try createVault()
      try trust(file)
      return file
    }
  }

  private func isTrusted(_ file: VaultFile) -> Bool {
    (try? Data(contentsOf: trustedKeyURL)) == file.publicKey
  }

  private func trust(_ file: VaultFile) throws {
    try FileManager.default.createDirectory(
      at: trustedKeyURL.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    try file.publicKey.write(to: trustedKeyURL, options: .atomic)
  }
}
