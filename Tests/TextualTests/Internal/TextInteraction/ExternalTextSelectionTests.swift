#if TEXTUAL_ENABLE_TEXT_SELECTION
  import SwiftUI
  import Testing

  @testable import Textual

  /// A fixture layout with its fragment's place in the content, shown as far as `revealed` code units as
  /// LiveTextLayout shows a revealed fragment, moved down by `shift`.
  struct FragmentTextLayout: TextLayout {
    let base: any TextLayout
    let fragment: TextFragmentAttribute?
    var revealed: Int?
    var shift: CGFloat = 0

    var attributedString: NSAttributedString {
      guard let revealed else { return base.attributedString }
      return base.attributedString.attributedSubstring(
        from: NSRange(location: 0, length: min(revealed, base.attributedString.length))
      )
    }
    var origin: CGPoint { CGPoint(x: base.origin.x, y: base.origin.y + shift) }
    var bounds: CGRect { base.bounds }
    var lines: [any TextLine] {
      guard let revealed else { return base.lines }
      return base.lines.prefix { line in
        line.runs.first?.slices.first.map { $0.characterRange.lowerBound < revealed } ?? false
      }.map { RevealedTextLine(base: $0, revealed: revealed) }
    }
  }

  struct FragmentTextLayoutCollection: TextLayoutCollection {
    let layouts: [any TextLayout]

    func isEqual(to other: any TextLayoutCollection) -> Bool { false }
    func needsPositionReconciliation(with other: any TextLayoutCollection) -> Bool { false }
    func index(of layout: Text.Layout) -> Int? { nil }

    /// "two-paragraphs-bidi": its first paragraph (51 characters) at 0, its second (51) at 54, as if three
    /// characters that no fragment draws came between them; the second shown as far as `revealed`.
    static func twoParagraphs(revealed: Int? = nil) throws -> Self {
      let fixture = try TextSelectionModel.fixtureLayoutCollection(named: "two-paragraphs-bidi")
      return Self(
        layouts: zip(fixture.layouts, [0, 54]).enumerated().map { index, pair in
          let (layout, offset) = pair
          return FragmentTextLayout(
            base: layout,
            fragment: TextFragmentAttribute(
              offset: offset,
              characters: TextFragmentCharacters(AttributedString(layout.attributedString.string))
            ),
            revealed: index == 1 ? revealed : nil
          )
        }
      )
    }

    /// "two-paragraphs-bidi"'s `index`th paragraph alone, at `offset` in the content, moved down by `shift`.
    static func paragraph(_ index: Int, at offset: Int, shift: CGFloat = 0) throws -> Self {
      let layout = try TextSelectionModel.fixtureLayoutCollection(named: "two-paragraphs-bidi")
        .layouts[index]
      return Self(layouts: [
        FragmentTextLayout(
          base: layout,
          fragment: TextFragmentAttribute(
            offset: offset,
            characters: TextFragmentCharacters(AttributedString(layout.attributedString.string))
          ),
          shift: shift
        )
      ])
    }
  }

  struct ExternalTextSelectionTests {
    @Test
    func itTakesEffectOnlyWhereTextSelectionIsEnabled() {
      var environment = EnvironmentValues()
      environment.externalTextSelection = ExternalTextSelection(
        range: 0..<10,
        selectedText: { "selected" },
        onEvent: { _ in }
      )

      // Exporting a conversation turns selection off: no highlight, no dimmed attachment, no interaction.
      environment.textSelection = DisabledTextSelectability.self
      #expect(environment.activeExternalTextSelection == nil)

      environment.textSelection = EnabledTextSelectability.self
      #expect(environment.activeExternalTextSelection?.range == 0..<10)
    }

    private struct Placeholder: Textual.Attachment {
      var description: String { "" }
      var body: some View { Color.clear }
      func sizeThatFits(_: ProposedViewSize, in _: TextEnvironmentValues) -> CGSize { .zero }
    }

    @Test
    func charactersCountWholeCharactersOfCodeUnits() {
      let characters = TextFragmentCharacters(AttributedString("a😀b"))

      #expect(characters.units(2) == 3)
      #expect(characters.characters(inUnits: 3) == 2)
      // Half of the emoji's surrogate pair is not a character yet.
      #expect(characters.characters(inUnits: 2) == 1)
      #expect(characters.characters(inUnits: 4) == 3)
    }

    @Test
    func anAttachmentIsOneCodeUnitForAllItsCharacters() throws {
      var content = AttributedString("ab") + AttributedString("alt") + AttributedString("c")
      let alt = try #require(content.range(of: "alt"))
      content[alt].textual.attachment = AnyAttachment(Placeholder())
      let characters = TextFragmentCharacters(content)

      #expect(characters.units(5) == 3)
      #expect(characters.characters(inUnits: 2) == 2)
      #expect(characters.characters(inUnits: 3) == 5)
      #expect(characters.characters(inUnits: 4) == 6)
    }

    @Test
    func positionsCountTheirFragmentsContentCharacters() throws {
      let collection = try FragmentTextLayoutCollection.twoParagraphs()

      #expect(collection.contentOffset(at: collection.startPosition) == 0)
      #expect(
        collection.contentOffset(
          at: TextPosition(indexPath: .init(layout: 1), affinity: .downstream)) == 54
      )
    }

    @Test
    func aPointInTheTextIsItsClosestPosition() throws {
      let collection = try FragmentTextLayoutCollection.twoParagraphs()
      // In "This is a" and in "Another", where code units and characters agree.
      let first = CGPoint(x: 36, y: 25)
      let second = CGPoint(x: 36, y: 80)
      let firstPosition = try #require(collection.closestPosition(to: first))
      let secondPosition = try #require(collection.closestPosition(to: second))

      #expect(
        collection.contentOffset(closestTo: first)
          == collection.localCharacterIndex(at: firstPosition))
      #expect(secondPosition.indexPath.layout == 1)
      #expect(
        collection.contentOffset(closestTo: second) == 54
          + collection.localCharacterIndex(at: secondPosition)
      )
    }

    @Test
    func aPointAboveOrBelowTheTextIsItsStartOrEnd() throws {
      let collection = try FragmentTextLayoutCollection.twoParagraphs()

      #expect(collection.contentOffset(closestTo: CGPoint(x: 300, y: -40)) == 0)
      #expect(collection.contentOffset(closestTo: CGPoint(x: 0, y: 500)) == 54 + 51)
    }

    @Test
    func contentRangesComeBackFromTheirPositions() throws {
      let collection = try FragmentTextLayoutCollection.twoParagraphs()

      for range in [5..<12, 0..<4, 10..<61, 54..<55, 20..<58] {
        let textRange = try #require(collection.textRange(forContent: range))
        #expect(collection.contentRange(for: textRange) == range)
      }
    }

    @Test
    func contentRangesAreCutToWhatIsLaidOut() throws {
      let collection = try FragmentTextLayoutCollection.twoParagraphs()

      // Between the paragraphs nothing is drawn; before the text or after it neither.
      #expect(collection.textRange(forContent: 52..<54) == nil)
      #expect(collection.textRange(forContent: 105..<200) == nil)
      #expect(collection.textRange(forContent: 3..<3) == nil)
      #expect(
        collection.textRange(forContent: 52..<57).flatMap(collection.contentRange(for:)) == 54..<57)
      #expect(
        collection.textRange(forContent: -5..<3).flatMap(collection.contentRange(for:)) == 0..<3)
    }

    @Test
    func revealedTextCutsRangesAndPoints() throws {
      // The second paragraph shows "Another".
      let collection = try FragmentTextLayoutCollection.twoParagraphs(revealed: 7)

      #expect(
        collection.textRange(forContent: 0..<200).flatMap(collection.contentRange(for:)) == 0..<61)
      #expect(collection.textRange(forContent: 62..<70) == nil)
      #expect(collection.contentOffset(closestTo: CGPoint(x: 0, y: 500)) == 61)
      // Its second line does not show: a point on it finds what does.
      let hidden = try #require(collection.contentOffset(closestTo: CGPoint(x: 100, y: 100)))
      #expect(hidden <= 61)
    }

    @Test
    func anOffsetHasAPositionWhereItShows() throws {
      // The second paragraph shows "Another".
      let collection = try FragmentTextLayoutCollection.twoParagraphs(revealed: 7)

      for offset in [0, 3, 51, 54, 58, 61] {
        #expect(
          collection.position(forContent: offset).flatMap(collection.contentOffset(at:)) == offset)
      }
      // Between the paragraphs, past what shows, before the text: none.
      #expect(collection.position(forContent: 52) == nil)
      #expect(collection.position(forContent: 62) == nil)
      #expect(collection.position(forContent: -1) == nil)
      // A word cut where the text stops showing: "Another" of "Another paragraph".
      #expect(
        collection.textRange(forContent: 54..<64).flatMap(collection.contentRange(for:)) == 54..<61)
    }
  }
