import AppKit
import SwiftUI
import UnlimitedSVGCore

enum CanvasMode: String, CaseIterable, Identifiable {
    case sideBySide, slider, preview

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .sideBySide: "Side by Side"
        case .slider: "Slider Comparison"
        case .preview: "Independent Preview"
        }
    }

    var symbol: String {
        switch self {
        case .sideBySide: "rectangle.split.2x1"
        case .slider: "rectangle.lefthalf.inset.filled"
        case .preview: "rectangle"
        }
    }
}

enum SourceLayout {
    case sideBySide, independent

    static let defaultSplit = 0.35
    static let splitRange = 0.15...0.85

    static func clamp(_ split: Double) -> Double {
        min(splitRange.upperBound, max(splitRange.lowerBound, split))
    }
}

struct CanvasSVG {
    let source: String
    let aspect: CGFloat

    @MainActor init(source: String) {
        self.source = source
        aspect = SVGPreview.aspectRatio(of: source)
    }

    func comparisonCrop(for image: InputImage) -> CGRect? {
        let inputAspect = CGFloat(image.pixelWidth) / CGFloat(image.pixelHeight)
        let squareError = abs(aspect - 1)
        // Generated SVGs can use the square model canvas or the input image's aspect ratio.
        guard squareError <= 0.025, squareError < abs(aspect / inputAspect - 1) else { return nil }
        return InferenceEngine.normalizedInputBounds(pixelWidth: image.pixelWidth, pixelHeight: image.pixelHeight)
    }
}

struct ImageComparisonView: View {
    @Bindable var workspace: Workspace
    let image: InputImage
    let sourceInsets: EdgeInsets
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var drag: CGSize = .zero
    @GestureState private var magnification: MagnifyGesture.Value?
    @State private var sourceSplitDrag: Double?
    @State private var svgReady = false

