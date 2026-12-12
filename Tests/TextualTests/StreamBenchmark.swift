#if os(macOS)
  import AppKit
  import SwiftUI
  import Testing

  @testable import Textual

  /// Run alone with TEXTUAL_BENCHMARK=1 swift test -c release --filter StreamBenchmark.
  @MainActor
  struct StreamBenchmark {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TEXTUAL_BENCHMARK"] == "1"))
    func appendingCode() async throws {
      func reply(_ code: String, streaming: Bool) -> some View {
        let text = AttributedString(code)
        return HighlightedTextFragment(
          text[text.startIndex..<text.endIndex], languageHint: "swift", theme: .default
        )
        .monospaced()
        .textual.streamingMarkdown(streaming)
        .frame(width: 550, height: 1300, alignment: .topLeading)
        .background(.white)
        .environment(\.colorScheme, .light)
      }
      var code = String(repeating: "let message = \"中文 👋\" // hello\n", count: 32)
      let host = NSHostingView(rootView: reply(code, streaming: true))
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 550, height: 1300), styleMask: [.borderless],
        backing: .buffered, defer: false)
      window.contentView = host
      defer { window.contentView = nil }
      func firstStyle() throws -> Data {
        let region = CGRect(x: 0, y: 0, width: 92, height: 16)
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: region))
        host.cacheDisplay(in: region, to: image)
        return Data(
          bytes: try #require(image.bitmapData), count: image.pixelsHigh * image.bytesPerRow)
      }
      host.layoutSubtreeIfNeeded()
      let initial = try firstStyle()
      try await Task.sleep(for: .milliseconds(300))
      host.layoutSubtreeIfNeeded()
      let reference = try firstStyle()
      try #require(initial != reference, "The initial code must be highlighted before sampling")
      let cpuStart = clock()
      var changes = 0
      var duration = 0.0
      var revisions = 0
      let tail = String(repeating: "let text = \"stream\\\"ing\"\n/* a\nb */\n", count: 12)
      for character in tail {
        code.append(character)
        revisions += 1
        let start = CACurrentMediaTime()
        host.rootView = reply(code, streaming: true)
        host.layoutSubtreeIfNeeded()
        duration += CACurrentMediaTime() - start
        if try firstStyle() != reference { changes += 1 }
        try await Task.sleep(for: .milliseconds(10))
        host.layoutSubtreeIfNeeded()
        if try firstStyle() != reference { changes += 1 }
      }
      host.rootView = reply(code, streaming: false)
      try await Task.sleep(for: .milliseconds(100))
      host.layoutSubtreeIfNeeded()
      let cpu = Double(clock() - cpuStart) * 1000 / Double(CLOCKS_PER_SEC)
      var usage = rusage()
      getrusage(RUSAGE_SELF, &usage)
      print(
        "STREAM revisions=\(revisions) changes=\(changes) ms=\(duration * 1000) cpu=\(cpu) rss=\(usage.ru_maxrss)"
      )
    }
  }
#endif
