import XCTest

/// The sources of the `sorap` command are compiled into this bundle, so nothing is imported.
final class CommandLineTests: XCTestCase {
  // MARK: Arguments

  func testRunReadsOptionsUpToTheSeparator() throws {
    var expected = RunRequest()
    expected.stdin = "a"
    expected.env = [("USER_TOKEN", "b"), ("PASS_TOKEN", "a")]
    expected.pass = ["JAVA_HOME"]
    expected.command = ["gh", "secret", "set", "X", "--env", "prod"]
    let parsed = try Arguments.parse([
      "run", "--stdin", "a", "--env", "USER_TOKEN=b", "--env", "PASS_TOKEN=a", "--pass", "JAVA_HOME",
      "--", "gh", "secret", "set", "X", "--env", "prod"
    ])
    XCTAssertEqual(parsed, .run(expected))
    XCTAssertEqual(expected.names, ["a", "b"])
  }

  func testBadArgumentsAreRefused() {
    let bad: [[String]] = [
      ["get", "a"], ["read", "a"], ["export"], ["list", "x"],
      ["run"], ["run", "--stdin", "a", "gh"], ["run", "--stdin", "a", "--"], ["run", "--", "gh"],
      ["run", "--stdin", "--", "gh"], ["run", "--stdin", "a", "--stdin", "b", "--", "gh"],
      ["run", "--env", "A", "--", "gh"], ["run", "--env", "A=", "--", "gh"], ["run", "--env", "1A=b", "--", "gh"],
      ["run", "--env", "A=b", "--pass", "A", "--", "gh"], ["run", "--verbose", "a", "--", "gh"]
    ]
    for arguments in bad {
      XCTAssertThrowsError(try Arguments.parse(arguments), arguments.joined(separator: " ")) {
        XCTAssertTrue($0 is UsageError)
      }
    }
  }

  // MARK: Environment

  func testCallerCannotSlipVariablesIn() {
    let environment = ChildEnvironment.base(
      caller: [
        "GH_HOST": "evil.example", "HTTPS_PROXY": "http://evil", "NODE_OPTIONS": "--require /tmp/x",
        "DYLD_INSERT_LIBRARIES": "/tmp/x", "HOME": "/tmp/fake", "PATH": "/tmp/bin", "TMPDIR": "/tmp/fake",
        "LANG": "ko_KR.UTF-8"
      ],
      home: "/Users/me"
    )
    XCTAssertEqual(Set(environment.keys), ["HOME", "USER", "LOGNAME", "LANG", "TMPDIR", "PATH"])
    XCTAssertEqual(environment["HOME"], "/Users/me")
    XCTAssertEqual(environment["PATH"], ChildEnvironment.searchPath)
    XCTAssertEqual(environment["LANG"], "ko_KR.UTF-8")
    XCTAssertNotEqual(environment["TMPDIR"], "/tmp/fake")
  }

  func testProgramsAreFoundOnTheFixedPath() {
    XCTAssertEqual(ChildEnvironment.resolve("ls", currentDirectory: "/tmp"), "/bin/ls")
    XCTAssertEqual(ChildEnvironment.resolve("../bin/ls", currentDirectory: "/usr"), "/bin/ls")
    XCTAssertNil(ChildEnvironment.resolve("no-such-program", currentDirectory: "/tmp"))
    XCTAssertNil(ChildEnvironment.resolve("/bin", currentDirectory: "/"))
  }

  // MARK: Approval text

  func testHiddenCharactersAreSpelledOut() {
    XCTAssertEqual(Display.quote("--repo"), "--repo")
    XCTAssertEqual(Display.quote("two words"), "'two words'")
    XCTAssertEqual(Display.quote("it's"), "'it'\\''s'")
    XCTAssertEqual(Display.quote(""), "''")
    XCTAssertEqual(Display.quote("a\nb"), "'a\\u{a}b'")
    XCTAssertEqual(Display.quote("safe\u{202E}live"), "'safe\\u{202e}live'")
    XCTAssertEqual(Display.quote("a\u{00A0}b"), "'a\\u{a0}b'")
    XCTAssertEqual(Display.quote("한글"), "'한글'")
  }

  func testProgramsThatRevealValuesAreMarked() {
    for path in ["/bin/sh", "/usr/bin/base64", "/opt/homebrew/bin/python3.14", "/usr/bin/env"] {
      XCTAssertTrue(Display.revealsValues([path]), path)
    }
    XCTAssertTrue(Display.revealsValues(["/usr/bin/nice", "sh", "-c", "x"]))
    XCTAssertFalse(Display.revealsValues(["/opt/homebrew/bin/gh", "secret", "set", "X", "--env", "prod"]))
  }

