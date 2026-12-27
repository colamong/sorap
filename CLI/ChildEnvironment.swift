import Foundation

/// The command's environment, built from scratch. Anything inherited from the caller's shell could change
/// what an approved command does without showing up in the approval window (for example `GH_HOST`).
enum ChildEnvironment {
  static let searchPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
  private static let defaultLanguage = "en_US.UTF-8"

  static func base(caller: [String: String], home: String) -> [String: String] {
    // A locale name cannot redirect anything, but a free-form value could still surprise a tool.
    let language = caller["LANG"].flatMap { $0.wholeMatch(of: /[A-Za-z0-9_.@-]+/) == nil ? nil : $0 }
    return [
      "HOME": home,
      "USER": NSUserName(),
      "LOGNAME": NSUserName(),
      "LANG": language ?? defaultLanguage,
      "TMPDIR": temporaryDirectory,
      "PATH": searchPath
    ]
  }

  /// Not `NSTemporaryDirectory()`, which follows the caller's `TMPDIR`.
  private static var temporaryDirectory: String {
    var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
    guard confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count) > 0 else { return "/tmp" }
    return String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
  }

  /// The file that will really run, or nil when there is none.
  static func resolve(_ program: String, currentDirectory: String, searchPath: String = searchPath) -> String? {
    let candidates: [String]
    if program.contains("/") {
      let url = URL(filePath: program, relativeTo: URL(filePath: currentDirectory, directoryHint: .isDirectory))
      candidates = [url.standardizedFileURL.path]
    } else {
      candidates = searchPath.split(separator: ":").map { "\($0)/\(program)" }
    }
    return candidates.first {
      var isDirectory: ObjCBool = false
      return FileManager.default.fileExists(atPath: $0, isDirectory: &isDirectory) && !isDirectory.boolValue
        && FileManager.default.isExecutableFile(atPath: $0)
    }
  }
}
