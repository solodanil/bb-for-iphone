import SwiftUI
import WebKit

/// Готовый рисунок схемы Mermaid и его размер в точках.
struct Diagram: Identifiable, Equatable {
    let id = UUID()
    let svg: String
    let size: CGSize

    init?(_ body: [String: Any]) {
        guard let svg = body["svg"] as? String, !svg.isEmpty,
              let width = (body["width"] as? NSNumber)?.doubleValue, let height = (body["height"] as? NSNumber)?.doubleValue, width > 0, height > 0 else { return nil }
        self.svg = svg
        size = CGSize(width: width, height: height)
    }

    /// Маленькую схему не растягиваем на весь экран: крупнее этого она выглядит грубо.
    static let largestFit = 2.0

    /// Страница со схемой, вписанной в экран. Масштабом занимается сам WebKit, поэтому линии и текст остаются чёткими.
    func page(styles: String, isDark: Bool) -> String {
        """
        <!doctype html><html\(isDark ? " class=\"dark\"" : "")><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, minimum-scale=1, maximum-scale=10, viewport-fit=cover">
        <style>\(styles)</style><style>
        html, body { height: 100%; background: var(--background); touch-action: manipulation; -webkit-user-select: none; }
        body { box-sizing: border-box; padding: calc(env(safe-area-inset-top) + 12px) 12px calc(env(safe-area-inset-bottom) + 12px); }
        #diagram { height: 100%; display: grid; grid-template: 100% / 100%; place-items: center; }
        #diagram > svg { display: block; width: min(100%, \(size.width * Self.largestFit)px) !important; height: min(100%, \(size.height * Self.largestFit)px) !important; max-width: none !important; }
        </style></head><body><div id="diagram">\(svg)</div></body></html>
        """
    }

    /// До какого масштаба приближает двойное касание: подписи становятся чуть крупнее обычного текста схемы.
    func closeUp(in screen: CGSize) -> CGFloat {
        let fit = min(screen.width / size.width, screen.height / size.height, Self.largestFit)
        return max(2, 1.25 / fit)
    }
}

/// Схема на весь экран: щипок и двойное касание приближают, палец двигает.
struct DiagramView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    let diagram: Diagram
    let open: (URL) -> Void

    var body: some View {
        NavigationStack {
            DiagramSurface(diagram: diagram, isDark: scheme == .dark) {
                open($0)
                dismiss()
            }
            .ignoresSafeArea()
            .background(BBColor.background)
            .navigationTitle("Схема")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
        }
        .tint(BBColor.text)
    }
}

private struct DiagramSurface: UIViewRepresentable {
    let diagram: Diagram
    let isDark: Bool
    let open: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(diagram: diagram, open: open) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // Здесь только рисунок: скриптам из него работать незачем.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.showsVerticalScrollIndicator = false
        web.scrollView.showsHorizontalScrollIndicator = false
        web.allowsLinkPreview = false
        web.navigationDelegate = context.coordinator
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.zoom))
        tap.numberOfTapsRequired = 2
        tap.delegate = context.coordinator
        web.addGestureRecognizer(tap)
        let styles = Bundle.main.url(forResource: "card", withExtension: "css").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        web.loadHTMLString(diagram.page(styles: styles, isDark: isDark), baseURL: nil)
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, UIGestureRecognizerDelegate {
        private let diagram: Diagram
        private let open: (URL) -> Void

        init(diagram: Diagram, open: @escaping (URL) -> Void) {
            self.diagram = diagram
            self.open = open
        }

        @objc func zoom(_ tap: UITapGestureRecognizer) {
            guard let scroll = (tap.view as? WKWebView)?.scrollView else { return }
            guard scroll.zoomScale < scroll.minimumZoomScale * 1.05 else { return scroll.setZoomScale(scroll.minimumZoomScale, animated: true) }
            let scale = min(diagram.closeUp(in: scroll.bounds.size), scroll.maximumZoomScale)
            let point = tap.location(in: scroll), size = CGSize(width: scroll.bounds.width / scale, height: scroll.bounds.height / scale)
            scroll.zoom(to: CGRect(x: point.x / scroll.zoomScale - size.width / 2, y: point.y / scroll.zoomScale - size.height / 2, width: size.width, height: size.height), animated: true)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated else { return action.request.url?.scheme == "about" ? .allow : .cancel }
            if let url = action.request.url { open(url) }
            return .cancel
        }
    }
}
