import SwiftUI
import Testing

@testable import Textual

@MainActor
struct StreamingHighlightTests {
  private let style = CodeHighlight.Style(
    language: "swift", theme: .default, environment: .init(), intent: nil)

  private func update(
    _ code: String, _ previous: CodeHighlight?, stream: MarkdownStream = .live,
    using replacement: CodeHighlight.Style? = nil, inFlight: CodeHighlight.Request? = nil
  ) -> CodeHighlight.Update {
    let text = AttributedString(code)
    return .init(
      content: text[text.startIndex..<text.endIndex], style: replacement ?? style,
      stream: stream, previous: previous, inFlight: inFlight)
  }

  @Test func unmarkedCodeNeverRequestsHighlighting() {
    var source = AttributedString("let answer = 42\n")
    source.font = .body.monospaced()
    for phase in [MarkdownStream.live, .finished] {
      let frame = CodeHighlight.Update(
        content: source[source.startIndex..<source.endIndex], style: nil, stream: phase,
        previous: nil)
      #expect(frame.request == nil)
      #expect(frame.display == source)
    }
  }

  @Test func liveInputDoesNotDropOrRepaintFinishedTokens() throws {
    let line = "let a = 1\n"
    let first = try #require(update(line, nil).request)
    let result = first.highlight(tokens: [.init(content: line, type: .keyword)], previous: nil)
    #expect(result.text.swiftUI.foregroundColor != nil)
    let partial = line + "let b = \"中文\\\"👩🏽‍💻"
    let growing = update(partial, result)
    #expect(growing.request == nil)
    #expect(String(growing.display.characters) == partial)
    let end = growing.display.characters.index(growing.display.startIndex, offsetBy: line.count)
    #expect(AttributedString(growing.display[..<end]) == result.text)
    // Even a new parse that classifies the entire source as a single
    // multiline string must leave the already painted keyword alone.
    let closed = partial + "\"\n"
    let request = try #require(update(closed, result).request)
    let tokens = [CodeToken(content: closed, type: .string)]
    let live = request.highlight(tokens: tokens, previous: result)
    #expect(live.text.runs.first?.swiftUI.foregroundColor == result.text.swiftUI.foregroundColor)
    #expect(live.text.runs.last?.swiftUI.foregroundColor != result.text.swiftUI.foregroundColor)
    #expect(String(live.text.characters) == closed)
    #expect(update(closed, live).request == nil)
    let finish = update(closed, live, stream: .finished)
    #expect(finish.display == live.text)
    let final = try #require(finish.request).highlight(tokens: tokens, previous: live)
    #expect(final.text.runs.count == 1)
    #expect(update(closed, final, stream: .finished).request == nil)
  }

