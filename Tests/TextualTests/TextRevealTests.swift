import SwiftUI
import Testing

@testable import Textual

struct TextRevealTests {
  private struct Placeholder: Textual.Attachment {
    var description: String { "image" }
    var body: some View { Color.clear }
    func sizeThatFits(_: ProposedViewSize, in _: TextEnvironmentValues) -> CGSize { .zero }
  }

  @Test func offsetsMatchEveryBoundaryInBothDirections() {
    let samples = ["", "中文 and ASCII", "🇨🇳😀👩🏽‍💻", "e\u{301}x\r\n", "אבג", "a\u{301}\u{304}"]
    for sample in samples {
      var content = AttributedString(sample)
      var alt = AttributedString("🌲配图")
      alt.textual.attachment = AnyAttachment(Placeholder())
      content += alt
      content += AttributedString(sample)
      let map = TextFragmentCharacters(content)
      let widths = sample.map { $0.utf16.count }
      let advances = widths + [1, 0, 0] + widths
      let boundaries = advances.reduce(into: [0]) { $0.append($0.last! + $1) }
      let total = boundaries.last!
      for i in boundaries.indices {
        #expect(map.units(i) == boundaries[i])
        #expect(map.revealedLength(i) == (boundaries[i] == total ? nil : boundaries[i]))
      }
      for unit in 0...total {
        #expect(map.characters(inUnits: unit) == boundaries.lastIndex(where: { $0 <= unit }))
      }
      #expect(map.units(Int.min) == 0)
      #expect(map.units(Int.max) == total)
      #expect(map.characters(inUnits: Int.max) == advances.count)
      #expect(map.revealedLength(Int.max) == nil)
    }
  }

  @Test func paragraphStartsCountRenderedUnits() {
    var alt = AttributedString("hidden\nnew line")
    alt.textual.attachment = AnyAttachment(Placeholder())
    let text = AttributedString("😀\r\n") + alt + AttributedString("x\u{2028}y\u{2029}z\n")
    #expect(TextFragmentCharacters(text).paragraphStarts == [4, 9, 11])
  }

  @Test func emptyAndPlainFragments() {
    for text in ["", "plain中文", "👍🏽👍🏽", "אבג English"] {
      let map = TextFragmentCharacters(AttributedString(text))
      for i in 0...text.count {
        let units = text.prefix(i).utf16.count
        #expect(map.units(i) == units)
        #expect(map.characters(inUnits: units) == i)
      }
      #expect(map.revealedLength(text.count) == nil)
    }
  }
}
