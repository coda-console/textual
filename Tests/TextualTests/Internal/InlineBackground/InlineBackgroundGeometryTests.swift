import SwiftUI
import Testing

@testable import Textual

struct InlineBackgroundGeometryTests {
  private let gray = Color(red: 0.2, green: 0.2, blue: 0.2)
  private let yellow = Color.yellow

  /// A tagged run of one-character slices, 10 wide, whose characters start at `first`.
  private func run(
    x: CGFloat, y: CGFloat = 4, height: CGFloat = 12, count: Int, first: Int, color: Color? = nil
  ) -> InlineBackgroundRun<Int> {
    let slices = (0..<count).map {
      InlineBackgroundRun.Slice(
        rect: CGRect(x: x + CGFloat($0) * 10, y: y, width: 10, height: height),
        characterIndices: [first + $0]
      )
    }
    return InlineBackgroundRun(
      color: color ?? gray, rect: CGRect(x: x, y: y, width: CGFloat(count) * 10, height: height),
      slices: slices)
  }

  private func rect(
    _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ color: Color? = nil
  )
    -> InlineBackgroundRect
  {
    InlineBackgroundRect(
      rect: CGRect(x: x, y: y, width: width, height: height), color: color ?? gray)
  }

  // MARK: Reveal

  @Test func nothingRevealedDrawsNothing() {
    let runs = [run(x: 20, count: 3, first: 5)]

    #expect(InlineBackground.visibleRects(runs: runs, revealEnd: 5).isEmpty)
  }

