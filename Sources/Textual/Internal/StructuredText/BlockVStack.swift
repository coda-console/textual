import SwiftUI

// MARK: - Overview
//
// BlockVStack arranges blocks vertically with CSS-style margin collapsing behavior. Adjacent
// blocks' top and bottom spacing collapses by taking the maximum value rather than summing,
// matching how CSS margins work.
//
// List items can override block spacing with environment-driven list item spacing for consistent
// spacing within lists regardless of individual block preferences.

extension StructuredText {
  struct BlockVStack<Content: View>: View {
    @Environment(\.multilineTextAlignment) private var textAlignment

    private let content: Content

    init(@ViewBuilder content: () -> Content) {
      self.content = content()
    }

    var body: some View {
      Group(subviews: content) { children in
        let spacing = children.reduce(BlockSpacing()) {
          $0.union($1.containerValues.textualBlockSpacing)
        }
        BlockVStackLayout(textAlignment: textAlignment) {
          ForEach(children) {
            BlockLayoutView($0, spacing: $0.containerValues.textualBlockSpacing)
          }
        }
        .containerValue(\.textualBlockSpacing, spacing)
      }
    }
  }
}

extension StructuredText {
  struct BlockAlignmentKey: LayoutValueKey {
    static let defaultValue: TextAlignment? = nil
  }

  fileprivate struct BlockLayoutView<Content: View>: View {
    @Environment(\.listItemSpacingEnabled) private var listItemSpacingEnabled
    @Environment(\.resolvedListItemSpacing) private var resolvedListItemSpacing

    private let content: Content
    private let spacing: BlockSpacing

    init(_ content: Content, spacing: BlockSpacing) {
      self.content = content
      self.spacing = spacing
    }

    var body: some View {
      content.layoutValue(
        key: BlockSpacingKey.self,
        value: listItemSpacingEnabled ? resolvedListItemSpacing : spacing
      )
    }
  }

  struct BlockVStackLayout: Layout {
    struct Cache {
      let spacings: [CGFloat]
      var preferredSpacing: ViewSpacing?
    }

    let textAlignment: TextAlignment

    func makeCache(subviews: Subviews) -> Cache {
      return Cache(
        spacings: subviews.indices.dropLast().map { index in
          let current = subviews[index]
          let next = subviews[index + 1]
          let currentBottom = current[BlockSpacingKey.self].bottom
          let nextTop = next[BlockSpacingKey.self].top

          // Take the maximum block spacing, otherwise the preferred view spacing
          return [currentBottom, nextTop].compactMap(\.self).max()
            ?? current.spacing.distance(to: next.spacing, along: .vertical)
        }
      )
    }

    func spacing(subviews: Subviews, cache: inout Cache) -> ViewSpacing {
      if let spacing = cache.preferredSpacing { return spacing }
      // Preserve Layout's default union on every edge, without traversing nested
      // blocks again for each ancestor's spacing query. Default updateCache
      // recreates this cache when the layout or its subviews change.
      let spacing = subviews.reduce(into: ViewSpacing()) { $0.formUnion($1.spacing) }
      cache.preferredSpacing = spacing
      return spacing
    }

    func sizeThatFits(
      proposal: ProposedViewSize,
      subviews: Subviews, cache: inout Cache
    ) -> CGSize {
      if let width = proposal.width, width <= 0 {
        return .zero
      }

      var size = CGSize.zero

      for view in subviews {
        let viewSize = view.sizeThatFits(.init(width: proposal.width, height: nil))
        size.height += viewSize.height
        size.width = max(size.width, viewSize.width)
      }

      size.height += cache.spacings.reduce(0, +)

      return size
    }

    // A layout that implements `explicitAlignment` replaces SwiftUI's own baseline synthesis for the
    // guides it answers, so the baselines are reproduced here: the first one comes from the first
    // block that has one, the last one from the last block that has one. `.firstTextCenter` comes
    // from the first block alone, so later blocks (code blocks, images, rules, nested lists) don't
    // pull a list marker away from the item's first line. Every other guide keeps the default.
    func explicitAlignment(
      of guide: VerticalAlignment,
      in bounds: CGRect,
      proposal: ProposedViewSize,
      subviews: Subviews, cache: inout Cache
    ) -> CGFloat? {
      guard guide == .firstTextCenter || guide == .firstTextBaseline || guide == .lastTextBaseline
      else { return nil }

      let viewProposal = ProposedViewSize(width: proposal.width, height: nil)
      var y = bounds.minY
      var lastBaseline: CGFloat?

      for (index, view) in zip(subviews.indices, subviews) {
        let dimensions = view.dimensions(in: viewProposal)

        if guide == .firstTextCenter {
          return y + dimensions[guide]
        } else if let baseline = dimensions[explicit: guide] {
          if guide == .firstTextBaseline { return y + baseline }
          lastBaseline = y + baseline
        }

        y += dimensions.height
        if index < subviews.count - 1 {
          y += cache.spacings[index]
        }
      }

      return lastBaseline
    }

    func placeSubviews(
      in bounds: CGRect,
      proposal: ProposedViewSize,
      subviews: Subviews, cache: inout Cache
    ) {
      var currentY: CGFloat = 0

      for (index, view) in zip(subviews.indices, subviews) {
        let viewProposal = ProposedViewSize(width: proposal.width, height: nil)
        let viewSize = view.sizeThatFits(viewProposal)

        var point = bounds.origin
        let alignment = view[BlockAlignmentKey.self] ?? textAlignment

        switch alignment {
        case .leading:
          break  // do nothing
        case .center:
          point.x += (bounds.width - viewSize.width) / 2
        case .trailing:
          point.x += bounds.width - viewSize.width
        }

        point.y += currentY

        view.place(at: point, proposal: viewProposal)

        currentY += viewSize.height

        if index < subviews.count - 1 {
          currentY += cache.spacings[index]
        }
      }
    }
  }
}

@available(tvOS, unavailable)
@available(watchOS, unavailable)
#Preview {
  @Previewable @State var textAlignment = TextAlignment.leading
  @Previewable @State var blockSpacing: CGFloat = 1

  VStack {
    GroupBox {
      Picker("Text Alignment", selection: $textAlignment) {
        Text("Leading").tag(TextAlignment.leading)
        Text("Center").tag(TextAlignment.center)
        Text("Trailing").tag(TextAlignment.trailing)
      }
      .pickerStyle(.segmented)
      HStack {
        Text("2nd / 3rd Spacing")
        Slider(value: $blockSpacing, in: 0...3)
      }
    }
    Spacer()
    StructuredText.BlockVStack {
      Text(
        """
        Listen to your sister, Morty. To live is to risk it all, otherwise you’re just an inert \
        chunk of randomly assembled molecules drifting wherever the universe blows you.
        """
      )
      .textual.blockSpacing(.fontScaled(bottom: 1))
      Text(
        """
        Listen, Morty, I hate to break it to you but what people call "love" is just a chemical \
        reaction that compels animals to breed. It hits hard, Morty, then it slowly fades, \
        leaving you stranded in a failing marriage. I did it. Your parents are gonna do it. \
        Break the cycle, Morty. Rise above. Focus on science.
        """
      )
      .textual.blockSpacing(.fontScaled(bottom: blockSpacing))
      Text(
        """
        Wow, I really Cronenberged up the whole place, huh Morty? Just a bunch a Cronenbergs \
        walkin' around.
        """
      )
      .textual.blockSpacing(.fontScaled(top: 1, bottom: 1))
    }
    .border(Color.red)
    Spacer()
  }
  .multilineTextAlignment(textAlignment)
  .padding()
}
