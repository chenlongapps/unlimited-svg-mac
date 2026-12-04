import AppKit
import SwiftUI

enum CanvasBackgroundMode: String, CaseIterable, Identifiable {
    case solid, transparencyGrid, liveCode

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .solid: "Solid Background"
        case .transparencyGrid: "Transparency Grid"
        case .liveCode: "Live Code Background"
        }
    }

    var symbol: String {
        switch self {
        case .solid: "rectangle.fill"
        case .transparencyGrid: "checkerboard.rectangle"
        case .liveCode: "chevron.left.forwardslash.chevron.right"
        }
    }

    @MainActor static var options: some View {
        ForEach(allCases) { mode in
            Label(mode.title, systemImage: mode.symbol).tag(mode)
        }
    }
}

struct LiveCodePose {
    static let backgroundScale: CGFloat = 1.24

    let frame: CGRect
    let panelWidth: CGFloat
    let progress: CGFloat

    init(size: CGSize, source: CGRect, progress: CGFloat) {
        panelWidth = source.width
        self.progress = progress
        frame = CGRect(x: source.minX * progress, y: source.minY * progress,
                       width: size.width + (source.width - size.width) * progress,
                       height: size.height + (source.height - size.height) * progress)
    }

    var radius: CGFloat { SVGSourcePanel.cornerRadius * progress }
    var scale: CGFloat { Self.backgroundScale + (1 - Self.backgroundScale) * progress }
}

struct LiveCodeBackground: View {
    let workspace: Workspace
    let pose: LiveCodePose
    let interactive: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let streaming = workspace.busy
        let backgroundOpacity = colorScheme == .dark ? 0.24 : 0.21
        let restingOpacity = backgroundOpacity * (streaming ? 1 : 0.68)
        let opacity = restingOpacity + (1 - restingOpacity) * pose.progress
        // Keep the text layout fixed as the clip and its scale change around it.
        LiveCodeText(workspace: workspace, streaming: streaming, revision: workspace.sourceRevision,
                     panelWidth: pose.panelWidth, wrapLines: workspace.wrapSourceLines,
                     radius: pose.radius / pose.scale, progress: pose.progress,
                     interactive: interactive, blur: reduceTransparency ? 0 : 1.35 * (1 - pose.progress),
                     reduceMotion: reduceMotion)
            .frame(width: pose.frame.width / pose.scale, height: pose.frame.height / pose.scale)
            .scaleEffect(pose.scale)
            .opacity(opacity)
            .frame(width: pose.frame.width, height: pose.frame.height)
            .modifier(SVGSourcePanel(progress: pose.progress))
            .allowsHitTesting(interactive)
            .accessibilityHidden(!interactive)
            .position(x: pose.frame.midX, y: pose.frame.midY)
    }
}

private struct LiveCodeText: NSViewRepresentable {
    let workspace: Workspace
    let streaming: Bool
    let revision: UUID
    let panelWidth: CGFloat
    let wrapLines: Bool
    let radius: CGFloat
    let progress: CGFloat
    let interactive: Bool
    let blur: CGFloat
    let reduceMotion: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SVGSourceViewport { SVGSourceViewport(liveCode: true) }

    func updateNSView(_ view: SVGSourceViewport, context: Context) {
        view.setCornerRadius(radius)
        view.scrollView.setWrapLines(wrapLines)
        view.scrollView.configureLive(panelWidth: panelWidth, progress: progress, interactive: interactive,
                                      blur: blur, reduceMotion: reduceMotion)
        view.scrollView.textView.setAccessibilityLabel(workspace.text("SVG Source"))
        context.coordinator.update(view, workspace: workspace, revision: revision, streaming: streaming,
                                   reduceMotion: reduceMotion)
    }

    static func dismantleNSView(_ view: SVGSourceViewport, coordinator: Coordinator) {
        coordinator.sampling?.cancel()
    }

    @MainActor
    final class Coordinator {
        var sampling: Task<Void, Never>?
        private var revision: UUID?
        private var streaming = false
        private var reduceMotion = false
        private var hasCode = false
        private var replaceAt: ContinuousClock.Instant?

        func update(_ view: SVGSourceViewport, workspace: Workspace, revision: UUID, streaming: Bool, reduceMotion: Bool) {
            let reset = self.revision != revision
            guard reset || self.streaming != streaming || self.reduceMotion != reduceMotion else { return }
            sampling?.cancel()
            self.revision = revision
            self.streaming = streaming
            self.reduceMotion = reduceMotion

            if reset {
                if streaming && hasCode && !reduceMotion {
                    replaceAt = .now + .milliseconds(160)
                    fade(view, to: 0)
                } else {
                    clear(view)
                }
            } else if reduceMotion, replaceAt != nil {
                clear(view)
            }

            // Read raw outside SwiftUI's observed view pass. Only the rendering snapshot is sampled.
            sampling = Task { [weak self, weak view] in
                if let deadline = self?.replaceAt {
                    do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                    guard let view else { return }
                    self?.clear(view)
                }
                while !Task.isCancelled {
                    guard let self, let view else { return }
                    self.render(view, source: workspace.raw, streaming: workspace.busy)
                    guard workspace.busy else { return }
                    do { try await Task.sleep(for: .milliseconds(67)) } catch { return }
                }
            }
        }

        private func clear(_ view: SVGSourceViewport) {
            replaceAt = nil
            hasCode = false
            view.alphaValue = 0
            view.scrollView.update(source: "", streaming: false)
        }

        private func render(_ view: SVGSourceViewport, source: String, streaming: Bool) {
            view.scrollView.update(source: source, streaming: streaming)
            if !hasCode && !source.isEmpty { fade(view, to: 1) }
            hasCode = !source.isEmpty
        }

        private func fade(_ view: SVGSourceViewport, to opacity: CGFloat) {
            if reduceMotion {
                view.alphaValue = opacity
                return
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                view.animator().alphaValue = opacity
            }
        }
    }
}
