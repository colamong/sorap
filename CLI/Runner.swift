import Foundation
import os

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
    let ended = Flag()
    for (pipe, destination) in streams {
      let reader = StreamCopy(
        from: pipe.fileHandleForReading, to: destination, redactor: Redactor(secrets: secrets), commandEnded: ended
      )
      DispatchQueue.global().async(group: group) { reader.run() }
    }
    if let stdin {
      try? input.fileHandleForWriting.write(contentsOf: Data(stdin.utf8))
      try? input.fileHandleForWriting.close()
    }
    process.waitUntilExit()
    ended.set()
    group.wait()

    // Shells report a command killed by a signal this way.
    return process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
  }

  /// Foundation starts the command in its own process group. Signalling the group also reaches what a script started.
  private static func forwardSignals(to process: Process) -> [DispatchSourceSignal] {
    let group = -process.processIdentifier
    return [SIGINT, SIGTERM, SIGHUP].map { number in
      signal(number, SIG_IGN)
      let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
      source.setEventHandler { kill(group, number) }
      source.resume()
      return source
    }
  }
}

private final class Flag: Sendable {
  private let value = OSAllocatedUnfairLock(initialState: false)
  var isSet: Bool { value.withLock { $0 } }
  func set() { value.withLock { $0 = true } }
}

/// Used by one background block only, which is what makes the unchecked conformance safe.
private final class StreamCopy: @unchecked Sendable {
  private let source: FileHandle
  private let destination: FileHandle
  private var redactor: Redactor
  private let commandEnded: Flag

  /// A program left in the background can keep the pipe open for hours. Once the command itself has ended,
  /// a pipe that stays quiet this long is done.
  private static let quietMilliseconds: Int32 = 300

  init(from source: FileHandle, to destination: FileHandle, redactor: Redactor, commandEnded: Flag) {
    self.source = source
    self.destination = destination
    self.redactor = redactor
    self.commandEnded = commandEnded
  }

  func run() {
    while true {
      let hadEnded = commandEnded.isSet
      var descriptor = pollfd(fd: source.fileDescriptor, events: Int16(POLLIN), revents: 0)
      if poll(&descriptor, 1, Self.quietMilliseconds) == 0 {
        if hadEnded { break }
        continue
      }
      let data = source.availableData
      guard !data.isEmpty else { break }
      try? destination.write(contentsOf: redactor.feed(data))
    }
    try? destination.write(contentsOf: redactor.finish())
  }
}
