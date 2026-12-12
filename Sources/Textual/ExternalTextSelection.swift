import SwiftUI

// MARK: - Overview
//
// An external selection lets the app hold one selection across many StructuredText and InlineText views (a
// conversation's messages and pages): each text reports where the mouse presses, drags and lifts in it, finds the
// offset closest to any point on request (its probe), and highlights the range the holder gives it. It no longer
// keeps a selection of its own.
//
// Offsets count the Characters of the text's content: the AttributedString its parser returns (`MarkupParser`), the
// unit `textual.revealCharacters` counts. For InlineText that is the text it shows; for StructuredText the blocks'
// characters as the parser has them, with whatever characters it put between blocks (no position falls inside
// those). A code block or table that scrolls on its own (`Overflow`) inherits the selection and counts in the same
// content; applying `textual.externalSelection(nil)` or another selection to it, in its style, detaches it.

extension TextualNamespace where Base: View {
  /// Hands the selection of ``StructuredText`` and ``InlineText`` to `selection`, which holds it outside them; `nil`
  /// keeps the text's own selection.
  ///
  /// It takes effect on macOS where text selection is enabled (`textual.textSelection(.enabled)`); elsewhere the text
  /// keeps its own selection. The text then highlights `selection.range`, sends mouse presses, drags and lifts to
  /// `selection.onEvent` (a press on a link that does not drag still opens it as it lifts), and copies, shares and
  /// performs `textSelectionActions` with `selection.selectedText()`. It changes no selection of its own: select all
  /// and the keyboard's selection commands go on to the next responder, and a right click selects nothing.
  public func externalSelection(_ selection: ExternalTextSelection?) -> some View {
    base
      .environment(\.externalTextSelection, selection)
      .environment(\.textContentOffsets, selection != nil)
  }
}

/// A selection held outside ``StructuredText`` and ``InlineText`` (`textual.externalSelection`). Offsets count the
/// Characters of the text's content.
public struct ExternalTextSelection {
  /// What of this text the selection covers; nil or empty for none. What does not show (`textual.revealCharacters`)
  /// is not highlighted.
  public var range: Range<Int>?
  /// Filled by the text, so its holder can find offsets in it while the mouse is pressed in another text.
  public var probe: ExternalTextSelectionProbe?
  /// The text copy, share and `textSelectionActions` use: the whole selection, wherever it is; nil for none.
  public var selectedText: @MainActor () -> String?
  /// A press, drag or lift of the mouse in this text.
  public var onEvent: @MainActor (ExternalTextSelectionEvent) -> Void

  public init(
    range: Range<Int>?,
    probe: ExternalTextSelectionProbe? = nil,
    selectedText: @escaping @MainActor () -> String?,
    onEvent: @escaping @MainActor (ExternalTextSelectionEvent) -> Void
  ) {
    self.range = range
    self.probe = probe
    self.selectedText = selectedText
    self.onEvent = onEvent
  }
}

/// A press, drag or lift of the mouse in a text with an external selection. A drag keeps coming to the text pressed
/// as the mouse leaves it; its `offset` is then this text's, held at its start above it and its end below it.
public struct ExternalTextSelectionEvent {
  public enum Phase: Hashable, Sendable {
    case down
    case dragged
    case up
  }

  public let phase: Phase
  /// The press's clicks: 1, 2 to select a word, 3 to select a block.
  public let clickCount: Int
  public let locationInWindow: CGPoint
  /// The offset in this text closest to the location: its start where the location is above it, its end where below.
  /// nil while nothing of it is laid out.
  public let offset: Int?
  /// The word (2 clicks) or block (3 clicks) at the location; nil for one click.
  public let range: Range<Int>?
  /// The link pressed; it opens as the mouse lifts unless the press drags.
  public let link: URL?

  public init(
    phase: Phase,
    clickCount: Int,
    locationInWindow: CGPoint,
    offset: Int?,
    range: Range<Int>? = nil,
    link: URL? = nil
  ) {
    self.phase = phase
    self.clickCount = clickCount
    self.locationInWindow = locationInWindow
    self.offset = offset
    self.range = range
    self.link = link
  }
}

