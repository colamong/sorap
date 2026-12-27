import Foundation

/// Recognizes tokens and private keys in copied text by their shape.
enum SecretDetector {
  enum Confidence {
    /// The shape belongs to a known kind of secret.
    case certain
    /// The whole text is one random-looking word.
    case likely
  }

  struct Detection: Equatable {
    let confidence: Confidence
    let values: [String]
  }

  private static let knownShapes = [
    // Newer installation tokens: ghs_<app id>_<JWT>.
    #"\bghs_[A-Za-z0-9]+_eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#,
    #"\bgh[pousr]_[A-Za-z0-9]{30,}"#,
    #"\bgithub_pat_[A-Za-z0-9_]{30,}"#,
    // The digit keeps hyphenated names such as "sk-learn-…" out.
    #"\bsk-(?=[A-Za-z_-]*[0-9])[A-Za-z0-9_-]{20,}"#,
    #"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b"#,
    #"\b(?:xoxe\.)?xox[abeoprs]-[A-Za-z0-9-]{10,}"#,
    #"\bglpat-[A-Za-z0-9_-]{20,}(?:\.[A-Za-z0-9_-]+)*"#,
    #"\bnpm_[A-Za-z0-9]{36,}"#,
    #"\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}"#,
    #"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]+?-----END [A-Z ]*PRIVATE KEY-----"#,
    // Maven settings.xml. The groups are the values; "$" and "{" mean a placeholder.
    #"<username>([^<>\s${}]+)</username>\s*<password>(?=[^<>]*[0-9])([^<>\s${}]{12,})</password>"#
  ]
  private static let knownShape = try? NSRegularExpression(pattern: knownShapes.joined(separator: "|"))

  /// Copies can be huge; a token sits near the start of anything a person copies on purpose.
  private static let scannedLength = 1_000_000

  private static let likelyLength = 20...200
  private static let likelyMinimumDigits = 2
  /// Random text keeps switching between upper case, lower case and digits; names and paths rarely do.
  private static let likelyMinimumSwitchRatio = 0.3
  private static let separators: Set<Character> = ["-", "_", "+", "/", "="]

  static func detect(in copied: String) -> Detection? {
    let text = copied.shortened(to: scannedLength)
    let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let known = knownSecrets(in: text)
    if !known.isEmpty {
      // Token formats grow new parts. A copy that is nothing but the token is kept whole, so none is cut off.
      let isWholeCopy = known.count == 1 && word.wholeMatch(of: /[A-Za-z0-9._~+-]+=*/) != nil
      return Detection(confidence: .certain, values: isWholeCopy ? [word] : known)
    }

    return looksRandom(word) ? Detection(confidence: .likely, values: [word]) : nil
  }

  private static func knownSecrets(in text: String) -> [String] {
    guard let knownShape else { return [] }

    var values: [String] = []
    for match in knownShape.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
      let groups = (1..<match.numberOfRanges).filter { match.range(at: $0).location != NSNotFound }
      for index in groups.isEmpty ? [0] : groups {
        guard let range = Range(match.range(at: index), in: text) else { continue }
        let value = String(text[range])
        if !values.contains(value) {
          values.append(value)
        }
      }
    }
    return values
  }

  private enum CharacterClass {
    case upper
    case lower
    case digit

    init?(_ character: Character) {
      switch character {
      case "A"..."Z": self = .upper
      case "a"..."z": self = .lower
      case "0"..."9": self = .digit
      default: return nil
      }
    }
  }

  private static func looksRandom(_ word: String) -> Bool {
    guard likelyLength.contains(word.count) else { return false }

    let core = word.filter { !separators.contains($0) }
    let classes = core.compactMap(CharacterClass.init)
    guard classes.count == core.count,
          classes.count(where: { $0 == .digit }) >= likelyMinimumDigits,
          !core.allSatisfy(\.isHexDigit) else { return false }

    let switches = zip(classes, classes.dropFirst()).count(where: { $0 != $1 })
    return Double(switches) / Double(classes.count - 1) >= likelyMinimumSwitchRatio
  }
}
