#if os(macOS)
  import AppKit
  import SwiftUI
  import Testing

  @testable import Textual

  // A list marker sits where its item's `.firstTextCenter` is, so these tests measure real
  // `StructuredText` markers (and, for code blocks, the block's own frame) headlessly and compare
  // them with a document that has no trailing blocks, or with a single-line reference.

  @MainActor
  struct ListMarkerAlignmentTests {
    final class Frames: @unchecked Sendable {
      var values: [UUID: CGRect] = [:]
      var sortedMidYs: [CGFloat] { values.values.map(\.midY).sorted() }
    }

    struct Recorded<Content: View>: View {
      let frames: Frames
      let content: Content
      @State private var id = UUID()

      var body: some View {
        content.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("root")) }) {
          frames.values[id] = $0
        }
      }
    }

    struct OrderedMarker: StructuredText.OrderedListMarker {
      let frames: Frames
      func makeBody(configuration: Configuration) -> some View {
        Recorded(
          frames: frames,
          content: StructuredText.DecimalListMarker().makeBody(configuration: configuration))
      }
    }

    struct UnorderedMarker: StructuredText.UnorderedListMarker {
      let frames: Frames
      func makeBody(configuration: Configuration) -> some View {
        Recorded(
          frames: frames,
          content: StructuredText.HierarchicalSymbolListMarker.hierarchical(.disc, .circle, .square)
            .makeBody(configuration: configuration))
      }
    }

    // A custom style like Coda's: a language toolbar and the code body, each in its own `Overflow`.
    struct ToolbarCodeBlockStyle: StructuredText.CodeBlockStyle {
      let frames: Frames
      func makeBody(configuration: Configuration) -> some View {
        Recorded(
          frames: frames,
          content: VStack(spacing: 0) {
            Overflow { Text(configuration.languageHint ?? "code").padding(8) }
            StructuredText.GitHubCodeBlockStyle().makeBody(configuration: configuration)
          }
          .textual.blockSpacing(.init(top: 0, bottom: 16))
        )
      }
    }

    struct RecordedGitHubCodeBlockStyle: StructuredText.CodeBlockStyle {
      let frames: Frames
      func makeBody(configuration: Configuration) -> some View {
        Recorded(
          frames: frames,
          content: StructuredText.GitHubCodeBlockStyle().makeBody(configuration: configuration))
      }
    }

    struct RecordedParagraphStyle: StructuredText.ParagraphStyle {
      let frames: Frames
      func makeBody(configuration: Configuration) -> some View {
        Recorded(
          frames: frames,
          content: StructuredText.GitHubParagraphStyle().makeBody(configuration: configuration))
      }
    }

    // An in-memory image of a fixed size, so no file or network is involved. Attachments are drawn
    // into the text's canvas, so the image shows up as the height of the paragraph that holds it.
    struct FixedImage: Textual.Attachment {
      static let height: CGFloat = 60

      var description: String { "fixed image" }
      var body: some View { Color.blue.frame(width: 120, height: Self.height) }
      func sizeThatFits(_: ProposedViewSize, in _: TextEnvironmentValues) -> CGSize {
        CGSize(width: 120, height: Self.height)
      }
    }

    struct FixedImageLoader: AttachmentLoader {
      func attachment(
        for _: URL, text _: String, environment _: ColorEnvironmentValues
      ) async throws -> FixedImage {
        FixedImage()
      }
    }

    enum CodeStyle: CaseIterable {
      case gitHub, toolbar
    }

    struct Measured {
      var ordered: [CGFloat]
      var unordered: [CGFloat]
      var code: [CGRect]
      var paragraphs: [CGRect]
      var images: [CGRect] { paragraphs.filter { $0.height >= FixedImage.height } }
    }

    private func settle<V: View>(
      _ view: V, width: CGFloat, until ready: () -> Bool = { true }
    ) async {
      let host = NSHostingController(
        rootView: view.frame(width: width).fixedSize(horizontal: false, vertical: true)
          .coordinateSpace(name: "root"))
      host.sizingOptions = []
      let size = host.sizeThatFits(in: CGSize(width: width, height: 4000))
      host.view.frame = CGRect(origin: .zero, size: size)
      let window = NSWindow(
        contentRect: host.view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = host.view
      // Loaded attachments arrive asynchronously, so wait for them before settling.
      let deadline = Date(timeIntervalSinceNow: 5)
      // Sleeping frees the main actor, so the loader's continuation can run.
      while !ready() && Date() < deadline {
        host.view.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(10))
      }
      for _ in 0..<8 {
        host.view.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(10))
      }
      window.contentView = nil
    }

    private func measure(
      _ markdown: String, _ style: CodeStyle = .gitHub, width: CGFloat = 300,
      expectingImages: Int = 0
    ) async -> Measured {
      let ordered = Frames()
      let unordered = Frames()
      let code = Frames()
      let paragraphs = Frames()
      func render(_ codeBlockStyle: some StructuredText.CodeBlockStyle) async {
        let view = StructuredText(markdown: markdown)
          .textual.orderedListMarker(OrderedMarker(frames: ordered))
          .textual.unorderedListMarker(UnorderedMarker(frames: unordered))
          .textual.codeBlockStyle(codeBlockStyle)
          .textual.paragraphStyle(RecordedParagraphStyle(frames: paragraphs))
          .textual.imageAttachmentLoader(FixedImageLoader())
          .textual.structuredTextStyle(.gitHub)
          .font(.system(size: 16))
        await settle(view, width: width) {
          paragraphs.values.values.filter { $0.height >= FixedImage.height }.count
            >= expectingImages
        }
      }
      switch style {
      case .gitHub: await render(RecordedGitHubCodeBlockStyle(frames: code))
      case .toolbar: await render(ToolbarCodeBlockStyle(frames: code))
      }
      func sorted(_ frames: Frames) -> [CGRect] {
        frames.values.values.sorted { $0.minY < $1.minY }
      }
      return Measured(
        ordered: ordered.sortedMidYs, unordered: unordered.sortedMidYs, code: sorted(code),
        paragraphs: sorted(paragraphs))
    }

    private func expectEqual(
      _ actual: [CGFloat], _ expected: [CGFloat], _ label: String,
      sourceLocation: SourceLocation = #_sourceLocation
    ) {
      #expect(
        actual.count == expected.count, "\(label): \(actual) vs \(expected)",
        sourceLocation: sourceLocation)
      for (index, (a, e)) in zip(actual, expected).enumerated() {
        #expect(
          abs(a - e) <= 0.5, "\(label)[\(index)]: \(a) vs \(e) (Δ \(a - e))",
          sourceLocation: sourceLocation)
      }
    }

    // MARK: Original structure

    private static let promql = """
      ```promql
      sum(rate(http_requests_total[5m]))
      ```
      """

    private func originalMarkdown(withCode: Bool) -> String {
      """
      1. First

      2. Second

      3. **Title:**

         - plain child
         - child paragraph\(withCode ? "\n\n     " + Self.promql.replacingOccurrences(of: "\n", with: "\n     ") : "")
      """
    }

    @Test(arguments: CodeStyle.allCases)
    func trailingCodeBlockDoesNotMoveMarkers(style: CodeStyle) async {
      let control = await measure(originalMarkdown(withCode: false), style)
      let withCode = await measure(originalMarkdown(withCode: true), style)
      #expect(withCode.code.count == 1)
      #expect(control.ordered.count == 3)
      #expect(control.unordered.count == 2)
      expectEqual(withCode.ordered, control.ordered, "\(style) ordered")
      expectEqual(withCode.unordered, control.unordered, "\(style) unordered")

      // Directly: each marker is on the line of its own single-line paragraph, in both documents.
      for (name, measured) in [("control", control), ("withCode", withCode)] {
        #expect(measured.paragraphs.count == 5, "\(style) \(name) paragraphs")
        expectEqual(
          measured.ordered, measured.paragraphs.prefix(3).map(\.midY),
          "\(style) \(name) ordered line")
        expectEqual(
          measured.unordered, measured.paragraphs.suffix(2).map(\.midY),
          "\(style) \(name) unordered line")
      }

      // `3.` also sits on its title line, as it would if the title were the whole item.
      let titleOnly = await measure("1. First\n\n2. Second\n\n3. **Title:**", style)
      expectEqual(
        [withCode.ordered[2]], [titleOnly.ordered[2]], "\(style) 3. against its title line")
    }

    // MARK: Wrapped first line

    @Test(arguments: CodeStyle.allCases)
    func wrappedFirstLineKeepsMarkerOnTheFirstLine(style: CodeStyle) async {
      let long = """
        The quick brown fox jumps over the lazy dog and keeps running until this \
        sentence has wrapped over several lines of the narrow column.
        """
      let one = await measure("- Short", style)
      let wrapped = await measure(
        "- \(long)\n\n  \(Self.promql.replacingOccurrences(of: "\n", with: "\n  "))", style)
      #expect(wrapped.code.count == 1)
      expectEqual(wrapped.unordered, one.unordered, "wrapped item marker")

      let ordered = await measure(
        "1. \(long)\n\n   \(Self.promql.replacingOccurrences(of: "\n", with: "\n   "))", style)
      let single = await measure("1. Short", style)
      expectEqual(ordered.ordered, single.ordered, "wrapped ordered marker")
    }

    // MARK: Non-text trailing blocks and deeper nesting

    @Test func trailingThematicBreak() async {
      let control = await measure("- one\n\n- two\n\n- three")
      let withBreak = await measure("- one\n\n  ---\n\n- two\n\n  ---\n\n- three\n\n  ---")
      #expect(withBreak.unordered.count == 3)
      expectEqual(
        [withBreak.unordered[0]], [control.unordered[0]], "marker before a thematic break")
    }

    private static let image = "![chart](https://example.invalid/chart.png)"

    @Test func trailingImageBlock() async {
      let control = await measure("- one\n\n- two")
      let withImage = await measure("- one\n\n  \(Self.image)\n\n- two", expectingImages: 1)
      #expect(withImage.images.count == 1)
      // The marker stays on the first paragraph's line, not centered on paragraph plus image.
      expectEqual([withImage.unordered[0]], [control.unordered[0]], "marker before an image")
      expectEqual(
        [withImage.unordered[0]], [withImage.paragraphs[0].midY], "marker on its paragraph line")
    }

    @Test(arguments: ["", "\n\n  after the image", "\n\n  after the image\n\n  ```\n  code\n  ```"])
    func imageFirstBlock(trailing: String) async {
      let alone = await measure("- \(Self.image)", expectingImages: 1)
      let withTrailing = await measure("- \(Self.image)\(trailing)\n\n- next", expectingImages: 1)
      let image = withTrailing.images.first ?? .zero
      #expect(withTrailing.images.count == 1)
      let marker = withTrailing.unordered.first ?? .nan
      #expect(marker.isFinite)
      // The marker is on the image's line, wherever the image sits, and trailing blocks don't move it.
      #expect(marker >= image.minY && marker <= image.maxY, "\(marker) outside \(image)")
      expectEqual([marker], [alone.unordered[0]], "marker with trailing blocks")
    }

    @Test(arguments: CodeStyle.allCases)
    func deeplyNestedListsWithCode(style: CodeStyle) async {
      func markdown(withCode: Bool) -> String {
        let code = withCode ? "\n\n        ```\n        code\n        ```" : ""
        return """
          1. One
             - L2 a
               - L3 a
                 1. L4 a\(code)
               - L3 b
             - L2 b

          2. Two
          """
      }
      let control = await measure(markdown(withCode: false), style)
      let withCode = await measure(markdown(withCode: true), style)
      #expect(withCode.code.count == 1)
      // Markers after the code block move down with it; those on or above its line must not move.
      expectEqual(
        Array(withCode.ordered.prefix(2)), Array(control.ordered.prefix(2)), "\(style) ordered")
      expectEqual(
        Array(withCode.unordered.prefix(2)), Array(control.unordered.prefix(2)),
        "\(style) unordered")
    }

    // MARK: First block is a list or a code block

    @Test func nestedListFirstBlockSharesTheNestedMarkerLine() async {
      let nested = await measure("- - nested\n  - second\n\n  ```\n  code\n  ```\n\n- next")
      let reference = await measure("- nested\n- second")
      #expect(nested.code.count == 1)
      // The outer and the first nested marker are on the same first line.
      expectEqual(
        [nested.unordered[0], nested.unordered[1]],
        [reference.unordered[0], reference.unordered[0]], "outer and nested")

      let ordered = await measure(
        "1. 1. nested\n   2. second\n\n   ```\n   code\n   ```\n\n2. next")
      let orderedReference = await measure("1. nested\n2. second")
      expectEqual(
        [ordered.ordered[0], ordered.ordered[1]],
        [orderedReference.ordered[0], orderedReference.ordered[0]], "ordered outer and nested")
    }

    @Test(arguments: CodeStyle.allCases)
    func codeBlockFirstBlockCentersOnTheBlock(style: CodeStyle) async {
      for source in ["code", "one\ntwo\nthree"] {
        for trailing in ["", "\n\n  after the code"] {
          let result = await measure(
            "- ```\n  \(source.replacingOccurrences(of: "\n", with: "\n  "))\n  ```\(trailing)",
            style)
          let marker = result.unordered.first ?? .nan
          let code = result.code.first ?? .zero
          #expect(marker.isFinite)
          // The marker lands on the middle of the whole block, as it did before this fix.
          // For the toolbar style the block is toolbar plus body, and the middle is of both.
          #expect(
            abs(marker - code.midY) <= 0.5,
            "\(style) \(source.count) \(trailing.isEmpty): \(marker) vs \(code)")
        }
      }
    }

    // MARK: Baselines of BlockVStack itself

    struct StackFrames {
      var lead: CGRect
      var stack: CGRect
    }

    private func stackFrames(
      alignment: VerticalAlignment, blocks: Bool, firstClear: Bool = false, lastClear: Bool = false
    ) async -> StackFrames {
      let lead = Frames()
      let stack = Frames()
      func children() -> some View {
        Group {
          if firstClear {
            Color.clear.frame(width: 10, height: 12).textual.blockSpacing(.init(top: 0, bottom: 0))
          }
          Text("alpha beta gamma delta epsilon zeta eta theta iota kappa lambda").lineLimit(3)
            .textual.blockSpacing(.init(top: 0, bottom: 0))
          Text("second block").textual.blockSpacing(.init(top: 0, bottom: 0))
          if lastClear {
            Color.clear.frame(width: 10, height: 12).textual.blockSpacing(.init(top: 0, bottom: 0))
          }
        }
      }
      let view = HStack(alignment: alignment, spacing: 8) {
        Recorded(frames: lead, content: Text("Lead").font(.system(size: 30)))
        Recorded(
          frames: stack,
          content: Group {
            if blocks {
              StructuredText.BlockVStack { children() }
            } else {
              VStack(alignment: .leading, spacing: 0) { children() }
            }
          }
          .frame(width: 140)
        )
      }
      .font(.system(size: 14))
      await settle(view, width: 220)
      return StackFrames(
        lead: lead.values.values.first ?? .zero, stack: stack.values.values.first ?? .zero)
    }

    @Test(arguments: [VerticalAlignment.firstTextBaseline, .lastTextBaseline])
    func blockVStackKeepsItsBaselines(alignment: VerticalAlignment) async {
      for (firstClear, lastClear) in [(false, false), (true, false), (false, true), (true, true)] {
        let block = await stackFrames(
          alignment: alignment, blocks: true, firstClear: firstClear, lastClear: lastClear)
        let plain = await stackFrames(
          alignment: alignment, blocks: false, firstClear: firstClear, lastClear: lastClear)
        #expect(
          abs((block.lead.minY - block.stack.minY) - (plain.lead.minY - plain.stack.minY)) <= 0.5,
          "\(alignment) clear(\(firstClear),\(lastClear)): \(block) vs \(plain)")
      }
    }
  }
#endif
