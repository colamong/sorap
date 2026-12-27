import Foundation

/// Runs the approved command and passes its output on with token values hidden.
enum Runner {
  static func run(
    executable: String,
    arguments: [String],
    environment: [String: String],
    directory: String,
    stdin: String?,
    secrets: [(name: String, value: String)],
    output: FileHandle = .standardOutput,
    errorOutput: FileHandle = .standardError
  ) throws -> Int32 {
    // A command that exits without reading its input must not take sorap down with it.
    signal(SIGPIPE, SIG_IGN)

    let process = Process()
    process.executableURL = URL(filePath: executable)
    process.arguments = arguments
    process.environment = environment
    process.currentDirectoryURL = URL(filePath: directory, directoryHint: .isDirectory)

    let input = Pipe()
    // Without --stdin the command reads nothing: a script piped in would not show in the approval window.
    process.standardInput = stdin == nil ? FileHandle.nullDevice : input
    let streams = [(Pipe(), output), (Pipe(), errorOutput)]
    process.standardOutput = streams[0].0
    process.standardError = streams[1].0

    try process.run()
    let signals = forwardSignals(to: process)
    defer { signals.forEach { $0.cancel() } }

    let group = DispatchGroup()
    for (pipe, destination) in streams {
      let reader = StreamCopy(from: pipe.fileHandleForReading, to: destination, redactor: Redactor(secrets: secrets))
      DispatchQueue.global().async(group: group) { reader.run() }
    }
    if let stdin {
      try? input.fileHandleForWriting.write(contentsOf: Data(stdin.utf8))
      try? input.fileHandleForWriting.close()
    }
    group.wait()
    process.waitUntilExit()

    // Shells report a command killed by a signal this way.
    return process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
  }

  private static func forwardSignals(to process: Process) -> [DispatchSourceSignal] {
    let child = process.processIdentifier
    return [SIGINT, SIGTERM, SIGHUP].map { number in
      signal(number, SIG_IGN)
      let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
      source.setEventHandler { kill(child, number) }
      source.resume()
      return source
    }
  }
}

/// Used by one background block only, which is what makes the unchecked conformance safe.
private final class StreamCopy: @unchecked Sendable {
  private let source: FileHandle
  private let destination: FileHandle
  private var redactor: Redactor

  init(from source: FileHandle, to destination: FileHandle, redactor: Redactor) {
    self.source = source
    self.destination = destination
    self.redactor = redactor
  }

  func run() {
    while true {
      let data = source.availableData
      guard !data.isEmpty else { break }
      try? destination.write(contentsOf: redactor.feed(data))
    }
    try? destination.write(contentsOf: redactor.finish())
  }
}
