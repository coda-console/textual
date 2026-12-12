import SwiftUI

// MARK: - Overview
//
// TextFragment renders attributed content as SwiftUI.Text with support for inline
// attachments, links, and selection. It uses a TextBuilder to construct and cache
// Text values, minimizing rebuilds during resize by keying on attachment sizes.
//
// Attachments are represented as placeholder images tagged with AttachmentAttribute. The
// actual attachment views are rendered in an overlay using the resolved Text.Layout
// geometry. Three modifiers are applied at the fragment level:
//
// - TextSelectionBackground renders selection highlights on macOS, and with them the background colors that
//   TextBuilder leaves to it (InlineBackgroundAttribute)
// - AttachmentOverlay draws attachments at their run locations with selection-aware dimming
// - TextLinkInteraction handles tap gestures on links
//
// These overlays use backgroundPreferenceValue and overlayPreferenceValue to access
// Text.Layout and render in fragment-local coordinates. Fragment-level overlays enable
// coordinate space isolation and keep scrollable regions interactive.
//
// An ancestor view must define a named coordinate space (.textContainer) for the text
// container. TextFragment uses onGeometryChange to observe the container size and rebuild
// Text when attachment sizes need to change.
//
// TextFragment is used by InlineText and StructuredText (via BlockContent) to render
// attributed content with inline attachments, links, and selection.

struct TextFragment<Content: AttributedStringProtocol>: View {
  @Environment(\.textEnvironment) private var textEnvironment
  @Environment(\.textRevealOffset) private var revealOffset
  @Environment(\.drawsInlineBackgrounds) private var drawsBackgrounds
  @State private var builder = Derived<BuilderKey, TextBuilder>()
  // The container's last size, for a builder made after it was reported (`onGeometryChange` reports changes only).
  @State private var containerSize = Box<CGSize?>(nil)

  private struct BuilderKey: Equatable {
    let content: Content
    let drawsBackgrounds: Bool
  }

  private let content: Content

  init(_ content: Content) {
    self.content = content
  }

  var body: some View {
    let textBuilder = builder(BuilderKey(content: content, drawsBackgrounds: drawsBackgrounds)) {
      TextBuilder(
        content, environment: textEnvironment, drawsBackgrounds: drawsBackgrounds,
        containerSize: containerSize.wrappedValue)
    }
    let offset = revealOffset
    let length = textBuilder.characters.count
    FragmentBody(
      content: content,
      text: textBuilder.text.customAttribute(TextFragmentAttribute(offset: offset, characters: textBuilder.characters)),
      offset: offset, attachments: content.attachments()
    )
      // Only the fragment at the moving boundary needs a new renderer and
      // accessibility label. Keep earlier fragments on the normal text path.
      .transformEnvironment(\.textReveal) { reveal in
        guard let count = reveal else { return }
        reveal = count >= offset + length ? nil : max(offset, count)
      }
      .onGeometryChange(for: CGSize?.self, of: \.textContainerSize) { size in
        guard let size else { return }
        containerSize.wrappedValue = size
        textBuilder.sizeChanged(size, environment: textEnvironment)
      }
  }

  private struct FragmentBody: View {
    @Environment(\.textReveal) private var reveal
    let content: Content
    let text: Text
    let offset: Int
    let attachments: Set<AnyAttachment>

    var body: some View {
      Group {
        if let reveal {
          text
            .textRenderer(TextRevealRenderer(count: reveal))
            .accessibilityLabel(Text(verbatim: String(content.characters.prefix(reveal - offset))))
        } else {
          text
        }
      }
      .modifier(TextSelectionBackground())
      .modifier(AttachmentOverlay(attachments: attachments, reveal: reveal))
      .modifier(TextLinkInteraction(reveal: reveal))
    }
  }
}

struct TextFragmentAttribute: TextAttribute {
  /// Where the fragment's content starts in the revealed content, in characters (`textual.revealCharacters`).
  let offset: Int
  let characters: TextFragmentCharacters
}

extension Text.Layout {
  var isTextFragment: Bool {
    textFragment != nil
  }
}

extension CoordinateSpaceProtocol where Self == NamedCoordinateSpace {
  static var textContainer: NamedCoordinateSpace {
    .named("textContainer")
  }
}

extension GeometryProxy {
  fileprivate var textContainerSize: CGSize? {
    bounds(of: .textContainer)?.size
  }
}
