import SwiftUI

// MARK: - Overview
//
// Revealing draws a text as far as a number of characters of its content while laying it out whole, so what is
// drawn keeps its line breaks as more of it shows. Each fragment knows where its content starts in the revealed
// content (`textRevealOffset`, set by each block) and how its characters map to its `Text`'s (attachments are one
// placeholder each). It draws the glyphs before its share of the count; selection, links, attachments and
// accessibility reach no further.

extension TextualNamespace where Base: View {
  /// Draws ``StructuredText`` or ``InlineText`` only as far as `count` characters of its content, laying it out whole.
  ///
  /// A glyph shows once the first character it draws is reached, an attachment once its first character is. Selection,
  /// links, attachments and accessibility reach only what shows. `nil` shows all of it.
  public func revealCharacters(_ count: Int?) -> some View {
    base.environment(\.textReveal, count.map { max(0, $0) })
  }
}

extension Text.Layout {
  /// The reveal boundary in the fragment's UTF-16 coordinates, or nil when fully visible.
  /// For layouts with hard paragraph breaks, use ``textualRevealEnds(_:)`` to compare
  /// against individual glyphs. SwiftUI restarts character indices in each paragraph.
  public func textualRevealEnd(_ count: Int?) -> Text.Layout.CharacterIndex? {
    guard let length = revealedLength(count) else { return nil }
    return firstTextIndex?.advanced(by: length)
  }

  /// The boundary for each line in layout order. A nil entry means the whole line shows.
  public func textualRevealEnds(_ count: Int?) -> [Text.Layout.CharacterIndex?] {
    var cursor = revealCursor(count)
    return map { cursor?.end(for: $0) }
  }

  // A hard break may leave the first line empty, without a fragment attribute.
  var textFragment: TextFragmentAttribute? {
    for line in self {
      if let run = line.first { return run[TextFragmentAttribute.self] }
    }
    return nil
  }

  private var firstTextIndex: Text.Layout.CharacterIndex? {
    // A bidi line's first visual glyph need not be its first logical character.
    for line in self {
      if let first = line.lazy.flatMap(\.characterIndices).min() { return first }
    }
    return nil
  }

  func revealedLength(_ count: Int?) -> Int? {
    guard let count, let fragment = textFragment else { return nil }
    return fragment.characters.revealedLength(count > fragment.offset ? count - fragment.offset : 0)
  }

  func revealCursor(_ count: Int?) -> RevealCursor? {
    guard let length = revealedLength(count), let first = firstTextIndex else { return nil }
    return RevealCursor(
      first: first, length: length, starts: textFragment?.characters.paragraphStarts ?? [])
  }

  /// Walk layout lines once, without allocating an array for rendering. Soft
  /// wraps retain their indices. Empty paragraphs have no glyphs to inspect.
  struct RevealCursor {
    let first: Text.Layout.CharacterIndex
    let length: Int
    let starts: [Int]
    var paragraph = 0
    var isFirstLine = true

    mutating func end(for line: Text.Layout.Line) -> Text.Layout.CharacterIndex {
      if !isFirstLine, paragraph < starts.count,
        line.isEmpty || line.contains(where: { $0.characterIndices.contains(first) })
      {
        paragraph += 1
      }
      isFirstLine = false
      let offset = paragraph == 0 ? 0 : starts[paragraph - 1]
      return first.advanced(by: Swift.max(0, length - offset))
    }
  }
}

/// A fragment's content, for revealing it as far as some of its characters.
final class TextFragmentCharacters: Hashable, Sendable {
  // Between these boundaries one character is one UTF-16 unit. Store only
  // exceptions, never a copy of the rich text or a prefix per reveal step.
  private struct Boundary {
    var characters = 0
    var units = 0
  }

  let paragraphStarts: [Int]
  private let exceptions: [Boundary]
  private let end: Boundary
  var count: Int { end.characters }

