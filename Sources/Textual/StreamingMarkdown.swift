import SwiftUI

extension TextualNamespace where Base: View {
  /// Marks an append-only reply. Keep this true across pauses, including when all
  /// received characters are visible. Set it to false once the reply is complete.
  /// The active line appears immediately. Earlier highlights stay in place until
  /// the final syntax pass. Use a stable view identity for each reply.
  ///
  /// Set `isMeasuring` only on hidden copies used to estimate the live reply's
  /// size. They use the same font metrics without launching syntax highlighting.
  public func streamingMarkdown(_ active: Bool, isMeasuring: Bool = false) -> some View {
    base.environment(\.markdownStream, active ? (isMeasuring ? .measurement : .live) : .finished)
  }
}

enum MarkdownStream: Equatable, Sendable {
  case live, completedBlock, measurement, finished

  func forBlock(isLast: Bool) -> Self {
    self == .live && !isLast ? .completedBlock : self
  }
}

extension EnvironmentValues {
  @Entry var markdownStream = MarkdownStream.finished
}