    var body: some View {
        let mode = workspace.effectiveComparison
        let hasResult = workspace.hasArtworkResult
        let showsSource = workspace.showsSource
        let liveCode = workspace.backgroundMode == .liveCode
        let result = workspace.preview ?? workspace.previousPreview
        let showsOriginal = !hasResult || mode != .preview
        let compares = hasResult && mode == .slider
        let alignsResult = hasResult && mode != .preview
        let resultCrop = alignsResult ? result?.comparisonCrop(for: image) : nil
        let ready = result != nil && svgReady
        let zoom = min(4, max(0.25, workspace.zoom * (magnification?.magnification ?? 1)))
        let originalAspect = CGFloat(image.pixelWidth) / CGFloat(image.pixelHeight)
        let sourceResultAspect = result.map { alignsResult ? originalAspect : $0.aspect }
        let independent = workspace.sourceLayout == .independent
        let animation = reduceMotion ? nil : Animation.easeInOut(duration: liveCode ? 0.52 : 0.28)

        GeometryReader { geometry in
            let size = geometry.size
            let paneWidth = size.width * (sourceSplitDrag ?? workspace.sourceSplit)
            let split = independent ? 0 : paneWidth
            let sourceFrame = CGRect(
                x: split + sourceInsets.leading,
                y: sourceInsets.top,
                width: max(1, size.width - split - sourceInsets.leading - sourceInsets.trailing),
                height: max(1, size.height - sourceInsets.top - sourceInsets.bottom)
            )
            let artwork = CanvasGeometry(size: size, mode: hasResult ? mode : nil,
                                         originalAspect: originalAspect, resultAspect: result?.aspect)
            let artworkPan = pan(in: artwork, zoom: zoom)
            let reveal = artwork.revealBounds(at: zoom, pan: artworkPan)
            let comparisonX = reveal.isNull ? artwork.original.midX : reveal.minX + reveal.width * workspace.comparisonSplit
            let sourceFit = sourceResultAspect.map {
                CanvasGeometry.fit(aspect: $0, in: CGSize(width: max(1, paneWidth), height: max(1, size.height)))
            } ?? .zero
            // Render at the larger endpoint size and composite the movement without resizing WebKit.
            let renderSize = CGSize(width: max(artwork.resultFit.width, sourceFit.width) * zoom,
                                    height: max(artwork.resultFit.height, sourceFit.height) * zoom)

            CanvasSourceTransition(progress: showsSource ? 1 : 0, source: sourceFrame,
                                   readiness: ready ? 1 : 0) { progress, frame, readiness in
                let dividerX = max(0, frame.minX - sourceInsets.leading)
                let slide = min(1, progress / 0.8)
                let fade = max(0, (progress - 0.8) / 0.2)
                let leftWidth = artwork.original.width + (dividerX - artwork.original.width) * slide
                let sourceArtwork = CanvasGeometry(
                    size: size, mode: nil, originalAspect: originalAspect,
                    resultAspect: sourceResultAspect, paneWidth: dividerX
                )
                let sourcePan = pan(in: sourceArtwork, zoom: zoom)
                let pose = LiveCodePose(size: size, source: frame, progress: progress)
                let paneVisibility = min(1, dividerX / max(1, size.width * SourceLayout.splitRange.lowerBound))
                let artworkOpacity = 1 - slide * (1 - paneVisibility)
                let originalOpacity = (showsOriginal ? 1 - fade * readiness : slide * (1 - readiness)) * artworkOpacity
                let editingSource = showsSource && progress == 1
                let canResize = editingSource && !independent && abs(frame.minX - sourceFrame.minX) < 0.5
                let navigationLayout = showsSource ? sourceArtwork : artwork

                ZStack(alignment: .topLeading) {
                    if showsSource ? !independent : showsOriginal || result != nil {
                        navigation(layout: navigationLayout)
                            .frame(width: showsSource ? max(1, leftWidth) : size.width, height: size.height)
                    }

                    if liveCode {
                        LiveCodeBackground(workspace: workspace, pose: pose, interactive: editingSource)
                    } else if showsSource || progress > 0 {
                        let panelX = leftWidth + sourceInsets.leading
                        let panelWidth = max(1, frame.maxX - panelX)
                        CanvasSource(workspace: workspace)
                            .frame(width: panelWidth, height: frame.height)
                            .modifier(SVGSourcePanel())
                            .position(x: panelX + panelWidth / 2, y: frame.midY)
                            .opacity(progress)
                            .allowsHitTesting(editingSource)
                            .accessibilityHidden(!editingSource)
                    }

                    if showsOriginal || progress > 0 {
                        let start = artwork.originalFrame(zoom: zoom, pan: artworkPan)
                        let end = sourceArtwork.originalFrame(zoom: zoom, pan: sourcePan)
                        let previewEdge = compares
                            ? artwork.original.maxX + (comparisonX - artwork.original.maxX) * readiness
                            : artwork.original.maxX
                        let clipWidth = previewEdge + (dividerX - previewEdge) * slide
                        ArtworkViewport(artwork: start.interpolated(to: end, at: slide),
                                        clip: CGRect(x: 0, y: 0, width: clipWidth, height: size.height)) {
                            Image(image.preview, scale: 1, label: Text("Original Image"))
                                .resizable()
                                .interpolation(.high)
                        }
                        .opacity(originalOpacity)
                        .accessibilityHidden(originalOpacity == 0)
                    }

                    if let result {
                        let start = artwork.resultFrame(zoom: zoom, pan: artworkPan)
                        let end = sourceArtwork.resultFrame(zoom: zoom, pan: sourcePan)
                        let svgFrame = start.interpolated(to: end, at: slide)
                        let scale = min(svgFrame.width / renderSize.width, svgFrame.height / renderSize.height)
                        // Open the preview clip to the canvas, then close it around the left pane.
                        let clipLeft = max(artwork.result.minX * max(0, 1 - 2 * slide),
                                           compares ? comparisonX * (1 - slide) : 0)
                        let clipRight = size.width + (dividerX - size.width) * max(0, 2 * slide - 1)
                        ArtworkViewport(artwork: svgFrame,
                                        clip: CGRect(x: clipLeft, y: 0, width: max(0, clipRight - clipLeft),
                                                     height: size.height)) {
                            SVGPreview(svg: result.source, crop: resultCrop, renderSize: renderSize,
                                       onReadyChange: { svgReady = $0 })
                                .frame(width: renderSize.width, height: renderSize.height)
                                .scaleEffect(scale)
                                .accessibilityRepresentation {
                                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                                        .accessibilityLabel(Text("SVG Preview"))
                                }
                        }
                        .opacity(readiness * artworkOpacity)
                        .accessibilityHidden(!ready || (showsSource && independent))
                    }

                    if dividerX > 0, showsSource || progress > 0 {
                        SourceSplitHandle(workspace: workspace, width: size.width, enabled: canResize,
                                          drag: $sourceSplitDrag)
                            .frame(height: liveCode ? pose.frame.height : frame.height)
                            .position(x: leftWidth, y: liveCode ? pose.frame.midY : frame.midY)
                            .opacity(progress * paneVisibility)
                            .allowsHitTesting(canResize)
                            .accessibilityHidden(!canResize)
                    }

                    if compares, result != nil, !reveal.isNull, reveal.width > 0 {
                        ComparisonHandle(fraction: $workspace.comparisonSplit, bounds: reveal)
                            .position(x: comparisonX, y: reveal.midY)
                            .opacity(1 - progress)
                            .allowsHitTesting(!showsSource && progress == 0)
                            .accessibilityHidden(showsSource || progress > 0)
                    }
                }
                .onChange(of: workspace.zoom) {
                    workspace.canvasPan = navigationLayout.panning(workspace.canvasPan, at: workspace.zoom)
                }
            }
            .animation(reduceMotion || !showsSource || !ready ? nil : .easeInOut(duration: 0.18), value: ready)
            .animation(animation, value: showsSource)
            .animation(animation, value: workspace.sourceLayout)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: sourceInsets)
            .coordinateSpace(.named("artwork"))
        }
        .onChange(of: result != nil) { _, available in
            if !available { svgReady = false }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: hasResult)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: mode)
    }

    private func pan(in layout: CanvasGeometry, zoom: CGFloat) -> CGPoint {
        let anchoredPan = magnification.map {
            layout.magnifiedPan(workspace.canvasPan, from: workspace.zoom, to: zoom, anchor: $0.startLocation)
        } ?? workspace.canvasPan
        return layout.panning(anchoredPan, by: drag, at: zoom)
    }

    private func navigation(layout: CanvasGeometry) -> some View {
        CanvasScrollSurface(onScroll: { translation in
            guard workspace.zoom > 1 else { return }
            let pan = layout.panning(workspace.canvasPan, by: translation, at: workspace.zoom)
            if pan != workspace.canvasPan { workspace.canvasPan = pan }
        })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4)
                .updating($drag) { value, translation, _ in translation = value.translation }
                .onEnded { value in
                    workspace.canvasPan = layout.panning(workspace.canvasPan, by: value.translation, at: workspace.zoom)
                },
                isEnabled: workspace.zoom > 1
            )
            .simultaneousGesture(MagnifyGesture()
                .updating($magnification) { value, state, _ in state = value }
                .onEnded { value in
                    let previousZoom = workspace.zoom
                    let previousPan = workspace.canvasPan
                    workspace.setCanvasZoom(workspace.zoom * value.magnification)
                    workspace.canvasPan = layout.magnifiedPan(previousPan, from: previousZoom,
                                                               to: workspace.zoom, anchor: value.startLocation)
                }
            )
            .accessibilityHidden(true)
    }
}

