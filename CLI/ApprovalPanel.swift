import AppKit
import LocalAuthentication
import SwiftUI

struct ApprovalRequest {
  var names: [String]
  var method: String
  var command: String
  var directory: String
  /// Variables passed on from the caller, already quoted as `NAME=value`.
  var variables: [String]
  var callers: [String]
  var warnsAboutCommand: Bool
}

/// Shows exactly what will run, then asks for a fingerprint.
@MainActor
enum ApprovalPanel {
  private final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
  }

  private static var panel: Panel?

  /// `decision` receives a context that already holds the approval, or nil when it was refused.
  static func show(_ request: ApprovalRequest, decision: @escaping @MainActor (LAContext?) -> Void) {
    let finish: @MainActor (LAContext?) -> Void = { context in
      panel?.orderOut(nil)
      panel = nil
      decision(context)
    }
    let details = ApprovalDetails(request: request).frame(width: ApprovalView.detailsWidth)
    let view = ApprovalView(
      request: request,
      detailsHeight: NSHostingView(rootView: details).fittingSize.height,
      cancel: { finish(nil) },
      approve: {
        let context = LAContext()
        let reason = L(
          "give \(request.names.joined(separator: ", ")) to the command in Sorap's window",
          "Sorap 창에 보이는 명령에 \(request.names.joined(separator: ", ")) 토큰을 넘기려고 합니다"
        )
        Task {
          let approved = (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
          finish(approved ? context : nil)
        }
      }
    )

    let hosting = NSHostingView(rootView: view)
    let newPanel = Panel(
      contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
      styleMask: [.titled, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    newPanel.title = "Sorap"
    newPanel.level = .floating
    newPanel.hidesOnDeactivate = false
    newPanel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    newPanel.contentView = hosting
    newPanel.center()
    panel = newPanel
    newPanel.makeKeyAndOrderFront(nil)
  }
}

struct ApprovalView: View {
  let request: ApprovalRequest
  /// Everything the caller chose scrolls inside a limited height, so it cannot push the warning or the
  /// buttons off the screen.
  let detailsHeight: CGFloat
  let cancel: () -> Void
  let approve: () -> Void

  @State private var asked = false

  private static let width: CGFloat = 480
  private static let padding: CGFloat = 20
  private static let maximumDetailsHeight: CGFloat = 320
  static let detailsWidth = width - padding * 2

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Label(L("Give a token to this command?", "토큰을 이 명령에 넘길까요?"), systemImage: "key.fill")
        .font(.headline)

      ScrollView {
        ApprovalDetails(request: request).frame(width: Self.detailsWidth)
      }
      .frame(height: min(detailsHeight, Self.maximumDetailsHeight))

      if detailsHeight > Self.maximumDetailsHeight {
        Label(
          L("This is not all of it. Scroll to read the rest.", "내용이 더 있습니다. 스크롤해서 끝까지 읽으세요."),
          systemImage: "arrow.down.circle.fill"
        )
        .foregroundStyle(.orange)
      }

      if request.warnsAboutCommand {
        Label(
          L(
            "This program can print or send the token directly. Approve only if you know why it needs it.",
            "이 프로그램은 토큰을 그대로 출력하거나 보낼 수 있습니다. 필요한 이유를 알 때만 실행하세요."
          ),
          systemImage: "exclamationmark.triangle.fill"
        )
        .foregroundStyle(.red)
        .fixedSize(horizontal: false, vertical: true)
      } else {
        Text(L("The command can read the token.", "이 명령은 토큰 값을 읽을 수 있습니다."))
          .foregroundStyle(.secondary)
      }

      HStack {
        Spacer()
        Button(L("Cancel", "취소"), action: cancel)
          .keyboardShortcut(.cancelAction)
        Button(L("Run with Touch ID", "Touch ID로 실행")) {
          asked = true
          approve()
        }
        .keyboardShortcut(.defaultAction)
      }
      .disabled(asked)
    }
    .padding(Self.padding)
    .frame(width: Self.width)
  }
}

private struct ApprovalDetails: View {
  let request: ApprovalRequest

  var body: some View {
    Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 8) {
      row(L("Token", "토큰"), request.names.joined(separator: ", "))
      row(L("Method", "방법"), request.method)
      row(L("Command", "명령"), request.command, design: .monospaced)
      row(L("Folder", "폴더"), request.directory)
      row(
        L("Variables", "변수"),
        request.variables.isEmpty ? L("defaults only", "기본값만") : request.variables.joined(separator: "\n")
      )
      row(L("Asked by", "요청"), request.callers.joined(separator: " → "))
    }
  }

  private func row(_ name: String, _ value: String, design: Font.Design = .default) -> some View {
    GridRow {
      Text(name)
        .foregroundStyle(.secondary)
        .gridColumnAlignment(.trailing)
      Text(value)
        .font(.system(.body, design: design))
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}
