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
        value.first?.layout.flatMap { $0 }.first { $0.attachment != nil }?.typographicBounds.rect
          .width
      }
    }

    @Test func switchingSelectionKeepsTheAttachmentsFittedToTheContainer() throws {
      var content = AttributedString("a") + AttributedString("wide") + AttributedString("b")
      content[try #require(content.range(of: "wide"))].textual.attachment = AnyAttachment(Wide())
      let layouts = LayoutsBox()
      let host = NSHostingView(
        rootView: Fragment(
          content: content, selection: EnabledTextSelectability.self, layouts: layouts))
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.borderless],
        backing: .buffered,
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

      host.rootView = Fragment(
        content: content, selection: DisabledTextSelectability.self, layouts: layouts)
      settle()
      #expect(layouts.attachmentWidth == 100)
    }

    // A highlighted code block is thousands of runs that differ only in color: SwiftUI resolves a `Text` joined from
    // one `Text` per run recursively, and that many overflow the stack (an iOS main thread's 1 MiB at about 600).
    @Test func renderingManyColoredRunsDoesNotOverflowTheStack() {
      let renderer = ImageRenderer(
        content: TextFragment(Self.attributedStringWithManyColoredRuns(count: 12_000))
          .frame(width: 320)
          .fixedSize(horizontal: false, vertical: true)
          .coordinateSpace(.textContainer)
      )
      renderer.proposedSize = .init(width: 320, height: 4_000)

      #expect(renderer.nsImage != nil)
    }

    @Test(arguments: [true, false])
    func manyLinksAndBackgroundsDoNotOverflowTheStack(selects: Bool) throws {
      let count = 6_000
      let layout = try Self.layout(
        of: Self.attributedStringWithManyLinksAndBackgrounds(count: count),
        selection: selects ? EnabledTextSelectability.self : DisabledTextSelectability.self,
        width: 320
      )
      let runs = layout.flatMap { $0 }

      #expect(runs.contains { $0[LinkAttribute.self] != nil })
      #expect(runs.contains { $0[InlineBackgroundAttribute.self] != nil } == selects)
    }

    @Test(arguments: [true, false])
    func runsKeepTheirOrderAndAttributes(selects: Bool) throws {
      let content = try Self.mixedContent()
      let layout = try Self.layout(
        of: content,
        selection: selects ? EnabledTextSelectability.self : DisabledTextSelectability.self,
        width: 1_000
      )
      let string = try #require(layout.materializeContents().layoutAttributedStrings.first)
      func texts(where isTagged: (Text.Layout.Run) -> Bool) -> [String] {
        layout.flatMap { $0 }.filter(isTagged).map { run in
          run.characterRanges.map { (string.string as NSString).substring(with: NSRange($0)) }
            .joined()
        }
      }

      #expect(layout.materializeContents().layoutAttributedStrings.count == 1)
      #expect(string.string == "bold red link mid code tail \u{FFFC} end")
      #expect(texts { $0[LinkAttribute.self] != nil } == ["link"])
      #expect(texts { $0.attachment != nil } == ["\u{FFFC}"])
      #expect(
        !layout.flatMap { $0 }.contains {
          $0.attachment != nil && $0[InlineBackgroundAttribute.self] != nil
        })
      #expect(texts { $0[InlineBackgroundAttribute.self] != nil } == (selects ? ["code"] : []))
      #expect(
        layout.flatMap { $0 }.compactMap { $0[InlineBackgroundAttribute.self]?.color }
          == (selects ? [Self.code] : []))
    }

    private static let code = Color(red: 1, green: 0, blue: 0)

    private struct Square: Textual.Attachment {
      var description: String { "square" }
      var body: some View { Color.clear }
      func sizeThatFits(_: ProposedViewSize, in _: TextEnvironmentValues) -> CGSize {
        CGSize(width: 12, height: 12)
      }
    }

    /// Plain runs, with a link, a background and an attachment (with a background too) between them.
    private static func mixedContent() throws -> AttributedString {
      var bold = AttributedString("bold ")
      bold.font = .body.bold()
      var red = AttributedString("red ")
      red.foregroundColor = .red
      var link = AttributedString("link")
      link.link = URL(string: "https://example.com")
      var code = AttributedString("code")
      code.backgroundColor = Self.code
      var attachment = AttributedString("square")
      attachment.textual.attachment = AnyAttachment(Square())
      attachment.backgroundColor = Self.code
      var content = bold + red + link + AttributedString(" mid ") + code
      content += AttributedString(" tail ") + attachment + AttributedString(" end")
      return content
    }

    private static func layout(
      of content: AttributedString, selection: any TextSelectability.Type, width: CGFloat
    ) throws -> Text.Layout {
      let layouts = LayoutsBox()
      let host = NSHostingView(
        rootView: TextFragment(content)
          .frame(width: width)
          .fixedSize(horizontal: false, vertical: true)
          .coordinateSpace(.textContainer)
          .environment(\.textSelection, selection)
          .onPreferenceChange(Text.LayoutKey.self) { layouts.value = $0 }
      )
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: width, height: 100), styleMask: [.borderless],
        backing: .buffered,
        defer: false
      )
      window.isReleasedWhenClosed = false
      window.contentView = host
      defer { window.contentView = nil }
      for _ in 0..<4 {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
      }
      return try #require(layouts.value.first).layout
    }

    private static func attributedStringWithManyColoredRuns(count: Int) -> AttributedString {
      let colors: [Color] = [.red, .green, .blue]
      return (0..<count).reduce(into: AttributedString()) { result, index in
        var fragment = AttributedString(index.isMultiple(of: 40) ? "\n" : "x")
        fragment.foregroundColor = colors[index % colors.count]
        result += fragment
      }
    }

    /// `count` runs that cannot be merged, links and backgrounds by turns, each after a plain run.
    private static func attributedStringWithManyLinksAndBackgrounds(count: Int) -> AttributedString
    {
      (0..<count).reduce(into: AttributedString()) { result, index in
        var fragment = AttributedString("x")
        if index.isMultiple(of: 2) {
          fragment.link = URL(string: "https://example.com/\(index)")
        } else {
          fragment.backgroundColor = Self.code
        }
        result += AttributedString(index.isMultiple(of: 40) ? "\n" : " ") + fragment
      }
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
