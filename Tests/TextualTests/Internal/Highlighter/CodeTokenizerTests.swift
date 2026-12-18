import Foundation
import Testing
import os

@testable import Textual

struct CodeTokenizerTests {
  #if canImport(JavaScriptCore)
    @Test @MainActor
    func coldStartLoadsPrismOffTheMainThread() async {
      let loads = OSAllocatedUnfairLock(initialState: [Bool]())
      let tokenizer = CodeTokenizer {
        loads.withLock { $0.append(Thread.isMainThread) }
        return CodeTokenizer.loadPrism()
      }

      let initialLoads = loads.withLock { $0 }
      #expect(initialLoads.isEmpty)
      let tokens = await tokenizer.tokenize(code: "let answer = 42", language: "swift")
      #expect(tokens?.first == CodeToken(content: "let", type: .keyword))
      let ranOnMain = loads.withLock { $0 }
      #expect(ranOnMain == [false])
    }

    @Test
    func concurrentRequestsShareOneEngine() async {
      let loads = OSAllocatedUnfairLock(initialState: 0)
      let tokenizer = CodeTokenizer {
        loads.withLock { $0 += 1 }
        return CodeTokenizer.loadPrism()
      }

      async let first = tokenizer.tokenize(code: "let a = 42", language: "swift")
      async let second = tokenizer.tokenize(code: "const b = 7", language: "js")
      let (swift, js) = await (first, second)
      #expect(swift?.first == CodeToken(content: "let", type: .keyword))
      #expect(js?.first == CodeToken(content: "const", type: .keyword))
      #expect(swift?.map(\.content).joined() == "let a = 42")
      #expect(js?.map(\.content).joined() == "const b = 7")
      #expect(loads.withLock { $0 } == 1)
    }

    @Test
    func cancellingTheColdRequestLeavesAConcurrentBlockIntact() async throws {
      let code = String(repeating: "let alpha = 1\nlet beta = alpha + 2\n", count: 25)
      let tokenizer = CodeTokenizer {
        // Cancel whichever caller began the cold load. The other one needs
        // the same engine, even if it first reaches the actor after setup.
        withUnsafeCurrentTask { $0?.cancel() }
        return CodeTokenizer.loadPrism()
      }

      async let first = tokenizer.tokenize(code: code, language: "swift")
      async let second = tokenizer.tokenize(code: code, language: "swift")
      let results = await [first, second]
      #expect(results.filter { $0 == [] }.count == 1)
      let tokens = try #require(results.compactMap { $0 }.first { !$0.isEmpty })
      #expect(tokens.map(\.content).joined() == code)
      #expect(tokens.filter { $0.type == .keyword && $0.content == "let" }.count == 50)
    }

    @Test
    func missingScriptDoesNotRetryOnEveryLine() async {
      let loads = OSAllocatedUnfairLock(initialState: 0)
      let tokenizer = CodeTokenizer {
        loads.withLock { $0 += 1 }
        return nil
      }
      for code in ["let a = 42\n", "let a = 42\nlet b = a\n"] {
        let tokens = await tokenizer.tokenize(code: code, language: "swift")
        #expect(tokens == nil)
      }
      #expect(loads.withLock { $0 } == 1)
    }

    @Test
    func cancellationDuringAFailedLoadOnlyAffectsTheColdRequest() async {
      let tokenizer = CodeTokenizer {
        withUnsafeCurrentTask { $0?.cancel() }
        return nil
      }

      let requests = ["let a = 1", "let b = 2"].map { code in
        Task { await tokenizer.tokenize(code: code, language: "swift") }
      }
      for request in requests {
        let tokens = await request.value
        if request.isCancelled {
          #expect(tokens == [])
        } else {
          #expect(tokens == nil)
        }
      }
      #expect(requests.filter(\.isCancelled).count == 1)
    }

    @Test
    func failedScriptEvaluationPreservesTheSource() async {
      let tokenizer = CodeTokenizer { "throw new Error('Prism startup failed')" }
      let code = "let title = \"中文 👩🏽‍💻\"\nprint(title)\n"
      let tokens = await tokenizer.tokenize(code: code, language: "swift")
      #expect(tokens == [CodeToken(content: code, type: .plain)])
    }

    @Test
    func cancelledRequestsDoNotStartOrPoisonTheEngine() async {
      let loads = OSAllocatedUnfairLock(initialState: 0)
      let tokenizer = CodeTokenizer {
        loads.withLock { $0 += 1 }
        // Simulate a replacement arriving while the original request loads Prism.
        withUnsafeCurrentTask { $0?.cancel() }
        return CodeTokenizer.loadPrism()
      }
      let cancelled = await Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return await tokenizer.tokenize(code: "let", language: "swift")
      }.value
      #expect(cancelled == [])
      #expect(loads.withLock { $0 } == 0)

      let superseded = await Task {
        await tokenizer.tokenize(code: "let x", language: "swift")
      }.value
      #expect(superseded == [])
      let replacement = await tokenizer.tokenize(code: "let x = 42", language: "swift")
      #expect(replacement?.first == CodeToken(content: "let", type: .keyword))
      #expect(loads.withLock { $0 } == 1)
    }
  #endif

  @Test
  @available(watchOS, unavailable)
  func tokenize() async {
    // given
    let tokenizer = CodeTokenizer()

    // when
    let tokens = await tokenizer.tokenize(
      code: "let greeting = \"Hello, world!\"",
      language: "swift"
    )

    // then
    #expect(
      tokens == [
        .init(content: "let", type: .keyword),
        .init(content: " greeting ", type: .plain),
        .init(content: "=", type: .operator),
        .init(content: " ", type: .plain),
        .init(content: "\"Hello, world!\"", type: .string),
      ]
    )
  }

  @Test
  @available(watchOS, unavailable)
  func tokenizeUnsupportedLanguage() async {
    // given
    let tokenizer = CodeTokenizer()

    // when
    let tokens = await tokenizer.tokenize(
      code: "let greeting = \"Hello, world!\"",
      language: "unsupported"
    )

    // then
    #expect(
      tokens == [
        .init(content: "let greeting = \"Hello, world!\"", type: .plain)
      ]
    )
  }
}
