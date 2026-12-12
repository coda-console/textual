import SwiftUI

extension StructuredText {
  struct BlockContent<Content: AttributedStringProtocol>: View {
    @Environment(\.needsTextOffsets) private var contentOffsets
    private let parent: PresentationIntent.IntentType?
    private let content: Content

    init(parent: PresentationIntent.IntentType? = nil, content: Content) {
      self.parent = parent
      self.content = content
    }

    var body: some View {
      let runs = content.blockRuns(parent: parent)
      BlockVStack {
        ForEach(runs.indices, id: \.self) { index in
          let run = runs[index]
          Block(intent: run.intent, content: content[run.range])
            .markdownBlock(run.range, in: content, offsets: contentOffsets)
        }
      }
    }
  }
}

extension StructuredText {
  struct Block: View, Equatable {
    let intent: PresentationIntent.IntentType?
    let content: AttributedSubstring

    @ViewBuilder var body: some View {
      switch intent?.kind {
      case .paragraph where content.isMathBlock:
        MathBlock(content)
      case .paragraph:
        Paragraph(content)
      case .header(let level):
        Heading(content, level: level)
      case .orderedList:
        OrderedList(intent: intent, content: content)
      case .unorderedList:
        UnorderedList(intent: intent, content: content)
      case .codeBlock(let languageHint) where languageHint?.lowercased() == "math":
        MathCodeBlock(content)
      case .codeBlock(let languageHint):
        CodeBlock(content, languageHint: languageHint)
      case .blockQuote:
        BlockQuote(intent: intent, content: content)
      case .thematicBreak:
        ThematicBreak(content)
      case .table(let columns):
        Table(intent: intent, content: content, columns: columns)
      default:
        Paragraph(content)
      }
    }
  }
}

extension View {
  // SwiftUI can reuse a subtree when its attributed substring is unchanged,
  // even though the block moved or gained a following sibling. Each level
  // contributes its local distance and marks the end of its active content.
  func markdownBlock(
    _ range: Range<AttributedString.Index>, in parent: some AttributedStringProtocol,
    offsets: Bool
  ) -> some View {
    let distance =
      offsets ? parent.characters.distance(from: parent.startIndex, to: range.lowerBound) : 0
    let last = range.upperBound == parent.endIndex
    return transformEnvironment(\.textRevealOffset) { $0 += distance }
      .transformEnvironment(\.markdownStream) { $0 = $0.forBlock(isLast: last) }
  }
}
