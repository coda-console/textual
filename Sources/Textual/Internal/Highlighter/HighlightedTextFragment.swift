import SwiftUI

struct HighlightedTextFragment: View {
  @Environment(\.textEnvironment) private var textEnvironment
  @Environment(\.markdownStream) private var stream
  @State private var result: CodeHighlight?
  @State private var inFlight = Box<CodeHighlight.Request?>(nil)

  private let content: AttributedSubstring
  private let languageHint: String?
  private let theme: StructuredText.HighlighterTheme

  init(
    _ content: AttributedSubstring,
    languageHint: String?,
    theme: StructuredText.HighlighterTheme
  ) {
    self.content = content
    self.languageHint = languageHint
    self.theme = theme
  }

  var body: some View {
    let style = languageHint.map {
      CodeHighlight.Style(
        language: $0, theme: theme, environment: textEnvironment, intent: content.presentationIntent
      )
    }
    let update = CodeHighlight.Update(
      content: content, style: style, stream: stream, previous: result,
      inFlight: inFlight.wrappedValue)
    let request = update.request
    let reuse = update.reusesPrefix
    TextFragment(update.display)
      .foregroundStyle(theme.foregroundColor)
      .task(id: Tuple(request, reuse)) {
        guard !Task.isCancelled else { return }
        // Release a replaced document even if the new input has no complete line.
        if !reuse, result != nil { result = nil }
        guard let request else {
          inFlight.wrappedValue = nil
          return
        }
        inFlight.wrappedValue = request
        let tokens = await CodeTokenizer.shared.tokenize(
          code: request.code, language: request.style.language)
        guard !Task.isCancelled else { return }
        inFlight.wrappedValue = nil
        guard let tokens else { return }
        result = request.highlight(tokens: tokens, previous: result)
      }
  }
}

/// The only retained snapshot is the painted prefix. A pending parse never owns
/// the displayed text, which always comes from the current input.
struct CodeHighlight {
  struct Style: Equatable {
    let language: String
    let theme: StructuredText.HighlighterTheme
    let environment: TextEnvironmentValues
    let intent: PresentationIntent?
  }

  let request: Request
  let text: AttributedString

  struct Update {
    let display: AttributedString
    let request: Request?
    private(set) var reusesPrefix = false

    init(
      content: AttributedSubstring, style: Style?, stream: MarkdownStream,
      previous: CodeHighlight?, inFlight: Request? = nil
    ) {
      guard let style, stream != .measurement else {
        display = AttributedString(content)
        request = nil
        return
      }
      let code = String(content.characters)
      // A following sibling confirms the block's final line. Paint it now,
      // keeping the same code metrics as the rest of the live document.
      let live = stream != .finished
      var painted = 0
      if let previous, previous.request.matchesPrefix(of: code, style: style, live: live) {
        reusesPrefix = true
        painted = previous.request.code.utf8.count
        if painted == code.utf8.count {
          display = previous.text
          if live || !previous.request.live {
            request = nil
            return
          }
        } else {
          let suffix = content.unicodeScalars.index(
            content.startIndex, offsetBy: previous.text.unicodeScalars.count)
          display = previous.text + AttributedString(content[suffix...])
        }
      } else {
        display = AttributedString(content)
      }

      // Prism needs the whole context (multiline literals, comments, etc.).
      // Grow snapshots geometrically so total parsing work is linear even for
      // one-character updates. Never parse an unfinished line on a live stream.
      var snapshot = code
      if stream == .live {
        // Let a compatible job finish even if more complete lines arrive
        // faster than the tokenizer. Its result schedules the next catch-up.
        if let inFlight, inFlight.matchesPrefix(of: code, style: style, live: true) {
          request = inFlight
          return
        }
        let threshold = painted + max(1, painted / 8)
        guard code.utf8.count >= threshold else {
          request = nil
          return
        }
        // Foundation synthesizes a trailing LF even for an unfinished
        // fence. CodeBlock strips it. Only interior newlines prove a break.
        guard let newline = code.lastIndex(where: \.isNewline),
          code[...newline].utf8.count >= threshold
        else {
          request = nil
          return
        }
        snapshot = String(code[...newline])
      }
      request = Request(code: snapshot, style: style, live: live)
    }
  }

  struct Request: Equatable {
    let code: String
    let style: Style
    let live: Bool

    // Offsets below are in UTF-8. Canonically equivalent spellings can use
    // different bytes, so String.hasPrefix would not be a safe boundary.
    static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.live == rhs.live && lhs.style == rhs.style && lhs.code.utf8.elementsEqual(rhs.code.utf8)
    }

    func matchesPrefix(of source: String, style: Style, live: Bool) -> Bool {
      // A finished snapshot can end inside a token of a subsequent reply.
      // Its final font metrics can also differ from a live measurement copy.
      (!live || self.live) && self.style == style && source.utf8.starts(with: code.utf8)
    }

    @MainActor
    func highlight(tokens: [CodeToken], previous: CodeHighlight?) -> CodeHighlight {
      var output = AttributedString()
      var skip = 0
      if live, let previous, previous.request.matchesPrefix(of: code, style: style, live: true) {
        output = previous.text
        skip = previous.request.code.utf8.count
      }

      var attributes = AttributeContainer()
      attributes.presentationIntent = style.intent
      ForegroundColorProperty(style.theme.foregroundColor)
        .apply(in: &attributes, environment: style.environment)
      for token in tokens {
        let length = token.content.utf8.count
        if skip >= length {
          skip -= length
          continue
        }
        let text =
          skip == 0
          ? token.content : String(decoding: token.content.utf8.dropFirst(skip), as: UTF8.self)
        skip = 0
        var tokenAttributes = attributes
        style.theme.tokenProperties[token.type]?.apply(
          in: &tokenAttributes, environment: style.environment)
        if live {
          // A provisional weight or font can change wrapping. Paint only color
          // until the final, fully styled pass, matching the measurement copy.
          var paint = attributes
          paint.swiftUI.foregroundColor = tokenAttributes.swiftUI.foregroundColor
          tokenAttributes = paint
        }
        output.append(AttributedString(text, attributes: tokenAttributes))
      }
      return CodeHighlight(request: self, text: output)
    }
  }
}
