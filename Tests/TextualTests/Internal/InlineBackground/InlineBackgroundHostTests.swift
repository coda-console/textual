#if TEXTUAL_ENABLE_TEXT_SELECTION && os(macOS)
  import AppKit
  import SwiftUI
  import Testing

  @testable import Textual

  @MainActor
  struct InlineBackgroundHostTests {
    private final class Probe {
      var value: Text.LayoutKey.Value = []
    }

    private static let code = Color(red: 1, green: 0, blue: 0)

    /// "Run `swift build` now" with its code run in `code`, linked when `linked`.
    private static func content(linked: Bool = false) -> AttributedString {
      var content =
        AttributedString("Run ") + AttributedString("swift build") + AttributedString(" now")
      let range = content.range(of: "swift build")!
      content[range].backgroundColor = code
      if linked { content[range].link = URL(string: "https://example.com") }
      return content
    }

    /// The layout `TextFragment` resolves, the way a window shows it.
    private func layout(
      of content: AttributedString,
      selection: any TextSelectability.Type,
      reveal: Int? = nil,
      external: ExternalTextSelection? = nil
    ) throws -> Text.Layout {
      let probe = Probe()
      let host = NSHostingView(
        rootView: TextFragment(content)
          .frame(width: 320)
          .fixedSize(horizontal: false, vertical: true)
          .coordinateSpace(.textContainer)
          .environment(\.textSelection, selection)
          .environment(\.textReveal, reveal)
          .environment(\.externalTextSelection, external)
          .onPreferenceChange(Text.LayoutKey.self) { probe.value = $0 }
      )
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 320, height: 200), styleMask: [.borderless],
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
      return try #require(probe.value.first).layout
    }

    /// The pixels the window shows for `content`, and where its code run is.
    private func render(
      _ content: AttributedString, reveal: Int? = nil, external: ExternalTextSelection? = nil
    ) throws -> (NSBitmapImageRep, code: CGRect) {
      let probe = Probe()
      let host = NSHostingView(
        rootView: TextFragment(content)
          .coordinateSpace(.textContainer)
          .frame(width: 320, height: 60, alignment: .topLeading)
          .environment(\.textSelection, EnabledTextSelectability.self)
          .environment(\.textReveal, reveal)
          .environment(\.externalTextSelection, external)
          .environment(\.colorScheme, .light)
          .onPreferenceChange(Text.LayoutKey.self) { probe.value = $0 }
      )
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 320, height: 60), styleMask: [.borderless],
        backing: .buffered,
        defer: false
      )
      window.isReleasedWhenClosed = false
      window.appearance = NSAppearance(named: .aqua)
      window.contentView = host
      defer { window.contentView = nil }
      host.frame = CGRect(x: 0, y: 0, width: 320, height: 60)
      for _ in 0..<6 {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
      }
      let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: rep)
      let layout = try #require(probe.value.first).layout
      let code = layout.flatMap { $0 }.first { $0[InlineBackgroundAttribute.self] != nil }
      return (rep, code?.typographicBounds.rect ?? .zero)
    }

    /// The pixel at a point of the view, whatever the bitmap's scale.
    private func color(of rep: NSBitmapImageRep, atX x: CGFloat, y: CGFloat) -> NSColor? {
      rep.colorAt(
        x: Int(x * CGFloat(rep.pixelsWide) / rep.size.width),
        y: Int(y * CGFloat(rep.pixelsHigh) / rep.size.height))
    }

    private func isRed(_ color: NSColor?) -> Bool {
      guard let color = color?.usingColorSpace(.sRGB) else { return false }
      return color.redComponent > 0.9 && color.greenComponent < 0.2 && color.blueComponent < 0.2
    }

    private func isSame(_ a: NSColor?, _ b: NSColor?) -> Bool {
      guard let a = a?.usingColorSpace(.sRGB), let b = b?.usingColorSpace(.sRGB) else {
        return false
      }
      return abs(a.redComponent - b.redComponent) < 0.02
        && abs(a.greenComponent - b.greenComponent) < 0.02
        && abs(a.blueComponent - b.blueComponent) < 0.02
    }

    @Test func thePaintedBackgroundShowsAndTheSelectionTakesItsPlace() throws {
      let selection = ExternalTextSelection(range: 0..<15, selectedText: { nil }, onEvent: { _ in })
      let (plain, code) = try render(Self.content())
      let (selected, _) = try render(Self.content(), external: selection)
      // The same text without the code's background, selected the same way: what the system shows selected.
      var unmarked = Self.content()
      unmarked.backgroundColor = nil
      let (reference, _) = try render(unmarked, external: selection)
      // Just inside the code's top and bottom edges, where no glyph is.
      let points = [(x: code.minX + 1, y: code.minY + 1), (x: code.minX + 1, y: code.maxY - 1)]

      for point in points {
        let shown = color(of: selected, atX: point.x, y: point.y)
        #expect(isSame(shown, color(of: reference, atX: point.x, y: point.y)))
        #expect(!isSame(shown, color(of: plain, atX: point.x, y: point.y)))
      }
      #expect(isRed(color(of: plain, atX: points[0].x, y: points[0].y)))
    }

    @Test func theBackgroundIsNotPaintedBeforeItIsRevealed() throws {
      let (shown, code) = try render(Self.content(), reveal: 100)
      let (hidden, _) = try render(Self.content(), reveal: 4)
      let point = (x: code.minX + 1, y: code.minY + 1)

      #expect(isRed(color(of: shown, atX: point.x, y: point.y)))
      #expect(!isRed(color(of: hidden, atX: point.x, y: point.y)))
    }

    private func hasNativeBackground(_ layout: Text.Layout) -> Bool {
      layout.materializeContents().layoutAttributedStrings.contains { string in
        var found = false
        string.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: string.length))
        { value, _, _ in
          if value != nil { found = true }
        }
        return found
      }
    }

    private func taggedRuns(_ layout: Text.Layout) -> [Text.Layout.Run] {
      layout.flatMap { $0 }.filter { $0[InlineBackgroundAttribute.self] != nil }
    }

    @Test func selectionTakesTheBackgroundOffTheText() throws {
      let layout = try layout(of: Self.content(), selection: EnabledTextSelectability.self)

      #expect(!hasNativeBackground(layout))
      let runs = taggedRuns(layout)
      #expect(runs.count == 1)
      #expect(runs.first?[InlineBackgroundAttribute.self]?.color == Self.code)
    }

    @Test func noSelectionLeavesTheBackgroundToText() throws {
      let layout = try layout(of: Self.content(), selection: DisabledTextSelectability.self)

      #expect(hasNativeBackground(layout))
      #expect(taggedRuns(layout).isEmpty)
      #expect(layout.inlineBackgrounds(reveal: nil, covering: []).isEmpty)
    }

    @Test func theBackgroundSharesItsRunWithLinkAndFragment() throws {
      let layout = try layout(
        of: Self.content(linked: true), selection: EnabledTextSelectability.self)

      let run = try #require(taggedRuns(layout).first)
      #expect(run[LinkAttribute.self]?.url == URL(string: "https://example.com"))
      #expect(run[TextFragmentAttribute.self] != nil)
      #expect(!hasNativeBackground(layout))
    }

    @Test func theBackgroundShowsWithNothingSelected() throws {
      let layout = try layout(of: Self.content(), selection: EnabledTextSelectability.self)

      let rects = layout.inlineBackgrounds(reveal: nil, covering: [])
      #expect(rects.count == 1)
      #expect(rects.first?.color == Self.code)
      #expect(rects.first?.rect == taggedRuns(layout).first?.typographicBounds.rect)
    }

    @Test func theBackgroundShowsWithAnExternalSelectionToo() throws {
      let external = ExternalTextSelection(range: nil, selectedText: { nil }, onEvent: { _ in })
      let layout = try layout(
        of: Self.content(), selection: EnabledTextSelectability.self, external: external)

      #expect(layout.inlineBackgrounds(reveal: nil, covering: []).count == 1)
      #expect(!hasNativeBackground(layout))
    }

    @Test func theBackgroundFollowsTheReveal() throws {
      let layout = try layout(
        of: Self.content(), selection: EnabledTextSelectability.self, reveal: 3)
      // "Run " is 4 characters; the code starts at the fifth.
      #expect(layout.inlineBackgrounds(reveal: 3, covering: []).isEmpty)
      #expect(layout.inlineBackgrounds(reveal: 4, covering: []).isEmpty)

      let partial = layout.inlineBackgrounds(reveal: 7, covering: [])
      let all = layout.inlineBackgrounds(reveal: nil, covering: [])
      #expect(partial.count == 1)
      #expect(try #require(partial.first).rect.width < #require(all.first).rect.width)
      #expect(layout.inlineBackgrounds(reveal: 100, covering: []) == all)
    }

    @Test func linkAndBackgroundWaitForTheirParagraphAfterSoftWraps() throws {
      let prefix = String(repeating: "wrapped 中文 ", count: 12) + "\n"
      var link = AttributedString("link")
      let url = try #require(URL(string: "https://example.com"))
      link.link = url
      link.backgroundColor = Self.code
      let layout = try layout(
        of: AttributedString(prefix) + link, selection: EnabledTextSelectability.self,
        reveal: prefix.count)
      #expect(layout.count > 2)
      let rect = try #require(layout.last?.first?.first?.typographicBounds.rect)
      let point = CGPoint(x: rect.midX, y: rect.midY)
      #expect(layout.visibleRun(at: point, reveal: prefix.count) == nil)
      #expect(layout.visibleRun(at: point, reveal: prefix.count + 1)?.url == url)
      #expect(layout.inlineBackgrounds(reveal: prefix.count, covering: []).isEmpty)
      #expect(!layout.inlineBackgrounds(reveal: prefix.count + 1, covering: []).isEmpty)
    }

    @Test func theSelectionIsLeftOutOfTheBackground() throws {
      let layout = try layout(of: Self.content(), selection: EnabledTextSelectability.self)
      let all = try #require(layout.inlineBackgrounds(reveal: nil, covering: []).first).rect
      let covering = CGRect(x: 0, y: 0, width: all.midX, height: 100)

      let rest = layout.inlineBackgrounds(reveal: nil, covering: [covering])

      #expect(
        rest.map(\.rect) == [
          CGRect(
            x: all.midX, y: all.minY, width: all.width - (all.midX - all.minX), height: all.height)
        ])
    }
  }
#endif
