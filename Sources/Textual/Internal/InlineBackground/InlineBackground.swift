import SwiftUI

// MARK: - Overview
//
// Where Textual draws the selection itself (macOS, text selection enabled), the blue selection sits in a layer
// behind the `Text`, so a `.backgroundColor` that SwiftUI paints with the glyphs — an inline code's fill, a search
// highlight — would cover it, and a code's shorter fill would leave a sliver of blue below it.
//
// So there `TextBuilder` takes `.backgroundColor` off the `Text` it draws and tags its run with an
// `InlineBackgroundAttribute`, and `AppKitTextSelectionView` paints those backgrounds itself, before the selection
// and without the part the selection covers. Where selection is off nothing is taken off and nothing is painted
// here: SwiftUI draws the background as it always did (an offscreen render may never read the layout).

struct InlineBackgroundAttribute: TextAttribute, Hashable {
  var color: Color
}

extension EnvironmentValues {
  /// Whether a text's `.backgroundColor` is painted behind it by `AppKitTextSelectionView` instead of by `Text`.
  /// `TextFragment` decides by this, and the view paints every run tagged for it, so the two cannot disagree.
  var drawsInlineBackgrounds: Bool {
    #if TEXTUAL_ENABLE_TEXT_SELECTION && canImport(AppKit) && !targetEnvironment(macCatalyst)
      textSelection.allowsSelection
    #else
      false
    #endif
  }
}

/// A rectangle of a text's layout to fill.
struct InlineBackgroundRect: Equatable {
  var rect: CGRect
  var color: Color
}

/// A tagged run of a layout, with the slices that show as the text is revealed; `Index` is a character's index in the
/// text (`Text.Layout.CharacterIndex`).
struct InlineBackgroundRun<Index: Comparable> {
  struct Slice {
    var rect: CGRect
    var characterIndices: [Index]
  }

  var color: Color
  var rect: CGRect
  var slices: [Slice]
}

enum InlineBackground {
  /// How far apart, in points, two rects of a line may be to still be one: floating-point error only, since a
  /// real gap (between a right-to-left word and its neighbours, say) is not part of the background.
  private static let tolerance: CGFloat = 0.001

  /// The rectangles to fill for `runs`, as far as `revealEnd` (`Text.Layout.textualRevealEnd`; nil where all show):
  /// a slice shows when one of its characters comes before it, as `TextRevealRenderer` draws it.
  static func visibleRects<Index>(runs: [InlineBackgroundRun<Index>], revealEnd: Index?)
    -> [InlineBackgroundRect]
  {
    guard let revealEnd else {
      return runs.map { InlineBackgroundRect(rect: $0.rect, color: $0.color) }
    }
    return runs.flatMap { run in
      run.slices.filter { $0.characterIndices.contains { $0 < revealEnd } }
        .map { InlineBackgroundRect(rect: $0.rect, color: run.color) }
    }
  }

  /// `rects` of one line with the neighbours that touch and share a color and height made one, so a translucent
  /// color is not drawn twice where they meet.
  static func merged(_ rects: [InlineBackgroundRect]) -> [InlineBackgroundRect] {
    var result: [InlineBackgroundRect] = []
    for item in rects.sorted(by: { $0.rect.minX < $1.rect.minX }) {
      let index = result.lastIndex {
        $0.color == item.color
          && abs($0.rect.minY - item.rect.minY) <= tolerance
          && abs($0.rect.maxY - item.rect.maxY) <= tolerance
          && item.rect.minX <= $0.rect.maxX + tolerance
      }
      if let index {
        result[index].rect = result[index].rect.union(item.rect)
      } else {
        result.append(item)
      }
    }
    return result
  }

  /// `rects` without what `covering` covers.
  static func subtracting(_ rects: [InlineBackgroundRect], covering: [CGRect])
    -> [InlineBackgroundRect]
  {
    covering.reduce(rects) { rects, cover in
      rects.flatMap { item -> [InlineBackgroundRect] in
        let rect = item.rect
        let overlap = rect.intersection(cover)
        guard overlap.width > 0, overlap.height > 0 else { return [item] }
        return [
          CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: overlap.minY - rect.minY),
          CGRect(
            x: rect.minX, y: overlap.minY, width: overlap.minX - rect.minX, height: overlap.height),
          CGRect(
            x: overlap.maxX, y: overlap.minY, width: rect.maxX - overlap.maxX,
            height: overlap.height),
          CGRect(
            x: rect.minX, y: overlap.maxY, width: rect.width, height: rect.maxY - overlap.maxY),
        ]
        .filter { $0.width > 0 && $0.height > 0 }
        .map { InlineBackgroundRect(rect: $0, color: item.color) }
      }
    }
  }
}

extension Text.Layout {
  /// The backgrounds to paint behind the layout when `reveal` characters show, but for what `covering` covers.
  func inlineBackgrounds(reveal: Int?, covering: [CGRect]) -> [InlineBackgroundRect] {
    var cursor = revealCursor(reveal)
    let rects = flatMap { line -> [InlineBackgroundRect] in
      let end = cursor?.end(for: line)
      let runs = line.compactMap { run in
        run[InlineBackgroundAttribute.self].map { attribute in
          InlineBackgroundRun(
            color: attribute.color,
            rect: run.typographicBounds.rect,
            slices: end == nil
              ? []
              : run.map {
                .init(rect: $0.typographicBounds.rect, characterIndices: Array($0.characterIndices))
              }
          )
        }
      }
      return InlineBackground.merged(InlineBackground.visibleRects(runs: runs, revealEnd: end))
    }
    return InlineBackground.subtracting(rects, covering: covering)
  }
}
