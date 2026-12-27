import Foundation

/// Replaces token values in a command's output. It guards against accidents, not against a command
/// that rewrites the value first (base64, reversing, splitting).
struct Redactor {
  private struct Pattern {
    let bytes: [UInt8]
    let replacement: [UInt8]
  }

  /// Lines of a longer secret are hidden one by one; shorter ones would blank out ordinary text.
  private static let minimumLineLength = 8
  /// A value cut off by the end of the output is still hidden from this length on.
  private static let minimumCutLength = 8

  private let patterns: [Pattern]
  private var held: [UInt8] = []

  init(secrets: [(name: String, value: String)]) {
    var patterns: [Pattern] = []
    for secret in secrets {
      let replacement = Array("[sorap:\(secret.name)]".utf8)
      let value = secret.value.trimmingCharacters(in: .newlines)
      let lines = value.split(whereSeparator: \.isNewline).map(String.init)
      let hidden = lines.count > 1 ? lines.filter { $0.utf8.count >= Self.minimumLineLength } : []
      for text in [value] + hidden where !text.isEmpty {
        patterns.append(Pattern(bytes: Array(text.utf8), replacement: replacement))
      }
    }
    self.patterns = patterns.sorted { $0.bytes.count > $1.bytes.count }
  }

  /// Returns what is safe to print. Bytes that may be the start of a value wait for the next call.
  mutating func feed(_ data: Data) -> Data {
    held.append(contentsOf: data)
    return scan(atEnd: false)
  }

  mutating func finish() -> Data {
    scan(atEnd: true)
  }

  private mutating func scan(atEnd: Bool) -> Data {
    var output: [UInt8] = []
    var position = 0
    scanning: while position < held.count {
      let rest = held[position...]
      for pattern in patterns where pattern.bytes.first == rest.first {
        if rest.starts(with: pattern.bytes) {
          output += pattern.replacement
          position += pattern.bytes.count
          continue scanning
        }
        if pattern.bytes.starts(with: rest) {
          guard atEnd else { break scanning }
          if rest.count >= Self.minimumCutLength {
            output += pattern.replacement
            position = held.count
            continue scanning
          }
        }
      }
      output.append(held[position])
      position += 1
    }
    held.removeFirst(position)
    return Data(output)
  }
}
