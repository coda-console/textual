#if os(macOS)
  import AppKit
  import SwiftUI
  import Testing

  @testable import Textual

  @MainActor
  struct RevealLayoutTests {
    private final class Probe {
      var layouts: Text.LayoutKey.Value = []
      var height: CGFloat = 0
      var lines: [[CGRect]] = []

      func capture(_ layouts: Text.LayoutKey.Value, in geometry: GeometryProxy) -> some View {
        lines = layouts.filter(\.layout.isTextFragment).map { anchored in
          let origin = geometry[anchored.origin]
          return anchored.layout.map {
            $0.typographicBounds.rect.offsetBy(dx: origin.x, dy: origin.y)
          }
        }
        return Color.clear
      }
    }

    private struct Parsed: MarkupParser {
      let value: AttributedString
      func attributedString(for input: String) throws -> AttributedString { value }
    }

    private struct Reply: View {
      let source: String
      let value: AttributedString
      let count: Int?
      let probe: Probe
      var stream: MarkdownStream = .finished

      var body: some View {
        StructuredText(source, parser: Parsed(value: value))
          .textual.overflowMode(.wrap)
          .textual.codeBlockStyle(.gitHub)
          .textual.streamingMarkdown(stream != .finished, isMeasuring: stream == .measurement)
          .textual.revealCharacters(count)
          .frame(width: 290)
          .fixedSize(horizontal: false, vertical: true)
          .onPreferenceChange(Text.LayoutKey.self) { probe.layouts = $0 }
          .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
            GeometryReader { geometry in probe.capture(layouts, in: geometry) }
          }
          .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { probe.height = $0 }
          .frame(width: 290, height: 800, alignment: .topLeading)
      }
    }

    @Test func partialFramesAndCompletionDrawTheExpectedLines() throws {
      let probe = Probe()
      let line = "Coda 中文 office אבג"
      let text = AttributedString("\n" + line + "\n\n" + line + "\r\n" + line)
      func reply(_ count: Int?) -> some View {
        TextFragment(text)
          .font(.system(size: 16))
          .foregroundStyle(.black)
          .textual.revealCharacters(count)
          .frame(width: 260, height: 140, alignment: .topLeading)
          .background(.white)
          .coordinateSpace(.textContainer)
          .onPreferenceChange(Text.LayoutKey.self) { probe.layouts = $0 }
      }
      let host = NSHostingView(rootView: reply(0))
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 260, height: 140), styleMask: [.borderless],
        backing: .buffered, defer: false)
      window.contentView = host
      defer { window.contentView = nil }
      func ink(_ count: Int?) throws -> Set<Int> {
        host.rootView = reply(count)
        host.layoutSubtreeIfNeeded()
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        var result: Set<Int> = []
        for y in 0..<image.pixelsHigh {
          for x in 0..<image.pixelsWide {
            if let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
              color.redComponent < 0.5
            {
              result.insert(y * image.pixelsWide + x)
            }
          }
        }
        return result
      }
      let hidden = try ink(0)
      let first = try ink(line.count + 2)
      let second = try ink(2 * line.count + 4)
      let completed = try ink(text.characters.count)
      let normal = try ink(nil)
      let layout = try #require(probe.layouts.first?.layout)
      let ends = layout.textualRevealEnds(line.count + 2)
      let visible = zip(layout, ends).map { line, end in
        line.contains { run in
          run.characterIndices.contains { index in end.map { index < $0 } ?? true }
        }
      }
      #expect(visible == [false, true, false, false, false])
      #expect(hidden.isEmpty)
      #expect(!first.isEmpty)
      #expect(first.isStrictSubset(of: second))
      #expect(second.isStrictSubset(of: completed))
      #expect(completed == normal)
    }

    @Test func appendingCodeUsesNewTextOnTheFirstPass() throws {
      let probe = Probe()
      func reply(_ code: String) -> some View {
        let text = AttributedString(code)
        return HighlightedTextFragment(
          text[text.startIndex..<text.endIndex], languageHint: "swift", theme: .default
        )
        .frame(width: 290)
        .onPreferenceChange(Text.LayoutKey.self) { probe.layouts = $0 }
      }
      let host = NSHostingView(rootView: reply("let x = 1"))
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 290, height: 200), styleMask: [.borderless],
        backing: .buffered, defer: false)
      window.contentView = host
      defer { window.contentView = nil }
      for _ in 0..<5 {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
      }
      let code = "let x = 12345"
      host.rootView = reply(code)
      host.layoutSubtreeIfNeeded()
      let layout = try #require(probe.layouts.first?.layout)
      #expect(layout.revealedLength(code.count - 1) == code.count - 1)
      #expect(layout.revealedLength(code.count) == nil)
    }

    @Test func appendingInsideAMixedParagraphKeepsEarlierLines() throws {
      let probe = Probe()
      let host = NSHostingView(
        rootView: Reply(source: "", value: .init(), count: nil, probe: probe))
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 290, height: 800), styleMask: [.borderless],
        backing: .buffered, defer: false)
      window.contentView = host
      defer { window.contentView = nil }
      var source = String(repeating: "中文 [Coda](https://example.com) 👩🏽‍💻 office e\u{301} ", count: 8)
      var height: CGFloat = 0
      var earlier: [CGRect] = []
      for character in "逐字追加 English words 继续测试 👋 " + String(repeating: "word ", count: 12) {
        source.append(character)
        let parsed = try AttributedStringMarkdownParser.markdown().attributedString(for: source)
        host.rootView = Reply(
          source: source, value: parsed, count: nil, probe: probe, stream: .live)
        host.layoutSubtreeIfNeeded()
        let lines = try #require(probe.lines.first)
        try #require(lines.count > 2)
        #expect(lines.starts(with: earlier))
        #expect(probe.height >= height)
        // The trailing word can wrap onto a new line as it grows.
        earlier = Array(lines.dropLast(2))
        height = probe.height
      }
    }

    @Test func movedBlocksUseTheirNewRevealOffsets() throws {
      let probe = Probe()
      let host = NSHostingView(rootView: Reply(source: "", value: .init(), count: 0, probe: probe))
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 290, height: 800), styleMask: [.borderless],
        backing: .buffered, defer: false)
      window.contentView = host
      defer { window.contentView = nil }
      for prefix in ["头", "新增文字 👋", "短"] {
        let source =
          prefix
          + "\n\n9. one\n10. two\n\n> - nested\n> - more\n\n| Name | 值 |\n| --- | --- |\n| Coda | 123 |"
        let parsed = try AttributedStringMarkdownParser.markdown().attributedString(for: source)
        host.rootView = Reply(
          source: source, value: parsed, count: 1, probe: probe, stream: .live)
        host.layoutSubtreeIfNeeded()
        let offsets = probe.layouts.compactMap { $0.layout.textFragment?.offset }
        let expected = try [prefix, "one", "two", "nested", "more", "Name", "值", "Coda", "123"].map
        {
          let range = try #require(parsed.range(of: $0))
          return parsed.characters.distance(from: parsed.startIndex, to: range.lowerBound)
        }
        #expect(offsets == expected)
      }
    }

    @Test func paintedCodeKeepsGlyphPositionsAndLineBreaks() async throws {
      let font = Font.system(size: 14, design: .monospaced)
      let style = CodeHighlight.Style(
        language: "swift", theme: .default, environment: .init(font: font), intent: nil)
      let code = String(repeating: "let message = \"中文 👋 long text\" // escaping\n", count: 6)
      let source = AttributedString(code)
      let request = try #require(
        CodeHighlight.Update(
          content: source[source.startIndex..<source.endIndex], style: style, stream: .live,
          previous: nil
        ).request)
      let tokenizer = try #require(CodeTokenizer.shared)
      let tokens = await tokenizer.tokenize(code: request.code, language: style.language)
      let painted = request.highlight(tokens: tokens, previous: nil)
      try #require(painted.text.runs.count > 1)
      let probe = Probe()
      func view(_ text: AttributedString, count: Int?) -> some View {
        TextFragment(text)
          .font(font)
          .textual.revealCharacters(count)
          .frame(width: 235)
          .fixedSize(horizontal: false, vertical: true)
          .onPreferenceChange(Text.LayoutKey.self) { probe.layouts = $0 }
          .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { probe.height = $0 }
          .frame(width: 235, height: 800, alignment: .topLeading)
      }
      let host = NSHostingView(rootView: view(source, count: nil))
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 235, height: 800), styleMask: [.borderless],
        backing: .buffered, defer: false)
      window.contentView = host
      defer { window.contentView = nil }
      func glyphs() throws -> [[CGRect]] {
        host.layoutSubtreeIfNeeded()
        return try #require(probe.layouts.first?.layout).map { line in
          line.flatMap { $0.map(\.typographicBounds.rect) }
        }
      }
      let reference = try glyphs()
      let height = probe.height
      try #require(reference.count > 6 && height > 0)
      for count in [0, 1, code.count / 2, code.count, nil] {
        host.rootView = view(painted.text, count: count)
        let actual = try glyphs()
        #expect(actual == reference)
        #expect(probe.height == height)
      }
    }

    @Test func wrappedCodeMatchesMeasurementDuringAppendsAndPauses() throws {
      let visible = Probe()
      let measure = Probe()
      let host = NSHostingView(
        rootView: Reply(source: "", value: .init(), count: nil, probe: visible))
      let copy = NSHostingView(
        rootView: Reply(source: "", value: .init(), count: nil, probe: measure))
      let windows = [host, copy].map { view in
        let window = NSWindow(
          contentRect: CGRect(x: 0, y: 0, width: 290, height: 800), styleMask: [.borderless],
          backing: .buffered, defer: false)
        window.contentView = view
        return window
      }
      defer { for window in windows { window.contentView = nil } }
      var source = "前段落 [link](https://example.com)\n\n```swift\n"
      var committed: [CGRect]?
      var lastHeight: CGFloat = 0
      for append in [
        "let count = 123\nlet s = \"",
        "中文 👋 " + String(repeating: "hello ", count: 22),
        "\\\"end\"\n/* open", "", "\n comment */\nprint(s)", "\n```",
      ] {
        source += append
        let parsed = try AttributedStringMarkdownParser.markdown().attributedString(for: source)
        copy.rootView = Reply(
          source: source, value: parsed, count: nil, probe: measure, stream: .measurement)
        copy.layoutSubtreeIfNeeded()
        try #require(measure.lines.count == 2)
        for count in [parsed.characters.count - 1, nil] {
          host.rootView = Reply(
            source: source, value: parsed, count: count, probe: visible, stream: .live)
          host.layoutSubtreeIfNeeded()
          #expect(visible.lines == measure.lines)
          #expect(visible.height == measure.height)
          #expect(visible.height >= lastHeight)
          lastHeight = visible.height
          let fixed = measure.lines[0] + measure.lines[1].prefix(1)
          if let committed { #expect(fixed == committed) } else { committed = fixed }
        }
      }
    }

    @Test(arguments: [MarkdownStream.live, .finished])
    func stableLinesWhileRevealingAndAppending(stream: MarkdownStream) throws {
      let probe = Probe()
      let host = NSHostingView(
        rootView: Reply(source: "", value: .init(), count: nil, probe: probe))
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 290, height: 800), styleMask: [.borderless],
        backing: .buffered, defer: false)
      window.contentView = host
      defer { window.contentView = nil }
      var source = ""
      var firstLines: [CGRect]?
      let chunks = [
        String(repeating: "中文 👩🏽‍💻 [link](https://example.com) אבג office e\u{301} ", count: 5),
        "\n\n9. one\n10. 第二项",
        "\n\n```swift\nlet result = 42\nlet label = \"",
        "中文 👋\"\n```",
        "\n\n| Name | 值 |\n| --- | --- |\n| Coda | 123 |",
      ]
      for chunk in chunks {
        source += chunk
        let parsed = try AttributedStringMarkdownParser.markdown().attributedString(for: source)
        let length = parsed.characters.count
        var frames: [[CGRect]]?
        var height: CGFloat?
        for count: Int? in [0, 1, length / 2, length - 1, length, nil] {
          host.rootView = Reply(
            source: source, value: parsed, count: count, probe: probe, stream: stream)
          for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
          }
          let layouts = probe.layouts.map(\.layout).filter(\.isTextFragment)
          let lines = probe.lines
          let first = try #require(lines.first)
          #expect(first.count > 1)
          if let firstLines { #expect(first == firstLines) } else { firstLines = first }
          if let frames { #expect(lines == frames) } else { frames = lines }
          #expect(probe.height > 0)
          if let height { #expect(probe.height == height) } else { height = probe.height }
          guard let count else { continue }
          for layout in layouts {
            // The full scan is the reference even for RTL and mixed-direction lines.
            let start = layout.flatMap { $0.flatMap(\.characterIndices) }.min()
            let expected = layout.revealedLength(count).flatMap { start?.advanced(by: $0) }
            #expect(layout.textualRevealEnd(count) == expected)
          }
          if chunk == chunks.last {
            let offsets = layouts.compactMap {
              $0.first?.first?[TextFragmentAttribute.self]?.offset
            }
            #expect(offsets.count == 8, "\(offsets)")
            #expect(Set(offsets).count == offsets.count)
          }
        }
      }
    }
  }
#endif