#endif

#if TEXTUAL_ENABLE_TEXT_SELECTION && os(macOS)
  import AppKit

  @MainActor
  struct ExternalTextSelectionViewTests {
    private final class Calls {
      var events: [ExternalTextSelectionEvent] = []
      var openedURLs: [URL] = []
      var plainTextTaps = 0
    }

    // Points in the "two-paragraphs-bidi" fixture: the link, "This is a", "Another".
    private let linkPoint = CGPoint(x: 276, y: 25)
    private let plainTextPoint = CGPoint(x: 36, y: 25)
    private let secondParagraphPoint = CGPoint(x: 36, y: 80)

    private let window = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 320, height: 200),
      styleMask: [],
      backing: .buffered,
      defer: true
    )

    private func makeView(
      calls: Calls,
      range: Range<Int>? = nil,
      selectedText: String? = "selected",
      probe: ExternalTextSelectionProbe? = nil
    ) throws -> NSTextInteractionView {
      let view = NSTextInteractionView(
        model: TextSelectionModel(
          layoutCollection: try FragmentTextLayoutCollection.twoParagraphs()),
        exclusionRects: [],
        openURL: OpenURLAction { url in
          calls.openedURLs.append(url)
          return .handled
        },
        plainTextTapAction: { calls.plainTextTaps += 1 }
      )
      view.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
      window.contentView = view
      view.external = ExternalTextSelection(
        range: range,
        probe: probe,
        selectedText: { selectedText },
        onEvent: { calls.events.append($0) }
      )
      return view
    }

    private func send(
      _ type: NSEvent.EventType,
      at point: CGPoint,
      to view: NSTextInteractionView,
      clickCount: Int = 1
    ) throws {
      let event = try #require(
        NSEvent.mouseEvent(
          with: type,
          location: view.convert(point, to: nil),
          modifierFlags: [],
          timestamp: 0,
          windowNumber: window.windowNumber,
          context: nil,
          eventNumber: 0,
          clickCount: clickCount,
          pressure: 1
        )
      )
      switch type {
      case .leftMouseDown: view.mouseDown(with: event)
      case .leftMouseDragged: view.mouseDragged(with: event)
      default: view.mouseUp(with: event)
      }
    }

    @Test
    func aDragGoesToTheHolderAndSelectsNothingHere() throws {
      let calls = Calls()
      let view = try makeView(calls: calls)

      try send(.leftMouseDown, at: plainTextPoint, to: view)
      try send(.leftMouseDragged, at: secondParagraphPoint, to: view)
      try send(.leftMouseUp, at: secondParagraphPoint, to: view)

      #expect(calls.events.map(\.phase) == [.down, .dragged, .up])
      #expect(calls.events[0].offset == view.model.contentOffset(closestTo: plainTextPoint))
      #expect(calls.events[1].offset == view.model.contentOffset(closestTo: secondParagraphPoint))
      #expect((calls.events[1].offset ?? 0) >= 54)
      #expect(calls.events[0].locationInWindow == view.convert(plainTextPoint, to: nil))
      #expect(view.model.selectedRange == nil)
      #expect(calls.plainTextTaps == 0)
    }

    @Test
    func aLinkPressedOpensAsItLiftsUnlessItDrags() throws {
      let calls = Calls()
      let view = try makeView(calls: calls)
      let url = URL(string: "https://example.com")

      try send(.leftMouseDown, at: linkPoint, to: view)
      #expect(calls.events.last?.link == url)
      #expect(calls.openedURLs.isEmpty)
      try send(.leftMouseUp, at: linkPoint, to: view)
      #expect(calls.openedURLs == [url])

      try send(.leftMouseDown, at: linkPoint, to: view)
      try send(.leftMouseDragged, at: plainTextPoint, to: view)
      try send(.leftMouseUp, at: plainTextPoint, to: view)
      #expect(calls.openedURLs == [url])
      #expect(calls.plainTextTaps == 0)
    }

    @Test
    func aPlainClickTapsOnlyWhereNothingIsHighlighted() throws {
      let calls = Calls()
      let view = try makeView(calls: calls)
      try send(.leftMouseDown, at: plainTextPoint, to: view)
      try send(.leftMouseUp, at: plainTextPoint, to: view)
      #expect(calls.plainTextTaps == 1)

      let highlighted = Calls()
      let other = try makeView(calls: highlighted, range: 0..<5)
      try send(.leftMouseDown, at: plainTextPoint, to: other)
      try send(.leftMouseUp, at: plainTextPoint, to: other)
      #expect(highlighted.plainTextTaps == 0)
    }

    @Test
    func doubleAndTripleClicksCarryTheWordAndTheBlock() throws {
      let calls = Calls()
      let view = try makeView(calls: calls)
      let position = try #require(view.model.closestPosition(to: plainTextPoint))

      try send(.leftMouseDown, at: plainTextPoint, to: view, clickCount: 2)
      try send(.leftMouseDown, at: plainTextPoint, to: view, clickCount: 3)

      let word = try #require(
        view.model.wordRange(for: position).flatMap(view.model.contentRange(for:)))
      #expect(!word.isEmpty)
      #expect(calls.events[0].clickCount == 2)
      #expect(calls.events[0].range == word)
      #expect(calls.events[1].clickCount == 3)
      #expect(
        calls.events[1].range
          == view.model.blockRange(for: position).flatMap(view.model.contentRange(for:)))
      #expect(calls.events[1].range?.lowerBound == 0)
      #expect(view.model.selectedRange == nil)
    }

    @Test
    func itClearsItsOwnSelectionAndLeavesSelectionCommandsToTheHolder() throws {
      let view = NSTextInteractionView(
        model: TextSelectionModel(
          layoutCollection: try FragmentTextLayoutCollection.twoParagraphs()),
        exclusionRects: [],
        openURL: OpenURLAction { _ in .handled }
      )
      view.model.selectedRange = TextRange(
        start: view.model.startPosition, end: view.model.endPosition)
      #expect(view.responds(to: #selector(NSResponder.selectAll(_:))))

      view.external = ExternalTextSelection(range: nil, selectedText: { nil }, onEvent: { _ in })

      #expect(view.model.selectedRange == nil)
      #expect(!view.responds(to: #selector(NSResponder.selectAll(_:))))
      #expect(!view.responds(to: #selector(NSResponder.moveRightAndModifySelection(_:))))

      view.external = nil
      #expect(view.responds(to: #selector(NSResponder.selectAll(_:))))
      #expect(view.responds(to: #selector(NSResponder.moveRightAndModifySelection(_:))))
    }

    @Test
    func copyIsEnabledByTheHoldersText() throws {
      let copy = NSMenuItem(title: "Copy", action: NSSelectorFromString("copy:"), keyEquivalent: "")

      #expect(
        try makeView(calls: Calls(), selectedText: "selected").validateUserInterfaceItem(copy))
      #expect(try !makeView(calls: Calls(), selectedText: nil).validateUserInterfaceItem(copy))
      #expect(try !makeView(calls: Calls(), selectedText: "").validateUserInterfaceItem(copy))
    }

    @Test
    func aPointOverACodeBlockIsTheCodeBlocks() throws {
      // Prose, a code block that scrolls on its own over 70...160, prose: the prose's view excludes the code block.
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 320, height: 300),
        styleMask: [],
        backing: .buffered,
        defer: true
      )
      let probe = ExternalTextSelectionProbe()
      let selection = ExternalTextSelection(
        range: nil, probe: probe, selectedText: { nil }, onEvent: { _ in })
      let codeBlock = CGRect(x: 0, y: 70, width: 320, height: 90)
      let prose = NSTextInteractionView(
        model: TextSelectionModel(
          layoutCollection: FragmentTextLayoutCollection(
            layouts: try FragmentTextLayoutCollection.paragraph(0, at: 0).layouts
              + FragmentTextLayoutCollection.paragraph(1, at: 200, shift: 100).layouts
          )
        ),
        exclusionRects: [codeBlock],
        openURL: OpenURLAction { _ in .handled }
      )
      prose.frame = CGRect(x: 0, y: 0, width: 320, height: 300)
      window.contentView = prose
      let code = NSTextInteractionView(
        model: TextSelectionModel(
          layoutCollection: try FragmentTextLayoutCollection.paragraph(0, at: 100)),
        exclusionRects: [],
        openURL: OpenURLAction { _ in .handled }
      )
      code.frame = codeBlock
      prose.addSubview(code)
      prose.external = selection
      code.external = selection

      let point = CGPoint(x: 36, y: 95)
      let expected = try #require(code.model.contentOffset(closestTo: CGPoint(x: 36, y: 25)))
      #expect((100...151).contains(expected))
      #expect(probe.offset(closestTo: prose.convert(point, to: nil)) == expected)
      // Below the code block's text, nearer the prose's next paragraph, still inside the code block: its end.
      #expect(probe.offset(closestTo: prose.convert(CGPoint(x: 36, y: 155), to: nil)) == 151)
      // Over the prose below it, the prose answers.
      #expect(
        probe.offset(closestTo: prose.convert(CGPoint(x: 36, y: 180), to: nil)).map { $0 >= 200 }
          == true)
    }

    @Test
    func aPointBesideAShortCodeBlocksLinesIsTheShortCodeBlocks() throws {
      // A short code block over 70...150, its lines at its top; right below it, over 150...230, a code block whose
      // lines start at its top edge. A point at the short one's lower right is nearer the other's lines.
      let window = NSWindow(
        contentRect: CGRect(x: 0, y: 0, width: 320, height: 300),
        styleMask: [],
        backing: .buffered,
        defer: true
      )
      let probe = ExternalTextSelectionProbe()
      let selection = ExternalTextSelection(
        range: nil, probe: probe, selectedText: { nil }, onEvent: { _ in })
      let shortBlock = CGRect(x: 0, y: 70, width: 320, height: 80)
      let longBlock = CGRect(x: 0, y: 150, width: 320, height: 80)
      let prose = NSTextInteractionView(
        model: TextSelectionModel(
          layoutCollection: try FragmentTextLayoutCollection.paragraph(0, at: 0)),
        exclusionRects: [shortBlock, longBlock],
        openURL: OpenURLAction { _ in .handled }
      )
      prose.frame = CGRect(x: 0, y: 0, width: 320, height: 300)
      window.contentView = prose
      let short = NSTextInteractionView(
        model: TextSelectionModel(
          layoutCollection: try FragmentTextLayoutCollection.paragraph(0, at: 100)),
        exclusionRects: [],
        openURL: OpenURLAction { _ in .handled }
      )
      short.frame = shortBlock
      let long = NSTextInteractionView(
        model: TextSelectionModel(
          layoutCollection: try FragmentTextLayoutCollection.paragraph(0, at: 300, shift: -16)),
        exclusionRects: [],
        openURL: OpenURLAction { _ in .handled }
      )
      long.frame = longBlock
      for view in [prose, short, long] {
        if view !== prose { prose.addSubview(view) }
        view.external = selection
      }

      // Right of its first line, at that line's end; below its lines, at their end.
      #expect(
        probe.offset(closestTo: prose.convert(CGPoint(x: 310, y: 95), to: nil))
          == short.model.contentOffset(closestTo: CGPoint(x: 310, y: 25))
      )
      #expect(probe.offset(closestTo: prose.convert(CGPoint(x: 310, y: 145), to: nil)) == 151)
      #expect(
        probe.offset(closestTo: prose.convert(CGPoint(x: 310, y: 155), to: nil)).map { $0 >= 300 }
          == true)
    }

    @Test
    func aProbeLeftBehindFindsNothing() throws {
      let probe = ExternalTextSelectionProbe()
      let view = try makeView(calls: Calls(), probe: probe)
      let point = view.convert(plainTextPoint, to: nil)
      #expect(probe.offset(closestTo: point) != nil)

      view.external = nil
      #expect(probe.offset(closestTo: point) == nil)
      #expect(probe.frameInWindow == nil)

      let other = ExternalTextSelectionProbe()
      view.external = ExternalTextSelection(
        range: nil, probe: other, selectedText: { nil }, onEvent: { _ in })
      #expect(probe.offset(closestTo: point) == nil)
      #expect(other.offset(closestTo: point) == view.model.contentOffset(closestTo: plainTextPoint))
    }

    @Test
    func theProbeFindsOffsetsFromAnywhereInTheWindow() throws {
      let probe = ExternalTextSelectionProbe()
      let view = try makeView(calls: Calls(), probe: probe)

      #expect(
        probe.offset(closestTo: view.convert(secondParagraphPoint, to: nil))
          == view.model.contentOffset(closestTo: secondParagraphPoint)
      )
      #expect(probe.offset(closestTo: view.convert(CGPoint(x: 10, y: 190), to: nil)) == 105)
      #expect(probe.frameInWindow == view.convert(view.model.textFrame, to: nil))
    }
  }
#endif
