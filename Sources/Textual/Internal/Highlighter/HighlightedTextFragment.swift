import SwiftUI

// MARK: - Overview
//
// HighlightedTextFragment displays syntax-highlighted code using a two-phase approach.
// Tokenization runs asynchronously and is keyed by content, while highlighting runs
// synchronously on token or environment changes (theme, color scheme, dynamic type).
//
// The presentationIntent is preserved after highlighting so pasteboard formatters can
// reconstruct the block structure when copying code.

struct HighlightedTextFragment: View {
  @Environment(\.textEnvironment) private var textEnvironment

  private typealias Source = Tuple<AttributedSubstring, String?>
  @State private var result: (source: Source, tokens: [CodeToken])?
  @State private var highlighted = Derived<
    Tuple<[CodeToken], PresentationIntent?, StructuredText.HighlighterTheme, TextEnvironmentValues>,
    AttributedString
  >()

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
    let source = Source(content, languageHint)
    TextFragment(displayedCode(for: source))
      .foregroundStyle(theme.foregroundColor)
      .task(id: source) {
        guard let languageHint, let tokenizer = CodeTokenizer.shared else {
          result = nil
          return
        }
        guard !Task.isCancelled else { return }
        let tokens = await tokenizer.tokenize(
          code: String(content.characters), language: languageHint)
        guard !Task.isCancelled else { return }
        result = (source, tokens)
      }
  }

  private func displayedCode(for source: Source) -> AttributedString {
    // During an append, show the current code immediately. A previous task's
    // shorter result must never replace it while the new tokens are pending.
    guard let result, result.source == source else { return AttributedString(content) }
    let tokens = result.tokens
    let presentationIntent = content.presentationIntent
    let environment = textEnvironment
    return highlighted(Tuple(tokens, presentationIntent, theme, environment)) {
      var attributes = AttributeContainer()
      // Re-apply the presentation intent for pasteboard formatters
      attributes.presentationIntent = presentationIntent
      ForegroundColorProperty(theme.foregroundColor)
        .apply(in: &attributes, environment: environment)
      var highlightedCode = AttributedString()

      for token in tokens {
        var content = AttributedString(token.content)
        var tokenAttributes = attributes

        if let tokenProperties = theme.tokenProperties[token.type] {
          tokenProperties.apply(in: &tokenAttributes, environment: environment)
        }

        content.mergeAttributes(tokenAttributes)
        highlightedCode.append(content)
      }

      return highlightedCode
    }
  }
}
