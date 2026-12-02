#if os(macOS)
  import SwiftUI
  import Testing

  @testable import Textual

  @MainActor
  struct TextBuilderTests {
    @Test func renderingManyAttributedRunsDoesNotOverflowStack() {
      let renderer = ImageRenderer(
        content: TextFragment(Self.attributedStringWithManyRuns(count: 2_500))
          .frame(width: 320)
          .fixedSize(horizontal: false, vertical: true)
          .coordinateSpace(.textContainer)
      )
      renderer.proposedSize = .init(width: 320, height: 4_000)

      #expect(renderer.nsImage != nil)
    }

    private struct Wide: Textual.Attachment {
      var description: String { "wide" }
      var body: some View { Color.clear }
      func sizeThatFits(_ proposal: ProposedViewSize, in _: TextEnvironmentValues) -> CGSize {
        CGSize(width: min(proposal.width ?? 400, 400), height: 10)
      }
    }

    private struct Fragment: View {
      let content: AttributedString
      let selection: any TextSelectability.Type
      let layouts: LayoutsBox

      var body: some View {
        TextFragment(content)
          .frame(width: 100)
          .fixedSize(horizontal: false, vertical: true)
          .coordinateSpace(.textContainer)
          .environment(\.textSelection, selection)
          .onPreferenceChange(Text.LayoutKey.self) { layouts.value = $0 }
      }
    }

    private final class LayoutsBox {
      var value: Text.LayoutKey.Value = []

      var attachmentWidth: CGFloat? {
        value.first?.layout.flatMap { $0 }.first { $0.attachment != nil }?.typographicBounds.rect.width
      }
    }

    @Test func switchingSelectionKeepsTheAttachmentsFittedToTheContainer() throws {
      var content = AttributedString("a") + AttributedString("wide") + AttributedString("b")
      content[try #require(content.range(of: "wide"))].textual.attachment = AnyAttachment(Wide())
      let layouts = LayoutsBox()
      let host = NSHostingView(
        rootView: Fragment(content: content, selection: EnabledTextSelectability.self, layouts: layouts))
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.borderless], backing: .buffered,
        defer: false
      )
      window.isReleasedWhenClosed = false
      window.contentView = host
      defer { window.contentView = nil }
      func settle() {
        for _ in 0..<4 {
          host.layoutSubtreeIfNeeded()
          RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
      }

      settle()
      #expect(layouts.attachmentWidth == 100)

      host.rootView = Fragment(content: content, selection: DisabledTextSelectability.self, layouts: layouts)
      settle()
      #expect(layouts.attachmentWidth == 100)
    }

    private static func attributedStringWithManyRuns(count: Int) -> AttributedString {
      (0..<count).reduce(into: AttributedString()) { result, index in
        var fragment = AttributedString(index.isMultiple(of: 40) ? "\n" : "x")
        fragment.font = index.isMultiple(of: 2) ? .body.bold() : .body
        result += fragment
      }
    }
  }
#endif
