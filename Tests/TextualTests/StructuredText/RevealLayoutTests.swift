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

      var body: some View {
        StructuredText(source, parser: Parsed(value: value))
          .textual.overflowMode(.wrap)
          .textual.revealCharacters(count)
          .frame(width: 290)
          .fixedSize(horizontal: false, vertical: true)
          .onPreferenceChange(Text.LayoutKey.self) { probe.layouts = $0 }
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

    @Test func stableLinesWhileRevealingAndAppending() throws {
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
        "\n\n- one\n- 第二项",
        "\n\n```\nlet result = 42\n```",
        "\n\n| Name | 值 |\n| --- | --- |\n| Coda | 123 |",
      ]
      for chunk in chunks {
        source += chunk
        let parsed = try AttributedStringMarkdownParser.markdown().attributedString(for: source)
        let length = parsed.characters.count
        var frames: [[CGRect]]?
        var height: CGFloat?
        for count: Int? in [0, 1, length / 2, length - 1, length, nil] {
          host.rootView = Reply(source: source, value: parsed, count: count, probe: probe)
          for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
          }
          let layouts = probe.layouts.map(\.layout).filter(\.isTextFragment)
          let lines = layouts.map { $0.map { $0.typographicBounds.rect } }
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
