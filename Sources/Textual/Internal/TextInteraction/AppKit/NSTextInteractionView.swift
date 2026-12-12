#if TEXTUAL_ENABLE_TEXT_SELECTION && canImport(AppKit) && !targetEnvironment(macCatalyst)
  import SwiftUI
  import Synchronization

  // MARK: - Overview
  //
  // `NSTextInteractionView` implements selection and link interaction on macOS.
  //
  // The view sits in an overlay above one or more rendered `Text` fragments. It uses
  // `TextSelectionModel` for hit testing and range manipulation, and it respects `exclusionRects`
  // so embedded scrollable regions continue to receive input events. Link taps are forwarded to
  // `openURL`.
  //
  // With an external selection (`textual.externalSelection`) the view changes no selection of its own: it sends
  // mouse presses, drags and lifts to the holder, copies, shares and performs actions with the holder's text, and
  // leaves select all and the keyboard's selection commands to the next responder.

  final class NSTextInteractionView: NSView {
    var model: TextSelectionModel
    var exclusionRects: [CGRect]
    var openURL: OpenURLAction
    var actions: [TextSelectionAction]
    var plainTextTapAction: (() -> Void)?
    // AppKit can query responds(to:) outside the main actor. Only expose
    // whether the holder owns the selection commands across that boundary.
    private nonisolated let hasExternalSelection = Atomic<Bool>(false)
    var external: ExternalTextSelection? {
      didSet {
        hasExternalSelection.store(external != nil, ordering: .relaxed)
        guard let external else { return }
        external.probe?.register(self)
        if model.selectedRange != nil {
          model.selectedRange = nil
        }
      }
    }

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private var dragStart: TextPosition?
    private var selectionAnchor: TextPosition?
    private var isPlainTextClick = false
    private var pendingURL: URL?
    private var pressCount = 1
    private var menuLocation = CGPoint.zero

    init(
      model: TextSelectionModel,
      exclusionRects: [CGRect],
      openURL: OpenURLAction,
      actions: [TextSelectionAction] = [],
      plainTextTapAction: (() -> Void)? = nil
    ) {
      self.model = model
      self.exclusionRects = exclusionRects
      self.openURL = openURL
      self.actions = actions
      self.plainTextTapAction = plainTextTapAction

      super.init(frame: .zero)
      self.wantsLayer = false
      // This empty interaction overlay draws nothing outside its own bounds.
      // Since macOS 14, an unclipped NSView's visibleRect can extend into sibling
      // regions; inVisibleRect must not track the rest of the window.
      self.clipsToBounds = true
      // Participate in AppKit's cursor arbitration. A SwiftUI hover callback
      // runs independently and its cursor can be overwritten later in the event.
      addTrackingArea(
        NSTrackingArea(
          rect: .zero,
          options: [.activeInKeyWindow, .inVisibleRect, .cursorUpdate, .mouseMoved],
          owner: self,
          userInfo: nil
        ))
    }

    required init?(coder: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
      let localPoint = convert(point, from: superview)
      let isExcluded = exclusionRects.contains {
        $0.contains(localPoint)
      }

      if isExcluded {
        return nil
      } else {
        return super.hitTest(point)
      }
    }

    override func cursorUpdate(with event: NSEvent) {
      guard !isHiddenOrHasHiddenAncestor else { return }
      if !updateCursor(with: event) {
        super.cursorUpdate(with: event)
      }
    }

    override func mouseMoved(with event: NSEvent) {
      // Links and plain text share a tracking area, so update within it as well.
      // Never push/pop the process-wide cursor stack: retained or removed views
      // need not receive balanced hover-enter/exit callbacks.
      _ = updateCursor(with: event)
    }

    @discardableResult
    private func updateCursor(with event: NSEvent) -> Bool {
      let location = convert(event.locationInWindow, from: nil)
      guard window != nil, !isHiddenOrHasHiddenAncestor,
        bounds.contains(location), visibleRect.contains(location),
        !exclusionRects.contains(where: { $0.contains(location) })
      else { return false }
      let cursor = model.url(for: location) == nil ? NSCursor.iBeam : NSCursor.pointingHand
      cursor.set()
      return true
    }

    override func mouseDown(with event: NSEvent) {
      window?.makeFirstResponder(self)
      pendingURL = nil
      let location = convert(event.locationInWindow, from: nil)

      if let external {
        let url = event.clickCount == 1 ? model.url(for: location) : nil
        pendingURL = url
        isPlainTextClick = event.clickCount == 1 && url == nil && (external.range?.isEmpty ?? true)
        pressCount = event.clickCount
        external.onEvent(externalEvent(.down, event, at: location, link: url))
        return
      }

      switch event.clickCount {
      case 1:
        let resolution = TextTapResolution(
          url: model.url(for: location),
          hasActiveSelection: !(model.selectedRange?.isCollapsed ?? true)
        )
        switch resolution {
        case .openURL(let url):
          // Open on mouse-up so pressing on a link can still start a drag selection.
          pendingURL = url
        case .clearSelection:
          resetSelection()
        case .plainText:
          resetSelection()
          isPlainTextClick = true
        }
        dragStart = model.closestPosition(to: location)
      case 2:
        if let position = model.closestPosition(to: location) {
          model.selectedRange = model.wordRange(for: position)
        }
        dragStart = nil
      case 3:
        if let position = model.closestPosition(to: location) {
          model.selectedRange = model.blockRange(for: position)
        }
        dragStart = nil
      default:
        break
      }
    }

    override func mouseDragged(with event: NSEvent) {
      // A press that drags isn't a tap, even if it ends back where it started.
      isPlainTextClick = false
      pendingURL = nil
      if let external {
        external.onEvent(
          externalEvent(.dragged, event, at: convert(event.locationInWindow, from: nil)))
        autoscroll(with: event)
        return
      }
      guard let dragStart else {
        return
      }

      let location = convert(event.locationInWindow, from: nil)

      guard let currentPosition = model.closestPosition(to: location) else {
        return
      }

      model.selectedRange = TextRange(from: dragStart, to: currentPosition)
      autoscroll(with: event)
    }

    override func mouseUp(with event: NSEvent) {
      dragStart = nil
      external?.onEvent(externalEvent(.up, event, at: convert(event.locationInWindow, from: nil)))
      if let url = pendingURL {
        openURL(url)
      } else if isPlainTextClick {
        plainTextTapAction?()
      }
      pendingURL = nil
      isPlainTextClick = false
    }

    override func rightMouseDown(with event: NSEvent) {
      let location = convert(event.locationInWindow, from: nil)
      menuLocation = location
      if external == nil {
        updateSelectionForContextMenu(at: location)
      }

      NSMenu.popUpContextMenu(makeContextMenu(), with: event, for: self)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
      let location = convert(event.locationInWindow, from: nil)
      menuLocation = location
      if external == nil {
        updateSelectionForContextMenu(at: location)
      }

      return makeContextMenu()
    }

    override func selectAll(_ sender: Any?) {
      model.selectedRange = TextRange(start: model.startPosition, end: model.endPosition)
    }

    override func keyDown(with event: NSEvent) {
      interpretKeyEvents([event])
    }

    override func moveRightAndModifySelection(_ sender: Any?) {
      modifySelection { position, _ in
        model.position(from: position, offset: 1)
      }
    }

    override func moveLeftAndModifySelection(_ sender: Any?) {
      modifySelection { position, _ in
        model.position(from: position, offset: -1)
      }
    }

    override func moveUpAndModifySelection(_ sender: Any?) {
      modifySelection { position, anchor in
        model.positionAbove(position, anchor: anchor)
      }
    }

    override func moveDownAndModifySelection(_ sender: Any?) {
      modifySelection { position, anchor in
        model.positionBelow(position, anchor: anchor)
      }
    }

    override func moveWordRightAndModifySelection(_ sender: Any?) {
      modifySelection { position, _ in
        model.nextWord(from: position)
      }
    }

    override func moveWordLeftAndModifySelection(_ sender: Any?) {
      modifySelection { position, _ in
        model.previousWord(from: position)
      }
    }

    override func moveParagraphBackwardAndModifySelection(_ sender: Any?) {
      modifySelection { position, _ in
        model.blockStart(for: position)
      }
    }

    override func moveParagraphForwardAndModifySelection(_ sender: Any?) {
      modifySelection { position, _ in
        model.blockEnd(for: position)
      }
    }

    private func updateSelectionForContextMenu(at location: CGPoint) {
      guard let position = model.closestPosition(to: location) else {
        resetSelection()
        return
      }

      if let selectedRange = model.selectedRange, selectedRange.contains(position) {
        // do nothing
        return
      }

      model.selectedRange = model.wordRange(for: position)
    }

    private func makeContextMenu() -> NSMenu {
      let contextMenu = NSMenu()

      guard hasSelectedText else {
        return contextMenu
      }

      // Get the localized title for the share action
      let sharingPicker = NSSharingServicePicker(items: [])
      let shareActionTitle = sharingPicker.standardShareMenuItem.title

      // Get the localized title for the copy action
      let copyActionTitle =
        if let defaultMenu = NSTextView.defaultMenu,
          let copyAction = defaultMenu.items.first(where: { $0.action == #selector(copy(_:)) })
        {
          copyAction.title
        } else {
          NSLocalizedString("Copy", bundle: .main, comment: "")
        }

      for (index, action) in actions.enumerated() {
        let item = NSMenuItem(
          title: action.title,
          action: #selector(performAction(_:)),
          keyEquivalent: ""
        )
        item.tag = index
        item.image = action.systemImage.flatMap {
          NSImage(systemSymbolName: $0, accessibilityDescription: nil)
        }
        contextMenu.addItem(item)
      }
      if !actions.isEmpty {
        contextMenu.addItem(.separator())
      }

      contextMenu.addItem(
        .init(
          title: shareActionTitle,
          action: #selector(share(_:)),
          keyEquivalent: ""
        )
      )
      contextMenu.addItem(.separator())
      contextMenu.addItem(
        .init(
          title: copyActionTitle,
          action: #selector(copy(_:)),
          keyEquivalent: ""
        )
      )

      return contextMenu
    }

    @objc private func performAction(_ sender: NSMenuItem) {
      guard actions.indices.contains(sender.tag) else {
        return
      }
      if let external {
        guard let text = external.selectedText(), !text.isEmpty else { return }
        actions[sender.tag].perform(text)
        return
      }
      guard let selectedRange = model.selectedRange, !selectedRange.isCollapsed else {
        return
      }
      let text = Formatter(selection: model.attributedText(in: selectedRange)).plainText()
      actions[sender.tag].perform(text)
    }

    /// Whether copy, share and the actions have text: the external selection's, or this view's selection.
    private var hasSelectedText: Bool {
      if let external {
        return !(external.selectedText() ?? "").isEmpty
      }
      guard let selectedRange = model.selectedRange else { return false }
      return !selectedRange.isCollapsed
    }

    private func externalEvent(
      _ phase: ExternalTextSelectionEvent.Phase,
      _ event: NSEvent,
      at location: CGPoint,
      link: URL? = nil
    ) -> ExternalTextSelectionEvent {
      let position = pressCount > 1 ? model.closestPosition(to: location) : nil
      let unit =
        switch pressCount {
        case 2: position.flatMap(model.wordRange(for:))
        case 3: position.flatMap(model.blockRange(for:))
        default: TextRange?.none
        }
      return ExternalTextSelectionEvent(
        phase: phase,
        clickCount: pressCount,
        locationInWindow: event.locationInWindow,
        offset: model.contentOffset(closestTo: location),
        range: unit.flatMap(model.contentRange(for:)),
        link: link
      )
    }

    /// This view's offset closest to `locationInWindow`, and how far its visible lines are from it (squared); nil
    /// over a region that scrolls on its own (its own view answers there) or where none of its lines shows.
    func externalHit(at locationInWindow: CGPoint) -> (offset: Int, distance: CGFloat)? {
      let location = convert(locationInWindow, from: nil)
      guard !exclusionRects.contains(where: { $0.contains(location) }) else { return nil }
      let distances = model.textFrames.map { $0.intersection(visibleRect) }.filter { !$0.isNull }
        .map { frame in
          let dx = Swift.max(frame.minX - location.x, 0, location.x - frame.maxX)
          let dy = Swift.max(frame.minY - location.y, 0, location.y - frame.maxY)
          return dx * dx + dy * dy
        }
      guard let distance = distances.min(), let offset = model.contentOffset(closestTo: location)
      else { return nil }
      return (offset, distance)
    }

    /// The region scrolling on its own (its visible frame, in window coordinates) that `locationInWindow` falls in.
    func overflowRegion(containing locationInWindow: CGPoint) -> CGRect? {
      let location = convert(locationInWindow, from: nil)
      return exclusionRects.first { $0.contains(location) }.map { convert($0, to: nil) }
    }

    var visibleRectInWindow: CGRect {
      convert(visibleRect, to: nil)
    }

    var textFrameInWindow: CGRect? {
      let frame = model.textFrame
      return frame.isNull ? nil : convert(frame, to: nil)
    }

    private nonisolated static let selectionCommands: Set<Selector> = [
      #selector(selectAll(_:)),
      #selector(moveRightAndModifySelection(_:)),
      #selector(moveLeftAndModifySelection(_:)),
      #selector(moveUpAndModifySelection(_:)),
      #selector(moveDownAndModifySelection(_:)),
      #selector(moveWordRightAndModifySelection(_:)),
      #selector(moveWordLeftAndModifySelection(_:)),
      #selector(moveParagraphBackwardAndModifySelection(_:)),
      #selector(moveParagraphForwardAndModifySelection(_:)),
    ]

    override func responds(to aSelector: Selector!) -> Bool {
      if hasExternalSelection.load(ordering: .relaxed), Self.selectionCommands.contains(aSelector) {
        return false
      }
      return super.responds(to: aSelector)
    }

    private func modifySelection(
      _ transform: (_ position: TextPosition, _ anchor: TextPosition) -> TextPosition?
    ) {
      guard let selectedRange = model.selectedRange else {
        return
      }

      // set anchor on first move
      selectionAnchor = selectionAnchor ?? selectedRange.start

      guard let selectionAnchor else {
        return
      }

      // modify the non-anchor end of the selection
      let position =
        selectionAnchor == selectedRange.start
        ? selectedRange.end
        : selectedRange.start

      guard let newPosition = transform(position, selectionAnchor) else {
        return
      }
      model.selectedRange = TextRange(from: selectionAnchor, to: newPosition)

      // scroll to make the new position visible
      let caretRect = model.caretRect(for: newPosition)
      scrollToVisible(caretRect)
    }

    private func resetSelection() {
      model.selectedRange = nil
      selectionAnchor = nil
    }

    @objc private func share(_ sender: Any?) {
      if let external {
        guard let text = external.selectedText(), !text.isEmpty else { return }
        let rect =
          external.range.flatMap(model.textRange(forContent:))
          .flatMap { model.selectionRects(for: $0).last?.rect.integral }
          ?? CGRect(origin: menuLocation, size: .zero)
        NSSharingServicePicker(items: [text]).show(relativeTo: rect, of: self, preferredEdge: .maxY)
        return
      }
      guard let selectedRange = model.selectedRange else {
        return
      }

      let attributedText = model.attributedText(in: selectedRange)
      let transferableText = TransferableText(attributedString: attributedText)
      let itemProvider = NSItemProvider(object: transferableText)

      let sharingPicker = NSSharingServicePicker(items: [itemProvider])
      let rect =
        model.selectionRects(for: selectedRange)
        .last?.rect.integral ?? .zero

      sharingPicker.show(relativeTo: rect, of: self, preferredEdge: .maxY)
    }

    @objc private func copy(_ sender: Any?) {
      if let external {
        guard let text = external.selectedText(), !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return
      }
      guard let selectedRange = model.selectedRange else {
        return
      }

      let attributedText = model.attributedText(in: selectedRange)

      let pasteboard = NSPasteboard.general
      pasteboard.clearContents()

      let formatter = Formatter(selection: attributedText)
      pasteboard.setString(formatter.plainText(), forType: .string)
      pasteboard.setString(formatter.html(), forType: .html)
    }
  }

  extension NSTextInteractionView: NSUserInterfaceValidations {
    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
      switch item.action {
      case #selector(selectAll(_:)):
        return model.hasText
      case #selector(copy(_:)):
        return hasSelectedText
      case #selector(moveRightAndModifySelection(_:)),
        #selector(moveLeftAndModifySelection(_:)),
        #selector(moveUpAndModifySelection(_:)),
        #selector(moveDownAndModifySelection(_:)),
        #selector(moveWordRightAndModifySelection(_:)),
        #selector(moveWordLeftAndModifySelection(_:)),
        #selector(moveParagraphBackwardAndModifySelection(_:)),
        #selector(moveParagraphForwardAndModifySelection(_:)):
        return model.selectedRange != nil
      default:
        return true
      }
    }
  }
#endif
