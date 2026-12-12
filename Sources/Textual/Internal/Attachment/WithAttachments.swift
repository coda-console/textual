import SwiftUI

/// Load each resource independently and apply results at the current ranges.
/// Appends can move a resource while its original request is still running.
struct WithAttachments<Content: View>: View {
  @Environment(\.imageAttachmentLoader) private var imageLoader
  @Environment(\.emojiAttachmentLoader) private var emojiLoader
  @Environment(\.colorEnvironment) private var environment

  @State private var loader = AttachmentResolver()

  private let attributedString: AttributedString
  private let content: (AttributedString) -> Content

  init(
    _ attributedString: AttributedString,
    @ViewBuilder content: @escaping (AttributedString) -> Content
  ) {
    self.attributedString = attributedString
    self.content = content
  }

  var body: some View {
    let plan = AttachmentPlan(attributedString, environment: environment)
    let requests = plan.requests
    content(plan.applying(loader.resolved))
      .task(id: requests) {
        guard !Task.isCancelled else { return }
        loader.update(requests, images: imageLoader, emoji: emojiLoader)
      }
      .onDisappear { loader.cancelPending() }
  }
}

struct AttachmentPlan {
  struct Request: Hashable, Sendable {
    let url: URL
    let text: String
    let isEmoji: Bool
    let placeholder: AnyAttachment?
    let environment: ColorEnvironmentValues
  }

  private let source: AttributedString
  private var locations: [Request: [Range<AttributedString.Index>]] = [:]
  var requests: Set<Request> { Set(locations.keys) }

  init(_ source: AttributedString, environment: ColorEnvironmentValues) {
    self.source = source
    for run in source.runs {
      guard let url = run.imageURL ?? run.textual.emojiURL else { continue }
      let request = Request(
        url: url, text: String(source[run.range].characters), isEmoji: run.imageURL == nil,
        placeholder: run.textual.attachment, environment: environment)
      locations[request, default: []].append(run.range)
    }
  }

  func applying(_ resolved: [Request: AnyAttachment]) -> AttributedString {
    var current = source
    for (request, ranges) in locations {
      guard let attachment = resolved[request] else { continue }
      for range in ranges {
        current[range].textual.attachment = attachment
      }
    }
    return current
  }
}

/// Keep only the loads and results that the mounted document still needs.
/// A new URL must not restart an earlier load or hold up images that are ready.
@MainActor @Observable final class AttachmentResolver {
  typealias Request = AttachmentPlan.Request
  private(set) var resolved: [Request: AnyAttachment] = [:]
  @ObservationIgnored private(set) var pending: [Request: Task<Void, Never>] = [:]

  func update(_ requests: Set<Request>, images: any AttachmentLoader, emoji: any AttachmentLoader) {
    for request in pending.keys where !requests.contains(request) {
      pending.removeValue(forKey: request)?.cancel()
    }
    for request in resolved.keys where !requests.contains(request) {
      resolved.removeValue(forKey: request)
    }

    for request in requests where resolved[request] == nil && pending[request] == nil {
      let loader = request.isEmoji ? emoji : images
      pending[request] = Task { [weak self] in
        guard !Task.isCancelled else { return }
        let attachment = try? await loader.attachment(
          for: request.url, text: request.text, environment: request.environment)
        guard !Task.isCancelled, let self else { return }
        self.pending[request] = nil
        if let attachment { self.resolved[request] = AnyAttachment(attachment) }
      }
    }
  }

  func cancelPending() {
    for task in pending.values { task.cancel() }
    pending.removeAll()
  }
}
