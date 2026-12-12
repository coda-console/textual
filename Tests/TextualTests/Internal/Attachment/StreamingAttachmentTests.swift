import SwiftUI
import Testing

@testable import Textual

@MainActor
struct StreamingAttachmentTests {
  private struct Image: Textual.Attachment {
    let description: String
    var body: some View { Color.clear }
    func sizeThatFits(_: ProposedViewSize, in _: TextEnvironmentValues) -> CGSize {
      CGSize(width: 12, height: 10)
    }
  }

  private actor Loader: AttachmentLoader {
    let name: String
    private(set) var count = 0

    let gate: AsyncStream<Void>?
    init(_ name: String, gate: AsyncStream<Void>? = nil) {
      self.name = name
      self.gate = gate
    }

    func attachment(for url: URL, text: String, environment: ColorEnvironmentValues) async throws
      -> Image
    {
      count += 1
      if let gate { for await _ in gate { break } }
      return Image(description: name + " " + text)
    }
  }

  private let light = ColorEnvironmentValues(colorScheme: .light, colorSchemeContrast: .standard)
  private let url = URL(string: "https://example.com/icon")!

  @Test func lateLoadsUseCurrentRangesAndPreserveAppends() async throws {
    var photo = AttributedString("插图")
    photo.imageURL = url
    var emoji = AttributedString(":hi:")
    emoji.textual.emojiURL = url
    let original = AttachmentPlan(photo, environment: light)
    let (gate, release) = AsyncStream<Void>.makeStream()
    defer { release.finish() }
    let images = Loader("image", gate: gate)
    let emojis = Loader("emoji")
    let resolver = AttachmentResolver()
    resolver.update(original.requests, images: images, emoji: emojis)
    let imageTask = try #require(resolver.pending.values.first)

    let current = AttributedString("now ") + photo + emoji + photo + AttributedString(" 追加👋")
    let updated = AttachmentPlan(current, environment: light)
    resolver.update(updated.requests, images: images, emoji: emojis)
    let emojiTask = try #require(resolver.pending.first { $0.key.isEmoji }?.value)
    await emojiTask.value
    #expect(
      updated.applying(resolver.resolved).runs.compactMap { $0.textual.attachment?.description }
        == ["emoji :hi:"])
    release.finish()
    await imageTask.value
    let result = updated.applying(resolver.resolved)
    #expect(String(result.characters) == "now 插图:hi:插图 追加👋")
    #expect(
      result.runs.map { $0.textual.attachment?.description } == [
        nil, "image 插图", "emoji :hi:", "image 插图", nil,
      ])
    #expect(await images.count == 1)
    #expect(await emojis.count == 1)
    let removed = AttributedString("新回复")
    let cleared = AttachmentPlan(removed, environment: light)
    #expect(cleared.applying(resolver.resolved) == removed)
    resolver.update(cleared.requests, images: images, emoji: emojis)
    #expect(resolver.resolved.isEmpty)
  }

  @Test func removingAndReinsertingAnImageCancelsTheOldLoad() async throws {
    var photo = AttributedString("alt")
    photo.imageURL = url
    let plan = AttachmentPlan(photo, environment: light)
    let resolver = AttachmentResolver()
    let old = Loader("old")
    let new = Loader("new")
    resolver.update(plan.requests, images: old, emoji: old)
    let superseded = try #require(resolver.pending.values.first)
    resolver.update([], images: new, emoji: new)
    resolver.update(plan.requests, images: new, emoji: new)
    let replacement = try #require(resolver.pending.values.first)
    await replacement.value
    await superseded.value
    #expect(superseded.isCancelled)
    #expect(plan.applying(resolver.resolved).textual.attachment?.description == "new alt")
  }

  @Test func oldLoadCannotReplaceAnUpdatedPlaceholderOrDifferentResource() async throws {
    var photo = AttributedString("alt")
    photo.imageURL = url
    let original = AttachmentPlan(photo, environment: light)
    let loader = Loader("image")
    let resolver = AttachmentResolver()
    resolver.update(original.requests, images: loader, emoji: loader)
    let task = try #require(resolver.pending.values.first)
    await task.value
    let resolved = resolver.resolved
    #expect(!resolved.isEmpty)
    let dark = ColorEnvironmentValues(colorScheme: .dark, colorSchemeContrast: .standard)
    #expect(AttachmentPlan(photo, environment: dark).applying(resolved) == photo)
    var changed = AttributedString("new alt")
    changed.imageURL = url
    #expect(AttachmentPlan(changed, environment: light).applying(resolved) == changed)
    changed = photo
    changed.imageURL = url.appendingPathComponent("other")
    #expect(AttachmentPlan(changed, environment: light).applying(resolved) == changed)
    photo.textual.attachment = AnyAttachment(Image(description: "updated"))
    #expect(AttachmentPlan(photo, environment: light).applying(resolved) == photo)
  }
}
