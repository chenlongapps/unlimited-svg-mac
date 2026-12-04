import AppKit
import CoreImage
import SwiftUI

struct SVGSourcePanel: ViewModifier {
    nonisolated static let cornerRadius: CGFloat = 8

    var progress: CGFloat = 1
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale

    nonisolated static func shape(radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    func body(content: Content) -> some View {
        let shape = Self.shape(radius: Self.cornerRadius * progress)
        let surface = Color(nsColor: .windowBackgroundColor)
            .mix(with: Color(nsColor: .textBackgroundColor), by: 0.32)
        content
            .background {
                shape.fill(surface).opacity(progress)
            }
            .overlay {
                shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.24 : 0.06),
                                   lineWidth: 1 / displayScale)
                    .opacity(progress)
                    .allowsHitTesting(false)
            }
            .contentShape(.interaction, shape)
    }
}

struct SVGSourceView: NSViewRepresentable {
    let source: String
    let streaming: Bool
    let wrapLines: Bool
    let accessibilityTitle: String

    func makeNSView(context: Context) -> SVGSourceViewport { SVGSourceViewport() }

    func updateNSView(_ view: SVGSourceViewport, context: Context) {
        view.setCornerRadius(SVGSourcePanel.cornerRadius)
        view.scrollView.setWrapLines(wrapLines)
        view.scrollView.update(source: source, streaming: streaming)
        view.scrollView.textView.setAccessibilityLabel(accessibilityTitle)
    }
}

final class SVGSourceViewport: NSView {
    let scrollView: SVGSourceScrollView
    private let viewportMask = CAShapeLayer()
    private var cornerRadius: CGFloat = 0

    init(liveCode: Bool = false) {
        scrollView = SVGSourceScrollView(liveCode: liveCode)
        super.init(frame: .zero)
        clipsToBounds = true
        wantsLayer = true
        // Mask the gutter, document and scrollers together beneath the SwiftUI border.
        layer?.mask = viewportMask
        addSubview(scrollView)
        addSubview(scrollView.lineNumbers)
    }

    required init?(coder: NSCoder) { nil }

    func setCornerRadius(_ radius: CGFloat) {
        guard cornerRadius != radius else { return }
        cornerRadius = radius
        updateMask()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateMask()
        let gutterWidth = min(SourceLineNumbers.width, bounds.width)
        scrollView.frame = NSRect(x: gutterWidth, y: 0, width: bounds.width - gutterWidth, height: bounds.height)
        scrollView.lineNumbers.frame = NSRect(x: 0, y: 0, width: gutterWidth, height: bounds.height)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard scrollView.interactive, viewportMask.path?.contains(convert(point, from: superview)) == true else { return nil }
        return super.hitTest(point)
    }

    private func updateMask() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        viewportMask.frame = bounds
        viewportMask.path = SVGSourcePanel.shape(radius: cornerRadius)
            .path(in: CGRect(origin: .zero, size: bounds.size)).cgPath
        CATransaction.commit()
    }
}

final class SVGSourceScrollView: NSScrollView {
    let textView = NSTextView(usingTextLayoutManager: false)
    fileprivate lazy var lineNumbers = SourceLineNumbers(textView: textView)
    private var displayed = ""
    private var syntax = SVGSourceSyntax()
    private var wasStreaming = false
    private var pendingTail = false
    private let liveCode: Bool
    private(set) var interactive = true
    private var reduceMotion = false
    private var wrapsLines = false
    private var panelWidth: CGFloat?
    private var liveProgress: CGFloat = 1
    private var blurRadius: CGFloat = 0
    private var animatesTail = false

    init(liveCode: Bool = false) {
        self.liveCode = liveCode
        super.init(frame: .zero)
        borderType = .noBorder
        automaticallyAdjustsContentInsets = false
        drawsBackground = false
        clipsToBounds = true
        contentView.drawsBackground = false
        contentView.clipsToBounds = true
        hasVerticalScroller = true
        hasHorizontalScroller = true
        autohidesScrollers = true

        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.usesFindBar = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                                       height: CGFloat.greatestFiniteMagnitude)
        textView.font = SVGSourceSyntax.font
        textView.defaultParagraphStyle = SVGSourceSyntax.paragraphStyle
        textView.isHorizontallyResizable = true
        textView.isVerticallyResizable = true
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.layoutManager?.allowsNonContiguousLayout = true
        documentView = textView

