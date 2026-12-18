import Foundation
import os

#if canImport(JavaScriptCore)
  import JavaScriptCore
#endif

// MARK: - Overview
//
// CodeTokenizer wraps Prism.js via JavaScriptCore for syntax highlighting. The actor
// ensures thread-safe access to the JavaScript context.
//
// If the engine can't be loaded, leave the attributed source on screen. Once
// loaded, a failed tokenization returns a plain token for the entire string.

struct CodeToken: Hashable, Sendable {
  let content: String
  let type: StructuredText.HighlighterTheme.TokenType
}

actor CodeTokenizer {
  static let shared = CodeTokenizer()

  #if canImport(JavaScriptCore)
    private let loadScript: @Sendable () -> String?
    private lazy var logger = Logger(category: .codeTokenizer)
    // The view first touches shared on the main actor. Initialize Prism only
    // inside the tokenizer, once, including when loading the bundle fails.
    private lazy var context = makeContext()

    init(loadScript: @escaping @Sendable () -> String? = CodeTokenizer.loadPrism) {
      self.loadScript = loadScript
    }

    static func loadPrism() -> String? {
      guard let url = Bundle.textual?.url(forResource: "prism-bundle", withExtension: "js") else {
        return nil
      }
      return try? String(contentsOf: url, encoding: .utf8)
    }

    private func makeContext() -> JSContext? {
      guard let context = JSContext() else {
        logger.error("JavascriptCore is not available.")
        return nil
      }

      guard let script = loadScript() else {
        logger.error("Prism JavaScript bundle is missing.")
        return nil
      }

      context.evaluateScript(script)
      return context
    }

    func tokenize(code: String, language: String) -> [CodeToken]? {
      // A newer request can supersede this one while it waits for the JS actor.
      guard !Task.isCancelled else { return [] }
      // Loading can fail while the first caller is being cancelled. Share the
      // load result, but report cancellation only to that caller.
      let context = self.context
      guard !Task.isCancelled else { return [] }
      guard let context else { return nil }
      guard
        let tokenizeCode = context.objectForKeyedSubscript("tokenizeCode"),
        let result = tokenizeCode.call(withArguments: [code, language]),
        let array = result.toArray() as? [[String: String]]
      else {
        logger.error("Tokenization failed.")
        return [CodeToken(content: code, type: .plain)]
      }

      return array.compactMap { token in
        guard
          let content = token["content"],
          let type = token["type"]
        else {
          return nil
        }
        return CodeToken(content: content, type: .init(rawValue: type))
      }
    }
  #else
    func tokenize(code: String, language: String) -> [CodeToken]? {
      nil
    }
  #endif
}

extension Logger.Textual.Category {
  fileprivate static let codeTokenizer = Self(rawValue: "codeTokenizer")
}