private struct CanvasSourceTransition<Content: View>: View, Animatable {
    nonisolated var progress: CGFloat
    nonisolated var source: CGRect
    nonisolated var readiness: CGFloat
    @ViewBuilder var content: (CGFloat, CGRect, CGFloat) -> Content

    nonisolated var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGRect.AnimatableData> {
        get { AnimatablePair(AnimatablePair(progress, readiness), source.animatableData) }
        set {
            progress = min(1, max(0, newValue.first.first))
            readiness = min(1, max(0, newValue.first.second))
            source.animatableData = newValue.second
        }
    }

    var body: some View { content(progress, source, readiness) }
}

private struct CanvasScrollSurface: NSViewRepresentable {
    let onScroll: (CGSize) -> Void

    func makeNSView(context: Context) -> EventView { EventView() }

    func updateNSView(_ view: EventView, context: Context) {
        view.onScroll = onScroll
    }

    final class EventView: NSView {
        var onScroll: ((CGSize) -> Void)?

        override func scrollWheel(with event: NSEvent) {
            guard event.hasPreciseScrollingDeltas else {
                super.scrollWheel(with: event)
                return
            }
            onScroll?(CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY))
        }
    }
}

private struct CanvasGeometry {
    let original: CGRect
    let result: CGRect
    let originalFit: CGSize
    let resultFit: CGSize
    private let extent: CGSize

