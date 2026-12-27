import Foundation

/// Text for the approval window. The caller chooses these strings, so they must not be able to hide anything.
enum Display {
  /// Programs that can print or forward a value directly, so the window warns about them.
  private static let revealing: Set<String> = [
    "sh", "bash", "zsh", "dash", "ksh", "fish", "tcsh", "csh", "env", "printenv", "xargs", "sudo",
    "python", "python3", "perl", "ruby", "node", "bun", "deno", "php", "osascript", "swift", "awk", "sed",
    "base64", "xxd", "od", "hexdump", "rev", "fold", "cat", "tee", "dd", "cp", "pbcopy", "echo", "printf",
    "curl", "wget", "nc", "ncat", "socat", "ssh", "openssl"
  ]

  /// Looks past symbolic links and at every argument, so `nice sh -c …` is marked as well.
  static func revealsValues(_ command: [String]) -> Bool {
    let targets = command.prefix(1).map { URL(filePath: $0).resolvingSymlinksInPath().path }
    return (command + targets).contains { word in
      let name = URL(filePath: word).lastPathComponent.lowercased()
      return revealing.contains(name) || name.wholeMatch(of: /(python|perl|ruby|php|node)[0-9.]+/) != nil
    }
  }

  /// Quotes one argument the way a shell would and spells out characters that would not be visible.
  static func quote(_ argument: String) -> String {
    let visible = spellOut(argument)
    guard argument.wholeMatch(of: /[A-Za-z0-9_@%+=:,.\/-]+/) == nil else { return visible }
    return "'" + visible.replacing("'", with: "'\\''") + "'"
  }

  /// Token names come from a file that other programs can write, so they get the same treatment.
  static func spellOut(_ text: String) -> String {
    text.unicodeScalars.map { scalar -> String in
      if scalar.properties.isDefaultIgnorableCodePoint {
        return "\\u{\(String(scalar.value, radix: 16))}"
      }
      return switch scalar.properties.generalCategory {
      case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned:
        "\\u{\(String(scalar.value, radix: 16))}"
      case .spaceSeparator where scalar != " ":
        "\\u{\(String(scalar.value, radix: 16))}"
      default:
        String(scalar)
      }
    }.joined()
  }
}
