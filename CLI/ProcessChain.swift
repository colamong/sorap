import Darwin

/// Who started `sorap`, outermost first. Shown for orientation only: programs choose their own names.
enum ProcessChain {
  private static let maximumLength = 5

  static func names() -> [String] {
    var names: [String] = []
    var identifier = getppid()
    while identifier > 1, names.count < maximumLength, let info = info(of: identifier) {
      names.insert(info.name, at: 0)
      identifier = info.parent
    }
    return names
  }

  private static func info(of identifier: pid_t) -> (name: String, parent: pid_t)? {
    var query = [CTL_KERN, KERN_PROC, KERN_PROC_PID, identifier]
    var process = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    guard sysctl(&query, UInt32(query.count), &process, &size, nil, 0) == 0, size > 0 else { return nil }
    let name = withUnsafeBytes(of: process.kp_proc.p_comm) { bytes in
      String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
    return (name, process.kp_eproc.e_ppid)
  }
}
