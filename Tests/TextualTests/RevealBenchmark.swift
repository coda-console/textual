#if os(macOS)
  import AppKit
  import SwiftUI
  import Testing

  @testable import Textual

  /// Run in isolation with TEXTUAL_BENCHMARK=1 swift test -c release --filter RevealBenchmark.
  @MainActor
  struct RevealBenchmark {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TEXTUAL_BENCHMARK"] == "1"))
    func progressiveRendering() throws {
      let string = String(repeating: "Coda 中文 Markdown 👩🏽‍💻 e\u{301} hello world. ", count: 160)
      let content = AttributedString(string)
      let count = string.count
      let map = TextFragmentCharacters(content)
      var checksum = 0
      func measure(_ name: String, iterations: Int, _ operation: (Int) -> Int) {
        let start = CACurrentMediaTime()
        for i in 0..<iterations {
          checksum &+= operation(i)
        }
        print("REVEAL \(name) \(iterations) calls \((CACurrentMediaTime() - start) * 1000) ms")
      }

      final class Probe { var value: Text.LayoutKey.Value = [] }
      let probe = Probe()
      let host = NSHostingView(
        rootView: TextFragment(content)
          .frame(width: 360)
          .fixedSize(horizontal: false, vertical: true)
          .coordinateSpace(.textContainer)
          .environment(\.textReveal, 1)
          .onPreferenceChange(Text.LayoutKey.self) { probe.value = $0 }
      )
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 360, height: 4000), styleMask: [.borderless],
        backing: .buffered, defer: false)
      window.contentView = host
      defer { window.contentView = nil }
      for _ in 0..<4 {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
      }
      let layout = try #require(probe.value.first?.layout)
      print("REVEAL characters \(count), lines \(layout.count)")
      let plain = AttributedString(String(repeating: "Markdown 流式显示 ", count: 400))
      measure("plainBuild", iterations: 100) { _ in TextFragmentCharacters(plain).units(0) }
      measure("build", iterations: 100) { _ in TextFragmentCharacters(content).units(0) }
      measure("roundtrip", iterations: 2000) {
        map.characters(inUnits: map.units($0 * count / 2000))
      }
      measure("completed", iterations: 2000) { map.revealedLength(count + $0) ?? 0 }
      measure("boundary", iterations: 500) {
        layout.textualRevealEnd($0 * count / 500) == nil ? 0 : 1
      }
      // Include SwiftUI update, layout and drawing into a reused bitmap.
      let source = Array(
        repeating: "中文 **Coda** 👩🏽‍💻 [link](https://example.com) "
          + String(repeating: "markdown ", count: 8), count: 8
      ).joined(separator: "\n\n")
      let total = try AttributedStringMarkdownParser.markdown().attributedString(for: source)
        .characters.count
      func reply(_ count: Int?) -> some View {
        StructuredText(markdown: source)
          .textual.revealCharacters(count)
          .frame(width: 360, height: 800, alignment: .topLeading)
      }
      let view = NSHostingView(rootView: reply(0))
      window.contentView = view
      view.frame = CGRect(x: 0, y: 0, width: 360, height: 800)
      let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      func draw(_ step: Int) -> Int {
        autoreleasepool {
          view.rootView = reply(step * total / 40)
          view.layoutSubtreeIfNeeded()
          view.cacheDisplay(in: view.bounds, to: bitmap)
          return bitmap.pixelsWide
        }
      }
      _ = draw(0)
      measure("frames", iterations: 40) { draw($0 + 1) }
      var usage = rusage()
      getrusage(RUSAGE_SELF, &usage)
      print("REVEAL RSS \(usage.ru_maxrss)")
      print("REVEAL checksum \(checksum)")
    }
  }
#endif
