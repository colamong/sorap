import CryptoKit
import Foundation
import LocalAuthentication

nonisolated enum VaultError: Error, Equatable {
  case missing
  case damaged
  /// The file belongs to another Mac, or this Mac's Secure Enclave was reset.
  case keyUnavailable
  /// The file's key is not the one Sorap created. Someone may have swapped it to read new tokens.
  case keyMismatch
  case emptyName
  case emptyValue
  /// Names and notes are stored readable, so a token pasted there would leak.
  case nameRevealsValue
  case duplicateName
  case notFound
  case cannotWrite
}

/// One stored token. Everything but the value is readable, and sealed to the value so edits are noticed.
nonisolated struct VaultEntry: Codable, Identifiable, Equatable, Sendable {
  let id: UUID
  let name: String
  let note: String
  let createdAt: Date
  let encapsulatedKey: Data
  let ciphertext: Data

  private static let suite = HPKE.Ciphersuite.P256_SHA256_AES_GCM_256
  private static let info = Data("io.github.colamong.sorap.vault.v1".utf8)

  /// Encrypting needs only the public key, so saving never asks for a fingerprint.
  init(
    value: String,
    name: String,
    note: String,
    id: UUID = UUID(),
    createdAt: Date = .now,
    publicKey: Data
  ) throws {
    let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { throw VaultError.emptyName }
    guard !value.isEmpty else { throw VaultError.emptyValue }
    guard !name.contains(value), !note.contains(value) else { throw VaultError.nameRevealsValue }
    // OpenSSH rejects a key file without its last line break.
    let stored = value.hasPrefix("-----BEGIN ") ? value + "\n" : value

    self.id = id
    self.name = name
    self.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
    // The file keeps whole seconds; a fraction would change the sealed details after a reload.
    self.createdAt = Date(timeIntervalSince1970: createdAt.timeIntervalSince1970.rounded(.down))

    var sender = try HPKE.Sender(
      recipientKey: P256.KeyAgreement.PublicKey(x963Representation: publicKey),
      ciphersuite: Self.suite,
      info: Self.info
    )
    encapsulatedKey = sender.encapsulatedKey
    ciphertext = try sender.seal(
      Data(stored.utf8),
      authenticating: Self.details(id: self.id, name: self.name, note: self.note, createdAt: self.createdAt)
    )
  }

  func value(openedWith key: some HPKEDiffieHellmanPrivateKey) throws -> String {
    var recipient = try HPKE.Recipient(
      privateKey: key,
      ciphersuite: Self.suite,
      info: Self.info,
      encapsulatedKey: encapsulatedKey
    )
    let data = try recipient.open(
      ciphertext,
      authenticating: Self.details(id: id, name: name, note: note, createdAt: createdAt)
    )
    guard let value = String(data: data, encoding: .utf8) else { throw VaultError.damaged }
    return value
  }

  /// Each part carries its length, so moving text from one field to the next changes the result.
  private static func details(id: UUID, name: String, note: String, createdAt: Date) -> Data {
    [id.uuidString, name, note, String(Int(createdAt.timeIntervalSince1970))]
      .map { "\($0.utf8.count):\($0)" }
      .reduce(into: Data()) { $0.append(contentsOf: $1.utf8) }
  }
}

/// The file Sorap writes and the `sorap` command reads.
nonisolated struct VaultFile: Codable, Equatable, Sendable {
  static let currentVersion = 1

  var version = VaultFile.currentVersion
  /// Secure Enclave key, encrypted by and usable only on the Mac that made it.
  let key: Data
  let publicKey: Data
  var entries: [VaultEntry] = []

  #if DEBUG
  static let folderName = "Sorap Vault Dev"
  #else
  static let folderName = "Sorap Vault"
  #endif

  /// Outside Sorap's container, because macOS keeps other programs, `sorap` included, out of there.
  static var defaultURL: URL {
    URL(filePath: homeDirectory)
      .appending(path: "Library/Application Support/\(folderName)/vault.json")
  }

  /// The account's real home. `HOME` can be changed by whoever starts `sorap`, and in a sandbox it is the container.
  static var homeDirectory: String {
    guard let entry = getpwuid(getuid()), let home = entry.pointee.pw_dir else { return NSHomeDirectory() }
    return String(cString: home)
  }

  /// A new vault whose key answers only to a fingerprint or the Mac password.
  static func create() throws -> VaultFile {
    guard SecureEnclave.isAvailable,
          let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .userPresence], nil
          ) else { throw VaultError.keyUnavailable }
    let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access)
    return VaultFile(key: key.dataRepresentation, publicKey: key.publicKey.x963Representation)
  }

  static func load(from url: URL) throws -> VaultFile {
    guard FileManager.default.fileExists(atPath: url.path) else { throw VaultError.missing }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    guard let data = try? Data(contentsOf: url),
          let file = try? decoder.decode(VaultFile.self, from: data),
          file.version == currentVersion else { throw VaultError.damaged }
    return file
  }

  /// Writes a private temporary file and swaps it in, so a reader never sees half a vault.
  func write(to url: URL) throws {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .secondsSince1970
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(self)

    let folder = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
    )
    let temporary = folder.appending(path: ".\(UUID().uuidString).tmp")
    guard FileManager.default.createFile(
      atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]
    ) else { throw VaultError.cannotWrite }
    guard rename(temporary.path, url.path) == 0 else {
      try? FileManager.default.removeItem(at: temporary)
      throw VaultError.cannotWrite
    }
  }

  func entry(named name: String) -> VaultEntry? {
    entries.first { $0.name == name }
  }

  /// `context` must already hold the user's approval, or macOS asks for it on first use.
  func privateKey(approvedBy context: LAContext) throws -> SecureEnclave.P256.KeyAgreement.PrivateKey {
    do {
      return try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: key, authenticationContext: context)
    } catch {
      throw VaultError.keyUnavailable
    }
  }
}
