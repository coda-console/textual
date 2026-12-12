#if TEXTUAL_ENABLE_TEXT_SELECTION && canImport(AppKit) && !targetEnvironment(macCatalyst)
  import SwiftUI

  // MARK: - Overview
  //
  // `AppKitTextSelectionView` renders selection highlights for a single `Text.Layout`.
  //
  // Each text fragment provides its own resolved layout and origin. The view reads the shared
  // `TextSelectionModel` from the environment, computes selection rectangles for the current
  // range within this layout, and paints them in a `Canvas` behind the text. With an external selection
  // (`textual.externalSelection`) it paints the holder's range instead, found in this layout alone.
  //
  // It first paints the backgrounds `TextBuilder` took off the text (`InlineBackgroundAttribute`), whether or not
  // anything is selected, without what the selection covers, so nothing hides the selection or leaves a sliver of
  // it. They follow `textual.revealCharacters` as the glyphs do.

  struct AppKitTextSelectionView: View {
    @Environment(TextSelectionModel.self) private var textSelectionModel: TextSelectionModel?
    @Environment(\.activeExternalTextSelection) private var external
    @Environment(\.textReveal) private var reveal
    @State private var selectionRects: [TextSelectionRect] = []

    private let layout: Text.Layout
    private let origin: CGPoint

    init(layout: Text.Layout, origin: CGPoint) {
      self.layout = layout
      self.origin = origin
    }

    var body: some View {
      let selected = selectionRects.map { $0.rect.integral }
      let backgrounds = layout.inlineBackgrounds(reveal: reveal, covering: selected)
      return Group {
        if selected.isEmpty && backgrounds.isEmpty {
          Color.clear
        } else {
          Canvas { context, _ in
            context.translateBy(x: origin.x, y: origin.y)
            for background in backgrounds {
              context.fill(Path(background.rect), with: .color(background.color))
            }
            for rect in selected {
              context.fill(Path(rect), with: .color(.init(nsColor: .selectedTextBackgroundColor)))
            }
          }
        }
      }
      .onChange(of: textSelectionModel?.selectedRange, initial: true, updateSelectionRects)
      .onChange(of: layout, initial: true, updateSelectionRects)
      .onChange(of: external?.range, updateSelectionRects)
      .onChange(of: external == nil ? nil : reveal, updateSelectionRects)
    }

    private func updateSelectionRects() {
      if let external {
        let layout = SingleTextLayoutCollection(layout: self.layout, reveal: reveal)
        selectionRects =
          external.range.flatMap(layout.textRange(forContent:))
          .map(layout.selectionRects(for:)) ?? []
        return
      }
      if let textSelectionModel,
        let selectedRange = textSelectionModel.selectedRange
      {
        selectionRects = textSelectionModel.selectionRects(for: selectedRange, layout: layout)
      } else {
        selectionRects = []
      }
    }
  }
#endif
