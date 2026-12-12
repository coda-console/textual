import SwiftUI

// Decimal markers use monospaced digits. Size the column from the last
// ordinal during layout. Custom markers still report their intrinsic width.

extension StructuredText {
  struct OrderedList: View {
    @Environment(\.needsTextOffsets) private var contentOffsets
    @Environment(\.listItemSpacing) private var listItemSpacing
    @Environment(\.textEnvironment) private var textEnvironment

    @State private var markerWidth: CGFloat?

    private let intent: PresentationIntent.IntentType?
    private let content: AttributedSubstring

    init(intent: PresentationIntent.IntentType?, content: AttributedSubstring) {
      self.intent = intent
      self.content = content
    }

    // Keep the example identical while adding rows of the same digit count.
    private func decimalWidthExample(for last: PresentationIntent.IntentType?) -> Int {
      guard case .listItem(let ordinal) = last?.kind else { return 1 }
      var example = 1
      while example <= ordinal / 10 { example *= 10 }
      return example
    }

    var body: some View {
      let runs = content.blockRuns(parent: intent)
      let sizingOrdinal = decimalWidthExample(for: runs.last?.intent)

      BlockVStack {
        ForEach(runs.indices, id: \.self) { index in
          let run = runs[index]

          OrderedListItem(
            intent: run.intent,
            content: content[run.range],
            markerWidth: markerWidth, sizingOrdinal: sizingOrdinal
          )
          .markdownBlock(run.range, in: content, offsets: contentOffsets)
        }
      }
      .onPreferenceChange(MarkerWidthKey.self) { @MainActor in
        markerWidth = $0
      }
      .transformPreference(MarkerWidthKey.self) { $0 = nil }
      .environment(\.resolvedListItemSpacing, listItemSpacing.resolve(in: textEnvironment))
      .environment(\.listItemSpacingEnabled, true)
    }
  }
}

extension StructuredText {
  fileprivate struct OrderedListItem: View {
    @Environment(\.listItemStyle) private var listItemStyle
    @Environment(\.orderedListMarker) private var orderedListMarker

    private let intent: PresentationIntent.IntentType?
    private let content: AttributedSubstring
    private let markerWidth: CGFloat?
    private let sizingOrdinal: Int

    init(
      intent: PresentationIntent.IntentType?,
      content: AttributedSubstring,
      markerWidth: CGFloat?, sizingOrdinal: Int
    ) {
      self.intent = intent
      self.content = content
      self.markerWidth = markerWidth
      self.sizingOrdinal = sizingOrdinal
    }

    var body: some View {
      Group(subviews: BlockContent(parent: intent, content: content)) { blocks in
        ForEach(blocks) { block in
          let configuration = ListItemStyleConfiguration(
            marker: .init(marker),
            block: .init(block),
            indentationLevel: indentationLevel
          )
          let resolvedStyle = listItemStyle.resolve(configuration: configuration)

          AnyView(resolvedStyle)
            .textual.blockSpacing(block.containerValues.textualBlockSpacing)
        }
      }
    }

    @ViewBuilder private var marker: some View {
      if orderedListMarker is DecimalListMarker {
        ZStack(alignment: .trailing) {
          if ordinal < sizingOrdinal {
            marker(for: sizingOrdinal).hidden().accessibilityHidden(true)
              .transformPreference(Text.LayoutKey.self) { $0 = [] }
          }
          marker(for: ordinal)
        }
        .fixedSize()
      } else {
        marker(for: ordinal)
          .fixedSize()
          .background {
            GeometryReader { proxy in
              Color.clear.preference(key: MarkerWidthKey.self, value: proxy.size.width)
            }
          }
          .frame(width: markerWidth, alignment: .trailing)
      }
    }

    private func marker(for number: Int) -> some View {
      AnyView(
        orderedListMarker.resolve(
          configuration: .init(indentationLevel: indentationLevel, ordinal: number)))
    }

    private var indentationLevel: Int {
      content.runs.first?.presentationIntent?.indentationLevel ?? 0
    }

    private var ordinal: Int {
      guard case .listItem(let ordinal) = intent?.kind else {
        return 0
      }
      return ordinal
    }
  }

  fileprivate struct MarkerWidthKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil

    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
      value = [value, nextValue()].compactMap(\.self).max()
    }
  }
}
