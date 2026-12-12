#if TEXTUAL_ENABLE_TEXT_SELECTION && os(macOS)
  import AppKit
  import SwiftUI
  import Testing

  @testable import Textual

  /// Selection in a hosted `InlineText` whose inline code has a background `AppKitTextSelectionView` paints.
  @MainActor
  struct InlineTextSelectionHostTests {
    private struct Logo: Textual.Attachment {
      var description: String { "logo" }
      var body: some View { Color.clear }
      func sizeThatFits(_: ProposedViewSize, in _: TextEnvironmentValues) -> CGSize {
        CGSize(width: 12, height: 12)
      }
    }

    /// "Run `swift build` now " and a logo.
    private struct Parser: MarkupParser {
      func attributedString(for input: String) throws -> AttributedString {
        var code = AttributedString("swift build")
        code.inlinePresentationIntent = .code
        var logo = AttributedString("logo")
        logo.textual.attachment = AnyAttachment(Logo())
        return AttributedString("Run ") + code + AttributedString(" now ") + logo
      }
    }

    private func host() -> (NSHostingView<some View>, NSWindow) {
      let host = NSHostingView(
        rootView: InlineText("", parser: Parser())
          .textual.inlineStyle(.gitHub)
          .textual.textSelection(.enabled)
          .frame(width: 320, height: 60, alignment: .topLeading)
      )
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 320, height: 60), styleMask: [.borderless],
        backing: .buffered,
        defer: false
      )
      window.isReleasedWhenClosed = false
      window.contentView = host
      host.frame = CGRect(x: 0, y: 0, width: 320, height: 60)
      return (host, window)
    }

    private func interactionView(in view: NSView) -> NSTextInteractionView? {
      view as? NSTextInteractionView
        ?? view.subviews.lazy.compactMap { interactionView(in: $0) }.first
    }

    @Test func theFirstFrameBuildsTheSelection() throws {
      let (host, window) = host()
      defer { window.contentView = nil }

      host.layoutSubtreeIfNeeded()
      let view = try #require(interactionView(in: host))
      view.selectAll(nil)

      let range = try #require(view.model.selectedRange)
      #expect(!range.isCollapsed)
      #expect(view.model.text(in: range).hasPrefix("Run swift build now "))
    }

    @Test func aSelectionOfCodeAndAttachmentExportsAsBefore() throws {
      let (host, window) = host()
      defer { window.contentView = nil }
      for _ in 0..<4 {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
      }
      let view = try #require(interactionView(in: host))
      view.selectAll(nil)

      let range = try #require(view.model.selectedRange)
      let formatter = Formatter(selection: view.model.attributedText(in: range))

      #expect(formatter.plainText() == "Run swift build now logo")
      #expect(formatter.html() == "<p>Run swift build now logo</p>")
    }
  }
#endif