        if liveCode { contentView.wantsLayer = true }
    }

    required init?(coder: NSCoder) { nil }

    func setWrapLines(_ wrapLines: Bool) {
        guard wrapsLines != wrapLines else { return }
        wrapsLines = wrapLines
        textView.isHorizontallyResizable = !wrapLines
        hasHorizontalScroller = !wrapLines
        if wrapLines { scroll(to: NSPoint(x: 0, y: contentView.bounds.minY)) }
        needsLayout = true
    }

    func configureLive(panelWidth: CGFloat, progress: CGFloat, interactive: Bool, blur: CGFloat, reduceMotion: Bool) {
        liveProgress = progress
        self.reduceMotion = reduceMotion
        if self.interactive != interactive {
            self.interactive = interactive
            if !interactive, window?.firstResponder === textView { window?.makeFirstResponder(nil) }
            textView.isSelectable = interactive
            setAccessibilityHidden(!interactive)
        }
        if lineNumbers.alphaValue == 0, progress > 0 { lineNumbers.needsDisplay = true }
        lineNumbers.alphaValue = progress

        if self.panelWidth != panelWidth {
            self.panelWidth = panelWidth
            if wrapsLines { needsLayout = true }
        }
        if scrollerStyle == .legacy { setScrollerOpacity(progress) }

        if blurRadius != blur {
            blurRadius = blur
            let filter = blur > 0.05 ? CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: blur]) : nil
            contentView.contentFilters = filter.map { [$0] } ?? []
        }
        if let layer = contentView.layer {
            // Cache the soft viewport at one raster pixel per point until the transition starts.
            let rasterizes = progress == 0 && blur > 0.05
            if layer.shouldRasterize != rasterizes { layer.shouldRasterize = rasterizes }
        }
    }

    override var scrollerStyle: NSScroller.Style {
        didSet {
            guard oldValue != scrollerStyle else { return }
            if wrapsLines { needsLayout = true }
            if liveCode { setScrollerOpacity(scrollerStyle == .legacy ? liveProgress : 1) }
        }
    }

    private func setScrollerOpacity(_ opacity: CGFloat) {
        verticalScroller?.alphaValue = opacity
        horizontalScroller?.alphaValue = opacity
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if wrapsLines { needsLayout = true }
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        if lineNumbers.alphaValue > 0 { lineNumbers.needsDisplay = true }
    }

    func update(source: String, streaming: Bool) {
        defer { wasStreaming = streaming }
        let current = source.utf8.count == displayed.utf8.count && source.utf8.elementsEqual(displayed.utf8)
        guard !current, let storage = textView.textStorage else { return }
        let next = source as NSString
        let previousLength = storage.length
        let nextLength = next.length
        let isAppend = nextLength >= previousLength && next.compare(
            displayed, options: .literal, range: NSRange(location: 0, length: previousLength)
        ) == .orderedSame

        let viewport = contentView.bounds
        let distanceFromBottom = textView.frame.maxY - viewport.maxY
        let decorative = liveCode && !interactive
        let followsTail = (streaming || wasStreaming) && (decorative ? !reduceMotion :
            pendingTail || previousLength == 0 || distanceFromBottom <= 8)
        let selection = textView.selectedRange()
        let start = isAppend ? previousLength : 0
        let suffix = next.substring(from: start)
        let characters = Array(suffix.utf16)
        if !isAppend {
            syntax = SVGSourceSyntax()
            lineNumbers.reset()
        }
        lineNumbers.append(characters, at: start)
        let styled = syntax.highlight(suffix, characters: characters)
        storage.replaceCharacters(in: NSRange(location: start, length: previousLength - start), with: styled)
        displayed = source
        if lineNumbers.alphaValue > 0 { lineNumbers.needsDisplay = true }

        if !isAppend {
            let location = min(selection.location, nextLength)
            textView.setSelectedRange(NSRange(location: location, length: min(selection.length, nextLength - location)))
        }
        if followsTail {
            pendingTail = true
            animatesTail = decorative && streaming && previousLength > 0 && nextLength > 0
            needsLayout = true
        } else if !isAppend {
            scroll(to: viewport.origin)
        }
    }

    override func layout() {
        super.layout()
        layoutTextContainer()
        guard pendingTail, contentView.bounds.height > 0 else { return }
        pendingTail = false
        // The scroll view may receive its first snapshot before SwiftUI gives it a viewport.
        let origin = contentView.bounds.origin
        textView.scrollRangeToVisible(NSRange(location: textView.textStorage?.length ?? 0, length: 0))
        let bottom = max(0, textView.frame.maxY - contentView.bounds.height)
        let bounds = NSRect(x: origin.x, y: bottom, width: contentView.bounds.width, height: contentView.bounds.height)
        let target = contentView.constrainBoundsRect(bounds).origin
        if animatesTail, !interactive, !reduceMotion, bottom > 0, abs(target.y - origin.y) > 0.5 {
            scroll(to: origin)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                contentView.animator().setBoundsOrigin(target)
            }
        } else {
            scroll(to: target)
        }
    }

    private func layoutTextContainer() {
        guard let container = textView.textContainer, contentSize.width > 0 else { return }
        // A wrapped line must have the same width throughout the live transition.
        let scrollerWidth = scrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        let panelContentWidth = panelWidth.map { $0 - SourceLineNumbers.width } ?? bounds.width
        let wrapWidth = panelContentWidth - scrollerWidth - textView.textContainerInset.width * 2
        let width = wrapsLines ? max(1, wrapWidth.rounded(.down)) : CGFloat.greatestFiniteMagnitude
        if container.containerSize.width != width {
            container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
            lineNumbers.needsDisplay = true
        }
        if wrapsLines, textView.frame.width != contentSize.width {
            textView.setFrameSize(NSSize(width: contentSize.width, height: textView.frame.height))
        }
    }

    private func scroll(to origin: NSPoint) {
        let bounds = NSRect(origin: origin, size: contentView.bounds.size)
        contentView.scroll(to: contentView.constrainBoundsRect(bounds).origin)
        reflectScrolledClipView(contentView)
    }
}

