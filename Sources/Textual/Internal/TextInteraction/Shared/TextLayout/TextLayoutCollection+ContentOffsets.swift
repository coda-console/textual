#if TEXTUAL_ENABLE_TEXT_SELECTION
  import SwiftUI

  // MARK: - Overview
  //
  // An external selection (`textual.externalSelection`) counts offsets in the Characters of the text's content.
  // Each layout's fragment says where its content starts and how its characters map to the code units its positions
  // count, so positions convert both ways. Only what is laid out and shown converts: a range is cut to it, and an
  // offset found from a point lies within it.

  extension TextLayoutCollection {
    /// Where the laid-out lines are; null while there are none.
    var textFrame: CGRect {
      layouts.map(\.frame).reduce(CGRect.null, CGRectUnion)
    }

    /// The content offset closest to `point`: the start where `point` is above the text, the end where below it (in
    /// reading order, whatever the direction of its last line).
    func contentOffset(closestTo point: CGPoint) -> Int? {
      let frame = textFrame
      guard !frame.isNull else { return nil }
      if point.y < frame.minY {
        return layouts.first?.fragment?.offset
      }
      if point.y > frame.maxY, let last = layouts.last, let fragment = last.fragment {
        return fragment.offset
          + fragment.characters.characters(inUnits: last.attributedString.length)
      }
      return closestPosition(to: point).flatMap(contentOffset(at:))
    }

    func contentOffset(at position: TextPosition) -> Int? {
      guard
        layouts.indices.contains(position.indexPath.layout),
        let fragment = layouts[position.indexPath.layout].fragment
      else { return nil }
      return fragment.offset
        + fragment.characters.characters(inUnits: localCharacterIndex(at: position))
    }

    func contentRange(for range: TextRange) -> Range<Int>? {
      guard let start = contentOffset(at: range.start), let end = contentOffset(at: range.end)
      else {
        return nil
      }
      return start..<Swift.max(start, end)
    }

    /// The position of content `offset`, where it is laid out and shows (its fragment's end included); nil elsewhere.
    func position(forContent offset: Int) -> TextPosition? {
      for index in layouts.indices {
        let layout = layouts[index]
        guard let fragment = layout.fragment else { continue }
        let local = offset - fragment.offset
        guard local >= 0,
          local <= fragment.characters.characters(inUnits: layout.attributedString.length)
        else { continue }
        return position(at: index, localCharacterIndex: fragment.characters.units(local))
      }
      return nil
    }

    /// The positions of `range`'s content that are laid out and show; nil where none of it does.
    func textRange(forContent range: Range<Int>) -> TextRange? {
      let spans = layouts.indices.compactMap {
        index -> (index: Int, local: Range<Int>, fragment: TextFragmentAttribute)? in
        let layout = layouts[index]
        guard let fragment = layout.fragment else { return nil }
        let shown = fragment.characters.characters(inUnits: layout.attributedString.length)
        let lower = Swift.max(range.lowerBound - fragment.offset, 0)
        let upper = Swift.min(range.upperBound - fragment.offset, shown)
        return lower < upper ? (index, lower..<upper, fragment) : nil
      }
      guard
        let first = spans.first, let last = spans.last,
        let start = position(
          at: first.index,
          localCharacterIndex: first.fragment.characters.units(first.local.lowerBound)
        ),
        let end = position(
          at: last.index,
          localCharacterIndex: Swift.min(
            last.fragment.characters.units(last.local.upperBound),
            layouts[last.index].attributedString.length
          )
        ),
        start < end
      else { return nil }
      return TextRange(start: start, end: end)
    }
  }

  /// One fragment's layout at the origin, as far as it shows: its content offsets and selection rectangles in its
  /// own coordinates.
  struct SingleTextLayoutCollection: TextLayoutCollection {
    let layouts: [any TextLayout]

    init(layout: Text.Layout, reveal: Int?) {
      layouts = [
        LiveTextLayout(base: layout, origin: .zero, revealed: layout.revealedLength(reveal))
      ]
    }

    func isEqual(to other: any TextLayoutCollection) -> Bool { false }
    func needsPositionReconciliation(with other: any TextLayoutCollection) -> Bool { false }
    func index(of layout: Text.Layout) -> Int? { nil }
  }
#endif
