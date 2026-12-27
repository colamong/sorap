import AppKit
import LocalAuthentication

/// The helper has no resource bundle, so its few strings live in the code.
func L(_ english: String, _ korean: String) -> String {
  Locale.preferredLanguages.first?.hasPrefix("ko") == true ? korean : english
}

private enum ExitCode {
  static let usage: Int32 = 64
  static let vaultUnreadable: Int32 = 65
  static let unknownToken: Int32 = 66
  static let refused: Int32 = 77
  static let commandNotFound: Int32 = 127
}

private let usage = """
  sorap list
  sorap run --stdin <token> -- <command…>
  sorap run --env <VARIABLE>=<token> -- <command…>
            --pass <VARIABLE>   copy a variable from this shell

  \(L(
    "Tokens are saved in the Sorap app. No command prints a token's value.",
    "토큰은 Sorap 앱에서 저장합니다. 토큰 값을 출력하는 명령은 없습니다."
  ))
  """

private func fail(_ message: String, _ code: Int32) -> Never {
  FileHandle.standardError.write(Data("sorap: \(message)\n".utf8))
  exit(code)
}

private func loadVault() -> VaultFile {
  do {
    return try VaultFile.load(from: VaultFile.defaultURL)
  } catch VaultError.missing {
    fail(L("the vault is empty; save a token in Sorap first", "보관함이 비어 있습니다. Sorap에서 토큰을 먼저 저장하세요"),
         ExitCode.unknownToken)
  } catch {
    fail(L("the vault file is damaged", "보관함 파일이 손상됐습니다"), ExitCode.vaultUnreadable)
  }
}

private func list() {
  let formatter = ISO8601DateFormatter()
  formatter.formatOptions = [.withFullDate]
  formatter.timeZone = .current
  for entry in loadVault().entries.sorted(by: { $0.name < $1.name }) {
    print([Display.spellOut(entry.name), Display.spellOut(entry.note), formatter.string(from: entry.createdAt)].joined(separator: "\t"))
  }
}

@MainActor
private func run(_ request: RunRequest) {
  let vault = loadVault()
  let entries = request.names.map { name -> VaultEntry in
    guard let entry = vault.entry(named: name) else {
      let known = vault.entries.map { Display.spellOut($0.name) }.sorted().joined(separator: ", ")
      fail(L("no token named '\(name)'. Saved: \(known)", "'\(name)' 토큰이 없습니다. 저장된 이름: \(known)"),
           ExitCode.unknownToken)
    }
    return entry
  }

  let directory = FileManager.default.currentDirectoryPath
  let caller = ProcessInfo.processInfo.environment
  guard let executable = ChildEnvironment.resolve(request.command[0], currentDirectory: directory) else {
    fail(L("command not found: \(request.command[0])", "명령을 찾을 수 없습니다: \(request.command[0])"),
         ExitCode.commandNotFound)
  }
  var environment = ChildEnvironment.base(caller: caller, home: VaultFile.homeDirectory)
  var variables: [String] = []
  for variable in request.pass {
    guard let value = caller[variable] else {
      fail(L("\(variable) is not set in this shell", "이 셸에 \(variable) 변수가 없습니다"), ExitCode.usage)
    }
    environment[variable] = value
    variables.append("\(variable)=\(Display.quote(value))")
  }

  let methods = (request.stdin.map { ["stdin ← \(Display.spellOut($0))"] } ?? [])
    + request.env.map { "\($0.variable) ← \(Display.spellOut($0.name))" }
  let approval = ApprovalRequest(
    names: request.names.map(Display.spellOut),
    method: methods.joined(separator: "\n"),
    command: ([executable] + request.command.dropFirst()).map(Display.quote).joined(separator: " "),
    directory: Display.quote(directory),
    variables: variables,
    callers: ProcessChain.names().map(Display.quote),
    warnsAboutCommand: Display.revealsValues([executable] + request.command.dropFirst())
  )

  NSApplication.shared.setActivationPolicy(.accessory)
  ApprovalPanel.show(approval) { context in
    guard let context else { fail(L("not approved; nothing was run", "승인하지 않아 실행하지 않았습니다"), ExitCode.refused) }

    var values: [String: String] = [:]
    do {
      let key = try vault.privateKey(approvedBy: context)
      for entry in entries {
        values[entry.name] = try entry.value(openedWith: key)
      }
    } catch {
      fail(L("this Mac cannot open the vault, or the file was edited",
             "이 Mac에서 보관함을 열 수 없거나 파일이 수정됐습니다"), ExitCode.vaultUnreadable)
    }
    context.invalidate()

    for (variable, name) in request.env {
      environment[variable] = values[name]
    }
    let stdin = request.stdin.flatMap { values[$0] }
    let secrets = values.map { (name: $0.key, value: $0.value) }
    let arguments = Array(request.command.dropFirst())
    let childEnvironment = environment
    DispatchQueue.global().async {
      do {
        exit(try Runner.run(
          executable: executable, arguments: arguments, environment: childEnvironment,
          directory: directory, stdin: stdin, secrets: secrets
        ))
      } catch {
        fail(error.localizedDescription, ExitCode.commandNotFound)
      }
    }
  }
  NSApplication.shared.run()
}

do {
  switch try Arguments.parse(Array(CommandLine.arguments.dropFirst())) {
  case .help: print(usage)
  case .list: list()
  case .run(let request): run(request)
  }
} catch let error as UsageError {
  fail("\(error.message)\n\n\(usage)", ExitCode.usage)
}