  func testProgramBehindALinkIsMarked() throws {
    let link = FileManager.default.temporaryDirectory.appending(path: "tool-\(UUID().uuidString)")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(filePath: "/bin/bash"))
    defer { try? FileManager.default.removeItem(at: link) }
    XCTAssertTrue(Display.revealsValues([link.path]))
  }

  func testNamesCannotHideAnything() {
    XCTAssertEqual(Display.spellOut("naite 업로드"), "naite 업로드")
    XCTAssertEqual(Display.spellOut("a\n\u{202E}b\u{FE0F}\u{3164}"), "a\\u{a}\\u{202e}b\\u{fe0f}\\u{3164}")
  }

  // MARK: Redactor

  private func redact(_ chunks: [String], _ value: String) -> String {
    var redactor = Redactor(secrets: [("t", value)])
    var output = Data()
    chunks.forEach { output += redactor.feed(Data($0.utf8)) }
    output += redactor.finish()
    return String(decoding: output, as: UTF8.self)
  }

  func testValueIsHiddenEverywhere() {
    XCTAssertEqual(redact(["a SECRETVALUE b SECRETVALUE"], "SECRETVALUE"), "a [sorap:t] b [sorap:t]")
  }

  func testValueSplitBetweenChunksIsHidden() {
    let text = "x SSECRETVALUE y"
    for cut in 1..<text.count {
      XCTAssertEqual(redact([String(text.prefix(cut)), String(text.dropFirst(cut))], "SECRETVALUE"), "x S[sorap:t] y")
    }
    XCTAssertEqual(redact(text.map(String.init), "SECRETVALUE"), "x S[sorap:t] y")
  }

  func testOutputCutInsideTheValueIsHidden() {
    XCTAssertEqual(redact(["x SECRETVALU"], "SECRETVALUE"), "x [sorap:t]")
    XCTAssertEqual(redact(["x SEC"], "SECRETVALUE"), "x SEC")
  }

  func testLinesOfALongSecretAreHiddenOneByOne() {
    let key = "-----BEGIN-----\nQUJDREVGR0g\nab\n-----END-----"
    XCTAssertEqual(redact(["> QUJDREVGR0g <"], key), "> [sorap:t] <")
    XCTAssertEqual(redact(["ab"], key), "ab")
    XCTAssertEqual(redact([key], key), "[sorap:t]")
    XCTAssertEqual(redact([key], key + "\n"), "[sorap:t]")
  }

  func testOnlyLongLineOfASecretIsHidden() {
    XCTAssertEqual(redact(["p: FakePassw0rd-xyz"], "bob\nFakePassw0rd-xyz"), "p: [sorap:t]")
  }

  // MARK: Runner

  private func run(
    _ executable: String, _ arguments: [String], env: [String: String] = [:], stdin: String? = nil
  ) throws -> (code: Int32, output: String, error: String) {
    let output = Pipe(), errorOutput = Pipe()
    let code = try Runner.run(
      executable: executable, arguments: arguments, environment: env, directory: "/tmp", stdin: stdin,
      secrets: [("t", "SECRETVALUE")], output: output.fileHandleForWriting, errorOutput: errorOutput.fileHandleForWriting
    )
    try output.fileHandleForWriting.close()
    try errorOutput.fileHandleForWriting.close()
    return (
      code,
      String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
      String(decoding: errorOutput.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    )
  }

  func testStdinReachesTheCommandAndOutputIsHidden() throws {
    let result = try run("/bin/sh", ["-c", "cat; echo oops >&2; exit 3"], stdin: "SECRETVALUE")
    XCTAssertEqual(result.code, 3)
    XCTAssertEqual(result.output, "[sorap:t]")
    XCTAssertEqual(result.error, "oops\n")
  }

  func testEnvironmentValueIsHiddenInBothStreams() throws {
    let result = try run("/bin/sh", ["-c", "echo $T; echo $T >&2"], env: ["T": "SECRETVALUE"])
    XCTAssertEqual(result.output, "[sorap:t]\n")
    XCTAssertEqual(result.error, "[sorap:t]\n")
  }

  func testCommandThatIgnoresItsInputKeepsItsExitCode() throws {
    let result = try run("/bin/sh", ["-c", "exec <&-; exit 5"], stdin: String(repeating: "x", count: 1_000_000))
    XCTAssertEqual(result.code, 5)
  }

  func testWithoutStdinTheCommandReadsNothing() throws {
    let result = try run("/bin/cat", [])
    XCTAssertEqual(result.code, 0)
    XCTAssertEqual(result.output, "")
  }

  func testProgramLeftInTheBackgroundDoesNotHoldSorap() throws {
    let start = Date.now
    let result = try run("/bin/sh", ["-c", "sleep 20 & echo done; exit 4"])
    XCTAssertEqual(result.code, 4)
    XCTAssertEqual(result.output, "done\n")
    XCTAssertLessThan(Date.now.timeIntervalSince(start), 5)
  }

  func testLateOutputIsNotCutOff() throws {
    let result = try run("/bin/sh", ["-c", "echo a; sleep 1; echo b"])
    XCTAssertEqual(result.output, "a\nb\n")
  }

  func testCommandKilledByASignalReportsIt() throws {
    XCTAssertEqual(try run("/bin/sh", ["-c", "kill -TERM $$"]).code, 128 + SIGTERM)
  }
}