private final class SourceLineNumbers: NSView {
    static let width: CGFloat = 42
    private static let ink = NSColor(name: nil) { appearance in
        var color = NSColor.secondaryLabelColor
        appearance.performAsCurrentDrawingAppearance {
            color = color.blended(withFraction: 0.42, of: .tertiaryLabelColor) ?? color
        }
        return color
    }
    private weak var textView: NSTextView?
    private var starts = [0]
    private var previousWasCR = false

    init(textView: NSTextView) {
        self.textView = textView
        super.init(frame: .zero)
        clipsToBounds = true
        setAccessibilityHidden(true)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func scrollWheel(with event: NSEvent) {
        textView?.enclosingScrollView?.scrollWheel(with: event)
    }

    func reset() {
        starts = [0]
        previousWasCR = false
    }

    func append(_ characters: [UInt16], at offset: Int) {
        for (index, character) in characters.enumerated() {
            let next = offset + index + 1
            switch character {
            case 10 where previousWasCR: starts[starts.count - 1] = next
            case 10, 13, 0x2028, 0x2029: starts.append(next)
            default: break
            }
            previousWasCR = character == 13
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let textView, let manager = textView.layoutManager, let container = textView.textContainer else { return }
        let origin = textView.textContainerOrigin
        let visible = textView.visibleRect
        let visibleY = convert(visible, from: textView).minY
        NSBezierPath(rect: NSRect(x: 0, y: visibleY, width: bounds.width, height: visible.height)).addClip()
        let lineArea = NSRect(x: 0, y: visible.minY - origin.y,
                              width: max(1, textView.bounds.width), height: visible.height)
        let visibleGlyphs = manager.glyphRange(forBoundingRect: lineArea, in: container)
        if visibleGlyphs.length > 0 {
            manager.enumerateLineFragments(forGlyphRange: visibleGlyphs) { line, _, _, glyphs, _ in
                let index = manager.characterIndexForGlyph(at: glyphs.location)
                let number = self.lineNumber(at: index)
                if self.starts[number - 1] == index { self.drawNumber(number, line: line, in: textView) }
            }
        }
        if starts.last == textView.textStorage?.length, manager.extraLineFragmentTextContainer === container {
            drawNumber(starts.count, line: manager.extraLineFragmentRect, in: textView)
        }
    }

    private func drawNumber(_ number: Int, line: NSRect, in textView: NSTextView) {
        let lineRect = convert(line.offsetBy(dx: 0, dy: textView.textContainerOrigin.y), from: textView)
        guard lineRect.maxY > bounds.minY, lineRect.minY < bounds.maxY else { return }
        let value = NSAttributedString(string: String(number), attributes: [
            .font: SVGSourceSyntax.font, .foregroundColor: Self.ink
        ])
        let size = value.size()
        value.draw(at: NSPoint(x: bounds.maxX - size.width - 4, y: lineRect.minY))
    }

    private func lineNumber(at index: Int) -> Int {
        var lower = 0
        var upper = starts.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if starts[middle] <= index { lower = middle + 1 }
            else { upper = middle }
        }
        return lower
    }
}

@MainActor
private struct SVGSourceSyntax {
    private enum Mode {
        case text, opening, declaration(Int), name, tag, value(UInt16), comment(Int)
    }

