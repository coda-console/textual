#if os(macOS)
  import AppKit
  import Observation
  import os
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

    // Keep the measured fragment mounted. Replacing the root also measures the host.
    @Observable
    @MainActor
    fileprivate final class RevealProgress {
      struct Frame: Equatable {
        let count: Int?
        let fades: [TextRevealFade]
      }

      var requested: Frame
      @ObservationIgnored var applied: Frame?

      init(count: Int? = nil) {
        requested = Frame(count: count, fades: [])
      }

      func snapshot(
        in host: NSView, count: Int?, fades: [TextRevealFade]
      ) async throws -> NSBitmapImageRep {
        let frame = Frame(count: count, fades: fades)
        requested = frame
        host.layoutSubtreeIfNeeded()

        // Observation can reach an offscreen view on a later run loop turn.
        // Bound the turns so a missing update fails even on a busy test runner.
        // Check the input SwiftUI applied, then sample the pixels exactly once.
        for _ in 0..<8 {
          if applied == frame { break }
          await withCheckedContinuation { continuation in
            RunLoop.main.perform { continuation.resume() }
          }
          host.needsLayout = true
          host.layoutSubtreeIfNeeded()
        }
        try #require(applied == frame)

        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        return image
      }
    }

    private struct Reveal: ViewModifier {
      let progress: RevealProgress

      func body(content: Content) -> some View {
        let frame = progress.requested
        content.textual.revealCharacters(frame.count, fades: frame.fades)
          .onChange(of: frame, initial: true) { progress.applied = frame }
      }
    }

    // Apply the changing reveal environment to the child. Giving it to this
    // layout too can invalidate the probe itself on every frame.
    private struct MeasureFragment: Layout {
      let measurements: OSAllocatedUnfairLock<Int>

      func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        measurements.withLock { $0 += 1 }
        return subviews[0].sizeThatFits(proposal)
      }

      func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
      ) {
        subviews[0].place(at: bounds.origin, proposal: proposal)
      }
    }

    @Test func revealWithoutFadesInstallsTextRenderer() throws {
      // A fragment's own renderer takes precedence over one inherited from its parent.
      struct ParentRenderer: TextRenderer {
        func sizeThatFits(proposal: ProposedViewSize, text: TextProxy) -> CGSize {
          CGSize(width: 200, height: 50)
        }
        func draw(layout: Text.Layout, in context: inout GraphicsContext) {}
      }
      func width(_ count: Int?) -> Int? {
        let renderer = ImageRenderer(
          content: TextFragment(AttributedString("HH"))
            .textual.revealCharacters(count)
            .textRenderer(ParentRenderer())
            .fixedSize()
        )
        return renderer.cgImage?.width
      }
      #expect(width(nil) == 200)
      let partial = try #require(width(1))
      #expect(partial < 200)
    }

    @Test func missingFragmentDrawsEveryLine() throws {
      let text = Text(verbatim: "H\nH").font(.system(size: 24))
      let renderer = TextRevealRenderer(count: 1, fades: [.init(0..<1, opacity: 0)])
      let actual = try #require(ImageRenderer(content: text.textRenderer(renderer)).cgImage)
      let expected = try #require(ImageRenderer(content: text).cgImage)
      #expect(
        NSBitmapImageRep(cgImage: actual).tiffRepresentation
          == NSBitmapImageRep(cgImage: expected).tiffRepresentation)
    }

    @Test func onlyOverlappingBlocksFadeAfterFullReveal() async throws {
      // Native blocks paint a red marker. Only the fade canvas draws blue glyphs.
      struct MarkerRenderer: TextRenderer {
        func draw(layout: Text.Layout, in context: inout GraphicsContext) {
          context.fill(Path(CGRect(x: 0, y: 0, width: 6, height: 6)), with: .color(.red))
        }
      }
      let counter = OSAllocatedUnfairLock(initialState: 0)
      let source = "H\n\nH\n\nH"
      let parsed = try AttributedStringMarkdownParser.markdown().attributedString(for: source)
      let length = parsed.characters.count
      let progress = RevealProgress(count: length)
      let reply = MeasureFragment(measurements: counter) {
        StructuredText(source, parser: Parsed(value: parsed))
          .textRenderer(MarkerRenderer())
          .modifier(Reveal(progress: progress))
      }
      .font(.system(size: 24))
      .foregroundStyle(.blue)
      .fixedSize()
      .background(.white)
      let host = NSHostingView(rootView: reply)
      let window = NSWindow(
        contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless],
        backing: .buffered, defer: false)
      window.contentView = host
      defer { window.contentView = nil }
      func ink(_ opacity: Double?) async throws -> [CGFloat] {
        let fades =
          opacity.map { [TextRevealFade((length / 2)..<(length / 2 + 1), opacity: $0)] } ?? []
        let image = try await progress.snapshot(in: host, count: length, fades: fades)
        var ink = Array(repeating: CGFloat.zero, count: 3)
        for y in 0..<image.pixelsHigh {
          for x in 0..<image.pixelsWide {
            if let color = image.colorAt(x: x, y: y) {
              ink[y * 3 / image.pixelsHigh] += color.blueComponent - color.redComponent
            }
          }
        }
        return ink
      }
      let start = try await ink(0.25)
      let measurements = counter.withLock { $0 }
      try #require(measurements > 0)
      let later = try await ink(0.75)
      let finished = try await ink(nil)
      #expect(start[0] < 0 && start[1] > 0 && start[2] < 0)
      #expect(later[0] < 0 && later[1] > start[1] && later[2] < 0)
      #expect(finished.allSatisfy { $0 < 0 })
      #expect(counter.withLock { $0 } == measurements)
    }

    @Test(arguments: [1, 2])
    func fadesChangeInkWithoutRemeasuring(displayScale: Int) async throws {
      let counter = OSAllocatedUnfairLock(initialState: 0)
      // A multi-unit character before a hard break, then two glyphs in the same run.
      let text = AttributedString("e\u{301}\nHH")
      let progress = RevealProgress()
      let reply = MeasureFragment(measurements: counter) {
        TextFragment(text)
          .environment(\.textRevealOffset, 10)
          .modifier(Reveal(progress: progress))
      }
      .font(.system(size: 24, weight: .bold))
      .foregroundStyle(.blue)
      .fixedSize()
      .background(.white)
      // Rasterize both Canvas and native Text in the same pass. Otherwise the
      // bitmap and the display can sample the unchanged first line at different scales.
      .drawingGroup(opaque: true)
      .coordinateSpace(.textContainer)
      .environment(\.displayScale, CGFloat(displayScale))
      let host = NSHostingView(rootView: reply)
      let window = NSWindow(
        contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless],
        backing: .buffered, defer: false)
      window.contentView = host
      defer { window.contentView = nil }
      func ink(_ count: Int?, _ opacity: Double?) async throws -> [CGFloat] {
        let fades =
          opacity.map {
            [TextRevealFade(12..<13, opacity: $0), TextRevealFade(13..<14, opacity: 0.25)]
          } ?? []
        let image = try await progress.snapshot(in: host, count: count, fades: fades)
        var ink = Array(repeating: CGFloat.zero, count: 3)
        for y in 0..<image.pixelsHigh {
          for x in 0..<image.pixelsWide {
            let glyph = y < image.pixelsHigh / 2 ? 0 : 1 + x * 2 / image.pixelsWide
            // Device RGB conversion can tint a white pixel by one floating-point step.
            guard let color = image.colorAt(x: x, y: y) else { continue }
            ink[glyph] += color.blueComponent - color.redComponent
          }
        }
        return ink
      }
      let start = try await ink(13, 0)
      let measurements = counter.withLock { $0 }
      try #require(measurements > 0)
      let partial = try await ink(13, 0.25)
      let full = try await ink(14, 0.5)
      let caughtUp = try await ink(nil, 0.75)
      let normal = try await ink(nil, nil)
      #expect(counter.withLock { $0 } == measurements)
      #expect(start[0] == normal[0] && start[0] > 0)
      #expect([partial, full, caughtUp].allSatisfy { $0[0] == normal[0] })
      #expect(start[1] == 0 && partial[1] > 0)
      #expect(partial[1] < full[1] && full[1] < caughtUp[1] && caughtUp[1] < normal[1])
      #expect(partial[2] == 0 && full[2] > 0 && full[2] < full[1])
      #expect(caughtUp[2] == full[2] && full[2] < normal[2])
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
      let tokens = try #require(
        await CodeTokenizer.shared.tokenize(code: request.code, language: style.language))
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