/// Finds offsets in a text with an external selection, from anywhere: one holder makes it, the text fills it. A text
/// whose code blocks or tables scroll on their own answers for them too.
@MainActor public final class ExternalTextSelectionProbe {
  #if TEXTUAL_ENABLE_TEXT_SELECTION && canImport(AppKit) && !targetEnvironment(macCatalyst)
    private var views: [WeakBox<NSTextInteractionView>] = []

    func register(_ view: NSTextInteractionView) {
      views.removeAll { $0.wrapped == nil }
      if !views.contains(where: { $0.wrapped === view }) {
        views.append(WeakBox(view))
      }
    }

    /// The views laid out in a window that still hand their selection to this probe.
    private var shown: [NSTextInteractionView] {
      views.compactMap(\.wrapped).filter {
        $0.external?.probe === self && $0.window != nil && !$0.isHiddenOrHasHiddenAncestor
      }
    }
  #endif

  public init() {}

  /// The offset closest to `locationInWindow`, in the part of the text whose visible lines are nearest it: its start
  /// where the location is above that part, its end where below. Over a code block or table that scrolls on its own,
  /// that region's own part answers alone, however far its lines are. nil while nothing of the text shows in a window.
  public func offset(closestTo locationInWindow: CGPoint) -> Int? {
    #if TEXTUAL_ENABLE_TEXT_SELECTION && canImport(AppKit) && !targetEnvironment(macCatalyst)
      let views = shown
      let region = views.lazy.compactMap { $0.overflowRegion(containing: locationInWindow) }.first
      // A region's neighbour that only touches its edge is not over it.
      return views.filter { view in
        region.map { !view.visibleRectInWindow.intersection($0).isEmpty } ?? true
      }
      .compactMap { $0.externalHit(at: locationInWindow) }
      .min { $0.distance < $1.distance }?.offset
    #else
      nil
    #endif
  }

  /// What of `range` is laid out and shows (`textual.revealCharacters`), from its first character that does to its
  /// last; nil where none of it does.
  public func shownRange(of range: Range<Int>) -> Range<Int>? {
    #if TEXTUAL_ENABLE_TEXT_SELECTION && canImport(AppKit) && !targetEnvironment(macCatalyst)
      let ranges = shown.compactMap {
        $0.model.textRange(forContent: range).flatMap($0.model.contentRange(for:))
      }
      guard let lower = ranges.map(\.lowerBound).min(), let upper = ranges.map(\.upperBound).max()
      else { return nil }
      return lower..<upper
    #else
      nil
    #endif
  }

  /// Where the caret at content `offset` is, in window coordinates: its line's height, at its edge there. nil where
  /// that offset is not laid out and shown.
  public func caretRect(at offset: Int) -> CGRect? {
    #if TEXTUAL_ENABLE_TEXT_SELECTION && canImport(AppKit) && !targetEnvironment(macCatalyst)
      shown.lazy.compactMap { view in
        view.model.position(forContent: offset).map {
          view.convert(view.model.caretRect(for: $0), to: nil)
        }
      }.first
    #else
      nil
    #endif
  }

  /// Where the text's laid-out lines are in its window; nil while none is.
  public var frameInWindow: CGRect? {
    #if TEXTUAL_ENABLE_TEXT_SELECTION && canImport(AppKit) && !targetEnvironment(macCatalyst)
      let frame = shown.compactMap(\.textFrameInWindow).reduce(CGRect.null, CGRectUnion)
      return frame.isNull ? nil : frame
    #else
      nil
    #endif
  }
}

private struct ExternalTextSelectionKey: EnvironmentKey {
  static var defaultValue: ExternalTextSelection? { nil }
}

extension EnvironmentValues {
  var externalTextSelection: ExternalTextSelection? {
    get { self[ExternalTextSelectionKey.self] }
    set { self[ExternalTextSelectionKey.self] = newValue }
  }

  #if TEXTUAL_ENABLE_TEXT_SELECTION
    /// The external selection where text selection is enabled too, the one condition its interaction, highlight and
    /// dimmed attachments share; nil where either is off.
    var activeExternalTextSelection: ExternalTextSelection? {
      textSelection.allowsSelection ? externalTextSelection : nil
    }
  #endif

  /// Whether each block and table cell tells its fragments where their content starts even when nothing is revealed
  /// (`textRevealOffset`), for an external selection's offsets.
  @Entry var textContentOffsets = false
}
