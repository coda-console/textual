import SwiftUI

// MARK: - Overview
//
// `AttachmentView` draws attachment bodies at the positions reported by SwiftUI's `Text.Layout`.
//
// The `Text` pipeline reserves space for attachments using placeholders; the overlay draws the
// real SwiftUI views on top of those placeholders. Drawing uses a `Canvas` so attachment views can
// be resolved once as symbols and efficiently drawn into each run's `typographicBounds`.
//
// Selection integration:
// On macOS, when text selection is enabled, object-style attachments are dimmed when they fall
// inside the selected range. Inline-style attachments (for example, emoji) are not dimmed.

struct AttachmentView: View {
  #if TEXTUAL_ENABLE_TEXT_SELECTION && canImport(AppKit)
    @Environment(TextSelectionModel.self) private var textSelectionModel: TextSelectionModel?
    @Environment(\.activeExternalTextSelection) private var external
    @Environment(\.textReveal) private var reveal
  #endif
  private let attachments: Set<AnyAttachment>
  private let origin: CGPoint
  private let layout: Text.Layout
  /// Where the revealed glyphs end; attachments after it are not drawn.
  private let revealCursor: Text.Layout.RevealCursor?

  init(
    attachments: Set<AnyAttachment>,
    origin: CGPoint,
    layout: Text.Layout,
    revealCursor: Text.Layout.RevealCursor? = nil
  ) {
    self.attachments = attachments
    self.origin = origin
    self.layout = layout
    self.revealCursor = revealCursor
  }

  var body: some View {
    Canvas { context, _ in
      context.translateBy(x: origin.x, y: origin.y)
      var cursor = revealCursor
      for (lineIndex, line) in zip(layout.indices, layout) {
        let revealEnd = cursor?.end(for: line)
        for (runIndex, run) in zip(line.indices, line) {
          guard
            let attachment = run.attachment,
            revealEnd.map({ end in run.characterIndices.contains { $0 < end } }) ?? true,
            let symbol = context.resolveSymbol(id: attachment)
          else {
            continue
          }

          context.opacity = opacity(
            for: attachment,
            lineIndex: lineIndex,
            runIndex: runIndex
          )

          context.draw(
            symbol,
            in: attachment.drawingBounds(
              placeholder: run.typographicBounds.rect,
              line: line.typographicBounds.rect
            )
          )
        }
      }
    } symbols: {
      ForEach(Array(attachments), id: \.self) { attachment in
        attachment.body
          .tag(attachment)
      }
    }
  }

  private func opacity(
    for attachment: AnyAttachment,
    lineIndex: Int,
    runIndex: Int
  ) -> CGFloat {
    #if TEXTUAL_ENABLE_TEXT_SELECTION && canImport(AppKit)
      if let external {
        let collection = SingleTextLayoutCollection(layout: layout, reveal: reveal)
        guard
          attachment.selectionStyle == .object, let range = external.range,
          let lines = collection.layouts.first?.lines, lines.indices.contains(lineIndex),
          lines[lineIndex].runs.indices.contains(runIndex),
          let offset = collection.contentOffset(
            at: TextPosition(
              indexPath: .init(run: runIndex, line: lineIndex, layout: 0), affinity: .downstream)
          )
        else { return 1 }
        return range.contains(offset) ? 0.5 : 1
      }
      guard
        attachment.selectionStyle == .object,
        let textSelectionModel,
        let selectedRange = textSelectionModel.selectedRange,
        let layoutIndex = textSelectionModel.layoutIndex(of: layout)
      else {
        return 1
      }

      let position = TextPosition(
        indexPath: .init(run: runIndex, line: lineIndex, layout: layoutIndex),
        affinity: .downstream
      )

      return selectedRange.contains(position) ? 0.5 : 1
    #else
      1
    #endif
  }
}