  init(_ content: some AttributedStringProtocol, hasAttachments: Bool = true) {
    var starts: [Int] = []
    var exceptions: [Boundary] = []
    var end = Boundary()
    func append(_ characters: AttributedString.CharacterView) {
      var text = String(characters)
      let length = text.utf16.count
      // LF, CR and the leading byte of U+2029. Avoid walking ordinary
      // single-unit characters individually on the first layout.
      if length == characters.count,
        !text.withUTF8({ $0.contains(0x0A) || $0.contains(0x0D) || $0.contains(0xE2) })
      {
        end.characters += length
        end.units += length
        return
      }
      for character in text {
        let width = character.utf16.count
        end.characters += 1
        end.units += width
        // CRLF is a single Character. U+2028 wraps without resetting indices.
        switch character.unicodeScalars.first?.value {
        case 0x0A, 0x0D, 0x2029: starts.append(end.units)
        default: break
        }
        if width != 1 { exceptions.append(end) }
      }
    }

    if hasAttachments {
      for run in content.runs {
        let characters = content[run.range].characters
        if run.textual.attachment != nil {
          // All the alternative text shares one placeholder.
          let length = characters.count
          end.characters += length
          end.units += 1
          if length != 1 { exceptions.append(end) }
        } else {
          append(characters)
        }
      }
    } else {
      // Syntax colors can split runs, but do not affect character offsets.
      append(content.characters)
    }
    self.paragraphStarts = starts
    self.exceptions = exceptions
    self.end = end
  }

  func revealedLength(_ count: Int) -> Int? {
    guard count < end.characters else { return nil }
    let length = units(count)
    return length < end.units ? length : nil
  }

  // At an attachment's first character the placeholder is visible, even
  // when the rest of the alternative text has yet to arrive.
  func units(_ count: Int) -> Int {
    guard count > 0 else { return 0 }
    guard count < end.characters else { return end.units }
    let i = upperBound { $0.characters <= count }
    let previous = i == 0 ? Boundary() : exceptions[i - 1]
    let units = previous.units + (count - previous.characters)
    return i == exceptions.count ? units : min(units, exceptions[i].units)
  }

  // A partial multi-unit grapheme does not count until its final unit.
  func characters(inUnits units: Int) -> Int {
    guard units > 0 else { return 0 }
    guard units < end.units else { return end.characters }
    let i = upperBound { $0.units <= units }
    let previous = i == 0 ? Boundary() : exceptions[i - 1]
    let count = previous.characters + (units - previous.units)
    return i == exceptions.count ? count : min(count, exceptions[i].characters - 1)
  }

  private func upperBound(_ included: (Boundary) -> Bool) -> Int {
    var lower = 0
    var upper = exceptions.count
    while lower < upper {
      let mid = lower + (upper - lower) / 2
      if included(exceptions[mid]) {
        lower = mid + 1
      } else {
        upper = mid
      }
    }
    return lower
  }

  static func == (lhs: TextFragmentCharacters, rhs: TextFragmentCharacters) -> Bool { lhs === rhs }
  func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

/// Draws a fragment's glyphs as far as the revealed characters reach.
struct TextRevealRenderer: TextRenderer {
  let count: Int

  func draw(layout: Text.Layout, in context: inout GraphicsContext) {
    guard var cursor = layout.revealCursor(count) else {
      for line in layout { context.draw(line) }
      return
    }
    for line in layout {
      let end = cursor.end(for: line)
      if !line.contains(where: { $0.characterIndices.contains { $0 >= end } }) {
        context.draw(line)
        continue
      }
      for run in line {
        for slice in run where slice.characterIndices.contains(where: { $0 < end }) {
          context.draw(slice)
        }
      }
      // Only this line can straddle the boundary, including in bidi text.
      break
    }
  }
}

extension EnvironmentValues {
  /// The characters of a StructuredText's or InlineText's content that show; nil for all of them.
  @Entry var textReveal: Int? = nil
  /// Where the current block's content starts in the revealed content, in characters.
  @Entry var textRevealOffset = 0

  // Block offsets stay the same when only the reveal count advances.
  var needsTextOffsets: Bool { textContentOffsets || textReveal != nil }
}