    init(size: CGSize, mode: CanvasMode?, originalAspect: CGFloat, resultAspect: CGFloat?,
         paneWidth: CGFloat? = nil) {
        let viewport = CGRect(origin: .zero, size: CGSize(width: max(2, size.width), height: max(1, size.height)))
        if let paneWidth {
            original = CGRect(x: 0, y: 0, width: max(1, paneWidth), height: viewport.height)
            result = original
        } else if mode == .sideBySide {
            original = CGRect(x: 0, y: 0, width: viewport.midX, height: viewport.height)
            result = original.offsetBy(dx: viewport.midX, dy: 0)
        } else {
            original = viewport
            result = viewport
        }
        originalFit = Self.fit(aspect: originalAspect, in: original.size)
        if mode == .slider || (mode == .sideBySide && resultAspect != nil) {
            resultFit = originalFit
        } else if let resultAspect {
            resultFit = Self.fit(aspect: resultAspect, in: result.size)
        } else {
            resultFit = .zero
        }

        extent = CGSize(width: mode == .preview ? resultFit.width : max(originalFit.width, resultFit.width),
                        height: mode == .preview ? resultFit.height : max(originalFit.height, resultFit.height))
    }

    func panning(_ current: CGPoint, by translation: CGSize = .zero, at zoom: CGFloat) -> CGPoint {
        guard zoom > 1 else { return .zero }
        // A narrow or short image can still be dragged to either viewport edge.
        let limitX = abs(extent.width * zoom / original.width - 1) / 2
        let limitY = abs(extent.height * zoom / original.height - 1) / 2
        let x = min(limitX, max(-limitX, current.x)) + translation.width / original.width
        let y = min(limitY, max(-limitY, current.y)) + translation.height / original.height
        return CGPoint(x: min(limitX, max(-limitX, x)), y: min(limitY, max(-limitY, y)))
    }

    func magnifiedPan(_ current: CGPoint, from initialZoom: CGFloat, to zoom: CGFloat, anchor: CGPoint) -> CGPoint {
        let region = anchor.x < original.maxX ? original : result
        let x = (anchor.x - region.midX) / region.width
        let y = (anchor.y - region.midY) / region.height
        let scale = zoom / initialZoom
        let pan = panning(current, at: initialZoom)
        return panning(CGPoint(x: x + (pan.x - x) * scale, y: y + (pan.y - y) * scale), at: zoom)
    }

    func revealBounds(at zoom: CGFloat, pan: CGPoint) -> CGRect {
        original.intersection(originalFrame(zoom: zoom, pan: pan))
    }

    func originalFrame(zoom: CGFloat, pan: CGPoint) -> CGRect {
        frame(in: original, fit: originalFit, zoom: zoom, pan: pan)
    }

    func resultFrame(zoom: CGFloat, pan: CGPoint) -> CGRect {
        frame(in: result, fit: resultFit, zoom: zoom, pan: pan)
    }

    private func frame(in region: CGRect, fit: CGSize, zoom: CGFloat, pan: CGPoint) -> CGRect {
        let width = fit.width * zoom
        let height = fit.height * zoom
        return CGRect(x: region.midX + region.width * pan.x - width / 2,
                      y: region.midY + region.height * pan.y - height / 2,
                      width: width, height: height)
    }

    static func fit(aspect: CGFloat, in viewport: CGSize) -> CGSize {
        // Fit artwork with breathing room inside the full viewport. Zoom still clips at the viewport edges.
        let width = min(viewport.width * 0.86, viewport.height * 0.82 * aspect)
        return CGSize(width: max(1, width), height: max(1, width / aspect))
    }
}

private extension CGRect {
    func interpolated(to target: CGRect, at progress: CGFloat) -> CGRect {
        var frame = self
        frame.animatableData.interpolate(towards: target.animatableData, amount: Double(progress))
        return frame
    }
}

private struct ArtworkViewport<Content: View>: View {
    let artwork: CGRect
    let clip: CGRect
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(width: artwork.width, height: artwork.height)
            .position(x: artwork.midX - clip.minX, y: artwork.midY - clip.minY)
            .frame(width: clip.width, height: clip.height)
            .clipped()
            .position(x: clip.midX, y: clip.midY)
            .allowsHitTesting(false)
    }
}