  @Test func aFollowingBlockConfirmsTheLastLineBeforeTheReplyFinishes() throws {
    let code = "let answer = 42"
    #expect(update(code, nil, stream: MarkdownStream.live.forBlock(isLast: true)).request == nil)
    let earlier = MarkdownStream.live.forBlock(isLast: false)
    let nested = earlier.forBlock(isLast: true)
    let request = try #require(update(code, nil, stream: nested).request)
    let result = request.highlight(tokens: [.init(content: code, type: .keyword)], previous: nil)
    #expect(result.text.swiftUI.foregroundColor != nil)
    #expect(result.text.font == nil)
    #expect(update(code, result, stream: nested).request == nil)
    let probe = MarkdownStream.measurement.forBlock(isLast: false)
    #expect(update(code, nil, stream: probe).request == nil)
    let final = try #require(update(code, result, stream: .finished).request)
    #expect(
      final.highlight(tokens: [.init(content: code, type: .keyword)], previous: result).text.font
        != nil)
  }

  @Test func aNewStreamDoesNotInheritACompletedPartialToken() throws {
    let final = try #require(update("let", nil, stream: .finished).request)
    let keyword = final.highlight(tokens: [.init(content: "let", type: .keyword)], previous: nil)
    let next = update("letter", keyword)
    #expect(next.display == AttributedString("letter"))
    #expect(!next.reusesPrefix)
    #expect(next.request == nil)
    let line = try #require(update("letter\n", keyword).request)
    let painted = line.highlight(
      tokens: [.init(content: "letter\n", type: .plain)], previous: keyword)
    #expect(painted.text.runs.count == 1)
  }

  @Test func growingInputKeepsOnlyCompatibleWork() throws {
    let first = "let str = \"é\"\n"
    let next = first + "print(str)\n// 追加"
    let pending = try #require(update(first, nil).request)
    let growing = update(next, nil, inFlight: pending)
    #expect(String(growing.display.characters) == next)
    #expect(growing.request == pending)
    let painted = pending.highlight(tokens: [.init(content: first, type: .string)], previous: nil)
    #expect(update(next, painted).request?.code == first + "print(str)\n")
    #expect(update(next, nil, stream: .finished, inFlight: pending).request?.code == next)
    let different = "var s = 1\n"
    #expect(update(different, nil, inFlight: pending).request?.code == different)
    let decomposed = first.decomposedStringWithCanonicalMapping + "new"
    let replaced = update(decomposed, painted)
    #expect(replaced.display.swiftUI.foregroundColor == nil)
    #expect(String(replaced.display.characters).utf8.elementsEqual(decomposed.utf8))
  }

  @Test func replacementAndStyleChangesInvalidateTheSnapshot() throws {
    let source = "let x = 42\n"
    let request = try #require(update(source, nil).request)
    let result = request.highlight(tokens: [.init(content: source, type: .keyword)], previous: nil)
    let other = update("var y", result)
    #expect(other.display == AttributedString("var y"))
    #expect(other.request == nil)
    for changedStyle in [
      CodeHighlight.Style(language: "python", theme: .default, environment: .init(), intent: nil),
      .init(
        language: "swift", theme: .default, environment: .init(colorScheme: .dark), intent: nil),
      .init(
        language: "swift",
        theme: .init(
          foregroundColor: style.theme.foregroundColor, backgroundColor: style.theme.backgroundColor
        ),
        environment: .init(), intent: nil),
    ] {
      let changed = update(source, result, using: changedStyle)
      #expect(changed.display == AttributedString(source))
      #expect(changed.request?.style == changedStyle)
    }
    let probe = update(source, result, stream: .measurement)
    #expect(probe.request == nil)
    #expect(probe.display == AttributedString(source))
  }

  @Test(arguments: [1, 17])
  @available(watchOS, unavailable)
  func streamedPrismOutputFinishesLikeOneShot(maxChunk: Int) async throws {
    let tokenizer = CodeTokenizer.shared
    let body = "let x = \"\\\"中 e\\u{301} 👋\"\n/* open\n multi-line */\nprint(x)\n"
    var input = String(repeating: body, count: 16)[...]
    var seed: UInt64 = 42
    var previous: CodeHighlight?
    var code = ""
    var bytes = 0
    var requests = 0
    var revisions = 0
    var wholeInputBytes = 0
    while !input.isEmpty {
      seed = seed &* 6_364_136_223_846_793_005 &+ 1
      let n = min(input.count, 1 + Int(seed % UInt64(maxChunk)))
      code += input.prefix(n)
      input = input.dropFirst(n)
      revisions += 1
      wholeInputBytes += code.utf8.count
      let frame = update(code, previous)
      #expect(String(frame.display.characters) == code)
      if let old = previous {
        let end = frame.display.characters.index(
          frame.display.startIndex, offsetBy: old.text.characters.count)
        #expect(AttributedString(frame.display[..<end]) == old.text)
      }
      guard let request = frame.request else { continue }
      requests += 1
      bytes += request.code.utf8.count
      let tokens = try #require(
        await tokenizer.tokenize(code: request.code, language: request.style.language))
      previous = request.highlight(tokens: tokens, previous: previous)
      #expect(update(code, previous).request == nil)
    }
    if ProcessInfo.processInfo.environment["TEXTUAL_BENCHMARK"] == "1" {
      print(
        "PRISM chunk=\(maxChunk) revisions=\(revisions) full=\(wholeInputBytes) calls=\(requests) bytes=\(bytes) final=\(code.utf8.count)"
      )
    }
    #expect(bytes > 0)
    #expect(bytes <= 10 * code.utf8.count)
    let finish = try #require(update(code, previous, stream: .finished).request)
    let tokens = try #require(await tokenizer.tokenize(code: code, language: "swift"))
    let final = finish.highlight(tokens: tokens, previous: previous)
    let once = try #require(update(code, nil, stream: .finished).request)
    #expect(final.text == once.highlight(tokens: tokens, previous: nil).text)
    #expect(String(final.text.characters) == code)
  }
}
