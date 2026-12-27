import Foundation

struct RunRequest: Equatable {
  /// Name of the token written to the command's standard input.
  var stdin: String?
  /// Environment variables that receive a token.
  var env: [(variable: String, name: String)] = []
  /// Variables copied from the caller's shell. The approval window shows their values.
  var pass: [String] = []
  var command: [String] = []

  var names: [String] {
    var names: [String] = []
    for name in [stdin].compactMap({ $0 }) + env.map(\.name) where !names.contains(name) {
      names.append(name)
    }
    return names
  }

  static func == (lhs: RunRequest, rhs: RunRequest) -> Bool {
    lhs.stdin == rhs.stdin && lhs.pass == rhs.pass && lhs.command == rhs.command
      && lhs.env.map(\.variable) == rhs.env.map(\.variable) && lhs.env.map(\.name) == rhs.env.map(\.name)
  }
}

enum Command: Equatable {
  case help
  case list
  case run(RunRequest)
}

struct UsageError: Error, Equatable {
  let message: String
}

enum Arguments {
  static func parse(_ arguments: [String]) throws -> Command {
    switch arguments.first {
    case nil, "help", "--help", "-h":
      return .help
    case "list":
      guard arguments.count == 1 else { throw UsageError(message: "`sorap list` takes no arguments") }
      return .list
    case "run":
      return .run(try parseRun(Array(arguments.dropFirst())))
    case let other?:
      throw UsageError(message: "unknown command '\(other)'")
    }
  }

  private static func parseRun(_ arguments: [String]) throws -> RunRequest {
    guard let separator = arguments.firstIndex(of: "--") else {
      throw UsageError(message: "put the command after `--`")
    }
    var request = RunRequest()
    request.command = Array(arguments[(separator + 1)...])
    guard !request.command.isEmpty else { throw UsageError(message: "no command after `--`") }

    var options = Array(arguments[..<separator])
    while !options.isEmpty {
      let option = options.removeFirst()
      guard ["--stdin", "--env", "--pass"].contains(option) else {
        throw UsageError(message: "unknown option '\(option)'")
      }
      guard !options.isEmpty else { throw UsageError(message: "\(option) needs a value") }
      let value = options.removeFirst()

      switch option {
      case "--stdin":
        guard request.stdin == nil else { throw UsageError(message: "--stdin can be used once") }
        request.stdin = value
      case "--env":
        let parts = value.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, !parts[1].isEmpty else {
          throw UsageError(message: "--env looks like VARIABLE=token-name")
        }
        try checkVariable(parts[0], in: request)
        request.env.append((parts[0], parts[1]))
      default:
        try checkVariable(value, in: request)
        request.pass.append(value)
      }
    }
    guard !request.names.isEmpty else { throw UsageError(message: "name a token with --stdin or --env") }
    return request
  }

  private static func checkVariable(_ variable: String, in request: RunRequest) throws {
    guard variable.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_]*/) != nil else {
      throw UsageError(message: "'\(variable)' is not a variable name")
    }
    guard !request.pass.contains(variable), !request.env.contains(where: { $0.variable == variable }) else {
      throw UsageError(message: "\(variable) is set twice")
    }
  }
}
