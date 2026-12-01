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
      Group {
        if selectionRects.isEmpty {
          Color.clear
        } else {
          Canvas { context, _ in
            context.translateBy(x: origin.x, y: origin.y)
            for selectionRect in selectionRects {
              context.fill(
                Path(selectionRect.rect.integral),
                with: .color(.init(nsColor: .selectedTextBackgroundColor))
              )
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