    private enum Token {
        case text, tag, attribute, value, comment

        @MainActor var color: NSColor {
            switch self {
            case .text: .labelColor
            case .tag: SVGSourceSyntax.tagColor
            case .attribute: SVGSourceSyntax.attributeColor
            case .value: SVGSourceSyntax.valueColor
            case .comment: .secondaryLabelColor
            }
        }
    }

    static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    static let paragraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        return style
    }()
    private static let tagColor = ink(.systemBlue)
    private static let attributeColor = ink(.systemPurple)
    private static let valueColor = ink(.systemOrange)
    private var mode = Mode.text

    mutating func highlight(_ source: String, characters: [UInt16]) -> NSAttributedString {
        let result = NSMutableAttributedString(string: source, attributes: [
            .font: Self.font, .paragraphStyle: Self.paragraphStyle, .foregroundColor: NSColor.labelColor
        ])
        var previous = Token.text
        var start = 0
        for (index, character) in characters.enumerated() {
            let token = scan(character)
            if token != previous {
                color(previous, from: start, to: index, in: result)
                previous = token
                start = index
            }
        }
        color(previous, from: start, to: characters.count, in: result)
        return result
    }

    private func color(_ token: Token, from start: Int, to end: Int, in result: NSMutableAttributedString) {
        guard token != .text, end > start else { return }
        result.addAttribute(.foregroundColor, value: token.color, range: NSRange(location: start, length: end - start))
    }

    private mutating func scan(_ character: UInt16) -> Token {
        switch mode {
        case .text:
            guard character == 60 else { return .text } // <
            mode = .opening
            return .tag
        case .opening:
            switch character {
            case 33: mode = .declaration(0) // !
            case 47, 63: mode = .name       // / ?
            case 62: mode = .text          // >
            default: mode = .name
            }
            return .tag
        case .declaration(let dashes):
            if character == 45 {              // -
                mode = dashes == 1 ? .comment(0) : .declaration(dashes + 1)
                return .comment
            }
            mode = .tag
            return scan(character)
        case .name:
            if character == 62 { mode = .text }
            else if isSpace(character) || character == 47 { mode = .tag }
            return .tag
        case .tag:
            if character == 62 {
                mode = .text
                return .tag
            }
            if character == 34 || character == 39 { // " '
                mode = .value(character)
                return .value
            }
            return isSpace(character) || character == 61 || character == 47 || character == 63 ? .tag : .attribute
        case .value(let quote):
            if character == quote { mode = .tag }
            return .value
        case .comment(let dashes):
            if character == 62 && dashes >= 2 { mode = .text }
            else { mode = .comment(character == 45 ? min(2, dashes + 1) : 0) }
            return .comment
        }
    }

    private func isSpace(_ character: UInt16) -> Bool {
        character == 32 || character == 9 || character == 10 || character == 13
    }

    private static func ink(_ color: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            var result = NSColor.labelColor
            appearance.performAsCurrentDrawingAppearance {
                result = NSColor.labelColor.blended(withFraction: 0.34, of: color) ?? .labelColor
            }
            return result
        }
    }
}
