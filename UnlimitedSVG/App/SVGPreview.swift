import SwiftUI
import WebKit

struct SVGPreview: NSViewRepresentable {
    let svg: String
    var crop: CGRect? = nil
    let renderSize: CGSize
    let onReadyChange: (Bool) -> Void

    private static let rootAttribute = /\s(width|height|viewBox)="([^"]*)"/
    private static let length = /([+-]?(?:\d*\.\d+|\d+\.?\d*)(?:[eE][+-]?\d+)?)(px|in|cm|mm|q|pt|pc)?/

    static func aspectRatio(of svg: String) -> CGFloat {
        // The sanitized SVG begins with its root tag, with any angle brackets in values escaped.
        let root = svg.prefix(while: { $0 != ">" })
        let attributes = Dictionary(root.matches(of: rootAttribute).map { ($0.1, $0.2) },
                                    uniquingKeysWith: { first, _ in first })
        if let width = attributes["width"].flatMap(pixelLength),
           let height = attributes["height"].flatMap(pixelLength) {
            return usableRatio(width / height) ?? 1
        }
        let bounds = attributes["viewBox"]?.split { $0 == "," || $0.isWhitespace }.compactMap { Double($0) }
        if let bounds, bounds.count == 4, bounds[2] > 0, bounds[3] > 0,
           let ratio = usableRatio(bounds[2] / bounds[3]) {
            return ratio
        }
        // An SVG without an intrinsic ratio uses the HTML replaced-element default.
        return 2
    }

    private static func usableRatio(_ ratio: Double) -> CGFloat? {
        ratio.isFinite && ratio > 0 ? CGFloat(ratio) : nil
    }

    private static func pixelLength(_ value: Substring) -> Double? {
        guard let match = value.trimmingCharacters(in: .whitespacesAndNewlines).wholeMatch(of: length),
              let number = Double(match.1), number.isFinite, number > 0 else { return nil }
        let factor: Double = switch match.2 {
        case "in": 96
        case "cm": 96 / 2.54
        case "mm": 96 / 25.4
        case "q": 96 / 101.6
        case "pt": 96 / 72
        case "pc": 16
        default: 1
        }
        return number * factor
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> Surface {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.allowsMagnification = false
        view.setValue(false, forKey: "drawsBackground")
        return Surface(webView: view)
    }

    func updateNSView(_ surface: Surface, context: Context) {
        let view = surface.webView
        if view.frame.size != renderSize { view.setFrameSize(renderSize) }
        context.coordinator.onReadyChange = onReadyChange
        context.coordinator.update(view, svg: svg, crop: crop)
    }

    static func dismantleNSView(_ surface: Surface, coordinator: Coordinator) {
        coordinator.invalidate()
        surface.webView.navigationDelegate = nil
        surface.webView.stopLoading()
    }

    final class Surface: NSView {
        let webView: WKWebView

        init(webView: WKWebView) {
            self.webView = webView
            super.init(frame: .zero)
            // Keep SwiftUI's animated, pixel-aligned frame from resizing the web content.
            autoresizesSubviews = false
            addSubview(webView)
        }

        required init?(coder: NSCoder) { nil }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        private struct Request: Equatable {
            let svg: String
            let crop: CGRect?

            var imageStyle: String {
                guard let crop else { return "" }
                // Map the input bounds inside the model canvas onto the preview viewport.
                let width = 100 / crop.width, height = 100 / crop.height
                return "width: \(width)%; height: \(height)%; left: \(-crop.minX * width)%; top: \(-crop.minY * height)%; object-fit: fill;"
            }
        }

        private static let contentWorld = WKContentWorld.world(name: "SVGPreview")
        private static let updatePage = """
            const artwork = document.getElementById('artwork');
            if (imageData !== null) {
                const image = new Image();
                image.alt = '';
                image.src = 'data:image/svg+xml;base64,' + imageData;
                await image.decode();
                artwork.replaceChildren(image);
            }
            if (artwork.firstElementChild) artwork.firstElementChild.style.cssText = imageStyle;
            """

        private var latest: Request?
        private var submitted: Request?
        private var displayedSVG: String?
        private var navigation: WKNavigation?
        private var isReady = false
        private var isRendering = false
        private var recovered = false
        var onReadyChange: ((Bool) -> Void)?

        func update(_ view: WKWebView, svg: String, crop: CGRect?) {
            let request = Request(svg: svg, crop: crop)
            guard request != latest else { return }
            latest = request
            if navigation == nil {
                loadPage(in: view)
            } else {
                renderNext(in: view)
            }
        }

        func invalidate() {
            navigation = nil
            latest = nil
            submitted = nil
            displayedSVG = nil
            isReady = false
            isRendering = false
            onReadyChange = nil
        }

        private func loadPage(in view: WKWebView) {
            isReady = false
            isRendering = false
            submitted = nil
            navigation = view.loadHTMLString("""
                <!doctype html>
                <html><head><meta charset="utf-8">
                <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
                <style>
                  html,body,#artwork { margin: 0; width: 100%; height: 100%; overflow: hidden; }
                  img { position: absolute; inset: 0 auto auto 0; width: 100%; height: 100%; object-fit: contain; }
                </style></head><body><div id="artwork"></div></body></html>
                """, baseURL: nil)
        }

        private func renderNext(in view: WKWebView) {
            guard let navigation, isReady, !isRendering, let latest, latest != submitted else { return }
            var arguments: [String: Any] = ["imageData": NSNull(), "imageStyle": latest.imageStyle]
            if latest.svg != displayedSVG {
                arguments["imageData"] = Data(latest.svg.utf8).base64EncodedString()
            }
            // Keep one render in flight. Updates replace the pending request while it decodes.
            submitted = latest
            isRendering = true
            view.callAsyncJavaScript(Self.updatePage, arguments: arguments, in: nil, in: Self.contentWorld) { [weak self, weak view] result in
                guard let self, let view, self.navigation === navigation else { return }
                if case .success = result {
                    let firstFrame = self.displayedSVG == nil
                    self.displayedSVG = latest.svg
                    if firstFrame { self.onReadyChange?(true) }
                }
                self.isRendering = false
                self.renderNext(in: view)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let navigation, navigation === self.navigation else { return }
            isReady = true
            renderNext(in: webView)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard navigation != nil, latest != nil else { return }
            navigation = nil
            if displayedSVG != nil {
                displayedSVG = nil
                onReadyChange?(false)
            }
            if !recovered {
                recovered = true
                loadPage(in: webView)
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            action.targetFrame?.isMainFrame == true && action.request.url?.absoluteString == "about:blank" ? .allow : .cancel
        }
    }
}