private struct ComparisonHandle: View {
    @Binding var fraction: Double
    let bounds: CGRect

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.white)
                .frame(width: 1, height: bounds.height)
                .background {
                    Rectangle().fill(.black.opacity(0.55)).frame(width: 3)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            Image(systemName: "arrow.left.and.right")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 24)
                .modifier(GlassIsland(height: 32))
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("artwork"))
                    .onChanged { fraction = min(1, max(0, ($0.location.x - bounds.minX) / bounds.width)) })
                .focusable()
                .onMoveCommand { direction in
                    switch direction {
                    case .left: fraction = max(0, fraction - 0.05)
                    case .right: fraction = min(1, fraction + 0.05)
                    default: break
                    }
                }
                .accessibilityRepresentation {
                    Slider(value: $fraction, in: 0...1, step: 0.05) {
                        Text("Comparison Split")
                    }
                    .accessibilityValue(Text(fraction, format: .percent.precision(.fractionLength(0))))
                }
        }
    }
}

private struct SourceSplitHandle: View {
    let workspace: Workspace
    let width: CGFloat
    let enabled: Bool
    @Binding var drag: Double?
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let fraction = Binding(get: { workspace.sourceSplit }, set: adjust)
        Rectangle()
            .fill(.primary.opacity(hovering || drag != nil ? 0.26 : 0.10))
            .frame(width: 1 / displayScale)
            .frame(width: 14)
            .overlay {
                if enabled {
                    SourceSplitDragSurface { offset, finished in
                        let split = workspace.sourceSplit + offset / width
                        if finished {
                            workspace.setSourceSplit(split)
                            drag = nil
                        } else {
                            drag = SourceLayout.clamp(split)
                        }
                    }
                }
            }
            .onHover { hovering = $0 }
            .onChange(of: enabled) { if !enabled { drag = nil } }
            .onDisappear { if drag != nil { drag = nil } }
            .focusable(enabled)
            .onMoveCommand { direction in
                switch direction {
                case .left: adjust(workspace.sourceSplit - 0.05)
                case .right: adjust(workspace.sourceSplit + 0.05)
                default: break
                }
            }
            .accessibilityRepresentation {
                Slider(value: fraction, in: SourceLayout.splitRange, step: 0.05) {
                    Text("Source Split")
                }
                .accessibilityValue(Text(workspace.sourceSplit, format: .percent.precision(.fractionLength(0))))
            }
    }

    private func adjust(_ split: Double) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            workspace.setSourceSplit(split)
        }
    }
}

private struct SourceSplitDragSurface: NSViewRepresentable {
    let onDrag: (CGFloat, Bool) -> Void

    func makeNSView(context: Context) -> DragView { DragView() }

    func updateNSView(_ view: DragView, context: Context) { view.onDrag = onDrag }

    final class DragView: NSView {
        var onDrag: ((CGFloat, Bool) -> Void)?
        private var startX: CGFloat?

        override var mouseDownCanMoveWindow: Bool { false }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .columnResize)
        }

        override func mouseDown(with event: NSEvent) {
            startX = event.locationInWindow.x
        }

        override func mouseDragged(with event: NSEvent) {
            if let startX { onDrag?(event.locationInWindow.x - startX, false) }
        }

        override func mouseUp(with event: NSEvent) {
            if let startX { onDrag?(event.locationInWindow.x - startX, true) }
            startX = nil
        }
    }
}

private struct CanvasSource: View {
    let workspace: Workspace

    var body: some View {
        SVGSourceView(source: workspace.exportable ?? workspace.raw, streaming: workspace.busy,
                      wrapLines: workspace.wrapSourceLines,
                      accessibilityTitle: workspace.text("SVG Source"))
    }
}

struct CanvasTransparencyGrid: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    private static let light = tile(.black, alpha: 0.05)
    private static let dark = tile(.white, alpha: 0.05)
    private static let lightContrast = tile(.black, alpha: 0.12)
    private static let darkContrast = tile(.white, alpha: 0.12)

    var body: some View {
        let tile = if colorScheme == .dark {
            contrast == .increased ? Self.darkContrast : Self.dark
        } else {
            contrast == .increased ? Self.lightContrast : Self.light
        }
        Rectangle()
            .fill(ImagePaint(image: Image(nsImage: tile)))
            .background(Color(nsColor: .windowBackgroundColor))
    }

    private static func tile(_ ink: NSColor, alpha: CGFloat) -> NSImage {
        let cellSize: CGFloat = 16
        let tileSize = cellSize * 2
        return NSImage(size: NSSize(width: tileSize, height: tileSize), flipped: true) { _ in
            ink.withAlphaComponent(alpha).setFill()
            NSRect(x: cellSize, y: 0, width: cellSize, height: cellSize).fill()
            NSRect(x: 0, y: cellSize, width: cellSize, height: cellSize).fill()
            return true
        }
    }
}
