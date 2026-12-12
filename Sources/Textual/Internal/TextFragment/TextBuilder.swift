import SwiftUI

// MARK: - Overview
//
// TextBuilder constructs SwiftUI.Text from attributed content with inline attachments.
// It caches Text values keyed by attachment sizes to avoid unnecessary rebuilds during
// resize. When the container size changes, attachment sizes are recomputed and the cache
// is consulted. If the new sizes hash to the same key, the cached Text is reused.
//
// The cache key is derived from the hash of [AttachmentKey: CGSize]. Since attachment
// sizes often remain constant or repeat during incremental resize (e.g., window resizing),
// this compact key enables effective caching without storing the full proposal or
// attributed string. The cache has a count limit of 10 to prevent unbounded growth.
//
// Runs with attachments are converted to placeholder images sized by the attachment's
// sizeThatFits(_:in:) result. Placeholders are tagged with AttachmentAttribute so overlays
// can identify and render the actual attachment views at the resolved layout positions.

extension TextFragment {
  @MainActor @Observable final class TextBuilder {
    var text: Text
    @ObservationIgnored let attachments: Set<AnyAttachment>
    @ObservationIgnored let characters: TextFragmentCharacters

    @ObservationIgnored private let content: Content
    @ObservationIgnored private let cache: NSCache<KeyBox<[AttachmentKey: CGSize]>, Box<Text>>?

    @ObservationIgnored private let drawsBackgrounds: Bool

    /// `drawsBackgrounds`: whether the text's background colors are left to the view behind it
    /// (`EnvironmentValues.drawsInlineBackgrounds`), tagged on their runs instead of drawn by the `Text`.
    /// `containerSize`: the container the text is in now, if it is known, for its attachments' sizes.
    init(
      _ content: Content, environment: TextEnvironmentValues, drawsBackgrounds: Bool,
      containerSize: CGSize?
    ) {
      let attachmentSizes = content.attachmentSizes(
        for: containerSize.map { .init($0) } ?? .unspecified, in: environment)

      self.text = Text(
        attributedString: content,
        attachmentSizes: attachmentSizes,
        drawsBackgrounds: drawsBackgrounds,
        in: environment
      )
      self.drawsBackgrounds = drawsBackgrounds
      self.content = content
      self.attachments = Set(attachmentSizes.keys.map(\.attachment))
      self.characters = TextFragmentCharacters(content, hasAttachments: !attachmentSizes.isEmpty)
      if attachmentSizes.isEmpty {
        self.cache = nil
      } else {
        let cache = NSCache<KeyBox<[AttachmentKey: CGSize]>, Box<Text>>()
        cache.countLimit = 10
        self.cache = cache
        cache.setObject(Box(self.text), forKey: KeyBox(attachmentSizes))
      }
    }

    func sizeChanged(_ size: CGSize, environment: TextEnvironmentValues) {
      guard let cache else { return }
      let attachmentSizes = content.attachmentSizes(for: .init(size), in: environment)
      let cacheKey = KeyBox(attachmentSizes)

      if let text = cache.object(forKey: cacheKey) {
        self.text = text.wrappedValue
      } else {
        let text = Text(
          attributedString: content,
          attachmentSizes: attachmentSizes,
          drawsBackgrounds: drawsBackgrounds,
          in: environment
        )
        cache.setObject(Box(text), forKey: cacheKey)

        self.text = text
      }
    }
  }
}

extension Text {
  fileprivate init(
    attributedString: some AttributedStringProtocol,
    attachmentSizes: [AttachmentKey: CGSize],
    drawsBackgrounds: Bool,
    in environment: TextEnvironmentValues
  ) {
    // Runs that need nothing of their own are sliced off together, so a highlighted code block makes one `Text`
    // instead of one per color: every `+` nests the `Text`, and SwiftUI walks that nesting recursively.
    if attachmentSizes.isEmpty,
      !attributedString.runs.contains(where: {
        $0.link != nil || (drawsBackgrounds && $0.swiftUI.backgroundColor != nil)
      })
    {
      self = Text(
        AttributedString(attributedString[attributedString.startIndex..<attributedString.endIndex]))
      return
    }

    var texts: [Text] = []
    var plainRange: Range<AttributedString.Index>?

    for run in attributedString.runs {
      var runEnvironment = environment
      runEnvironment.font = run.font ?? environment.font

      let key = run.textual.attachment.map {
        AttachmentKey(attachment: $0, font: runEnvironment.font)
      }
      let size = key.flatMap { attachmentSizes[$0] }
      let background = drawsBackgrounds && size == nil ? run.swiftUI.backgroundColor : nil

      guard size != nil || background != nil || run.link != nil else {
        plainRange = (plainRange?.lowerBound ?? run.range.lowerBound)..<run.range.upperBound
        continue
      }
      if let range = plainRange {
        texts.append(Text(AttributedString(attributedString[range])))
        plainRange = nil
      }

      var text: Text

      if let key, let size {
        // Create placeholder
        text = Text(placeholderSize: size)
          .baselineOffset(key.attachment.baselineOffset(in: runEnvironment))
          .customAttribute(
            AttachmentAttribute(
              key.attachment,
              presentationIntent: run.presentationIntent
            )
          )
      } else {
        var plain = AttributedString(attributedString[run.range])
        if background != nil {
          plain.swiftUI.backgroundColor = nil
        }
        text = Text(plain)
      }

      if let background {
        text = text.customAttribute(InlineBackgroundAttribute(color: background))
      }

      // Add link attribute for TextLinkInteraction
      if let link = run.link {
        text = text.customAttribute(LinkAttribute(link))
      }

      texts.append(text)
    }
    if let range = plainRange {
      texts.append(Text(AttributedString(attributedString[range])))
    }

    // Join in pairs, level by level, so the nesting is log2 of the count rather than the count.
    while texts.count > 1 {
      texts = stride(from: 0, to: texts.count, by: 2).map { index in
        index + 1 < texts.count ? texts[index] + texts[index + 1] : texts[index]
      }
    }
    self = texts.first ?? Text(verbatim: "")
  }

  private init(placeholderSize size: CGSize) {
    self.init(SwiftUI.Image(size: size) { _ in })
  }
}

extension AttributedStringProtocol {
  fileprivate func attachmentSizes(
    for proposal: ProposedViewSize, in environment: TextEnvironmentValues
  ) -> [AttachmentKey: CGSize] {
    Dictionary(
      self.runs.compactMap { run in
        guard let attachment = run.textual.attachment else {
          return nil
        }
        var environment = environment
        environment.font = run.font ?? environment.font
        return (
          AttachmentKey(
            attachment: attachment,
            font: environment.font
          ),
          attachment.sizeThatFits(proposal, in: environment)
        )
      },
      uniquingKeysWith: { existing, _ in existing }
    )
  }
}

private struct AttachmentKey: Hashable {
  let attachment: AnyAttachment
  let font: Font?
}