  @Test func everythingRevealedDrawsTheRun() {
    let runs = [run(x: 20, count: 3, first: 5)]

    #expect(InlineBackground.visibleRects(runs: runs, revealEnd: nil) == [rect(20, 4, 30, 12)])
    // The slices of a run that shows to its end join into the run.
    #expect(
      InlineBackground.merged(InlineBackground.visibleRects(runs: runs, revealEnd: 8)) == [
        rect(20, 4, 30, 12)
      ])
  }

  @Test func aRevealInsideARunDrawsOnlyWhatShows() {
    let runs = [run(x: 20, count: 3, first: 5)]

    #expect(
      InlineBackground.visibleRects(runs: runs, revealEnd: 7) == [
        rect(20, 4, 10, 12), rect(30, 4, 10, 12),
      ])
  }

  @Test func aLigatureShowsWithItsFirstCharacter() {
    // "fi" is one slice of characters 5 and 6.
    let ligature = InlineBackgroundRun<Int>(
      color: gray,
      rect: CGRect(x: 0, y: 4, width: 20, height: 12),
      slices: [
        .init(rect: CGRect(x: 0, y: 4, width: 10, height: 12), characterIndices: [4]),
        .init(rect: CGRect(x: 10, y: 4, width: 10, height: 12), characterIndices: [5, 6]),
      ]
    )

    #expect(InlineBackground.visibleRects(runs: [ligature], revealEnd: 6).count == 2)
    #expect(InlineBackground.visibleRects(runs: [ligature], revealEnd: 5).count == 1)
  }

  @Test func aWrappedRunDrawsOneRectPerLine() {
    let runs = [run(x: 80, y: 4, count: 2, first: 5), run(x: 0, y: 24, count: 3, first: 7)]

    #expect(
      InlineBackground.visibleRects(runs: runs, revealEnd: nil) == [
        rect(80, 4, 20, 12), rect(0, 24, 30, 12),
      ]
    )
    #expect(
      InlineBackground.merged(InlineBackground.visibleRects(runs: runs, revealEnd: nil)).count == 2)
  }

  // MARK: Merging

  @Test func neighboursOfOneColorAndHeightBecomeOne() {
    let merged = InlineBackground.merged([
      rect(0, 4, 10, 12), rect(10, 4, 10, 12), rect(20, 4, 5, 12),
    ])

    #expect(merged == [rect(0, 4, 25, 12)])
  }

  @Test func overlappingRectsBecomeOne() {
    #expect(
      InlineBackground.merged([rect(0, 4, 12, 12), rect(10, 4, 10, 12)]) == [rect(0, 4, 20, 12)])
  }

  @Test func rectsAreMergedWhateverTheirOrder() {
    #expect(
      InlineBackground.merged([rect(10, 4, 10, 12), rect(0, 4, 10, 12)]) == [rect(0, 4, 20, 12)])
  }

  @Test func differentColorsAreNotMerged() {
    #expect(InlineBackground.merged([rect(0, 4, 10, 12), rect(10, 4, 10, 12, yellow)]).count == 2)
  }

  @Test func differentHeightsAreNotMerged() {
    #expect(InlineBackground.merged([rect(0, 4, 10, 12), rect(10, 4, 10, 14)]).count == 2)
    #expect(InlineBackground.merged([rect(0, 4, 10, 12), rect(10, 6, 10, 12)]).count == 2)
  }

  @Test func otherLinesAreNotMerged() {
    #expect(InlineBackground.merged([rect(0, 4, 10, 12), rect(10, 24, 10, 12)]).count == 2)
  }

  @Test func aVisualGapIsNotMerged() {
    // The gap a right-to-left word leaves between two left-to-right runs.
    #expect(InlineBackground.merged([rect(0, 4, 10, 12), rect(40, 4, 10, 12)]).count == 2)
  }

  @Test func aSmallGapIsNotMerged() {
    #expect(InlineBackground.merged([rect(0, 4, 10, 12), rect(10.25, 4, 10, 12)]).count == 2)
  }

  @Test func aTinyFloatingPointSeamIsMerged() {
    #expect(
      InlineBackground.merged([rect(0, 4, 10, 12), rect(10.0001, 4.0001, 10, 11.9999)]).count == 1)
  }

  // MARK: Selection

  @Test func nothingSelectedLeavesTheRects() {
    #expect(
      InlineBackground.subtracting([rect(10, 4, 30, 12)], covering: []) == [rect(10, 4, 30, 12)])
  }

  @Test func aSelectionAwayFromTheRectLeavesIt() {
    let covering = [CGRect(x: 100, y: 0, width: 20, height: 20)]

    #expect(
      InlineBackground.subtracting([rect(10, 4, 30, 12)], covering: covering) == [
        rect(10, 4, 30, 12)
      ])
    // Touching only at an edge covers nothing.
    let touching = [CGRect(x: 40, y: 0, width: 20, height: 20)]
    #expect(
      InlineBackground.subtracting([rect(10, 4, 30, 12)], covering: touching) == [
        rect(10, 4, 30, 12)
      ])
  }

  @Test func aSelectionOverTheWholeRectLeavesNothing() {
    let covering = [CGRect(x: 0, y: 0, width: 100, height: 20)]

    #expect(InlineBackground.subtracting([rect(10, 4, 30, 12)], covering: covering).isEmpty)
  }

  @Test func aSelectionOverTheLeftHalfLeavesTheRight() {
    let covering = [CGRect(x: 0, y: 0, width: 25, height: 20)]

    #expect(
      InlineBackground.subtracting([rect(10, 4, 30, 12)], covering: covering) == [
        rect(25, 4, 15, 12)
      ])
  }

  @Test func aSelectionOverTheRightHalfLeavesTheLeft() {
    let covering = [CGRect(x: 25, y: 0, width: 50, height: 20)]

    #expect(
      InlineBackground.subtracting([rect(10, 4, 30, 12)], covering: covering) == [
        rect(10, 4, 15, 12)
      ])
  }

  @Test func aSelectionInTheMiddleLeavesBothSides() {
    let covering = [CGRect(x: 20, y: 0, width: 10, height: 20)]
    let left = rect(10, 4, 10, 12)
    let right = rect(30, 4, 10, 12)

    let result = InlineBackground.subtracting([rect(10, 4, 30, 12)], covering: covering)

    #expect(result.sorted { $0.rect.minX < $1.rect.minX } == [left, right])
  }

  @Test func aSelectionThatCoversOnlyPartOfTheHeightLeavesTheRest() {
    let covering = [CGRect(x: 0, y: 0, width: 100, height: 10)]

    #expect(
      InlineBackground.subtracting([rect(10, 4, 30, 12)], covering: covering) == [
        rect(10, 10, 30, 6)
      ])
  }

  @Test func severalSelectionRectsAreAllLeftOut() {
    let covering = [
      CGRect(x: 0, y: 0, width: 15, height: 20), CGRect(x: 35, y: 0, width: 15, height: 20),
    ]

    #expect(
      InlineBackground.subtracting([rect(10, 4, 30, 12)], covering: covering) == [
        rect(15, 4, 20, 12)
      ])
  }

  @Test func mergingComesBeforeSubtracting() {
    // Two touching translucent runs make one rect, so the selection cuts one rect, not two with a seam.
    let merged = InlineBackground.merged([rect(10, 4, 10, 12), rect(20, 4, 10, 12)])
    let covering = [CGRect(x: 0, y: 0, width: 25, height: 20)]

    #expect(InlineBackground.subtracting(merged, covering: covering) == [rect(25, 4, 5, 12)])
  }
}
