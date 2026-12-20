import Observation
import SwiftUI
import UIKit
import WebKit

/// Navegador de Xtrafondos dentro de la app.
///
/// Xtrafondos no tiene API y protege su web con la verificación de Cloudflare
/// («Just a moment…»), que bloquea a cualquier programa que no sea un navegador.
/// Por eso no se leen sus listas en segundo plano: se navega la web tal cual
/// (categorías, Vertical/Horizontal, búsqueda) y desde la página de un fondo
/// se manda la imagen al editor de recorte.
@MainActor
@Observable
final class XtrafondosBrowser: NSObject {
    static let home = URL(string: "https://www.xtrafondos.com/")!

    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isLoading = false
    private(set) var progress = 0.0
    private(set) var currentURL: URL?
    private(set) var isPicking = false

    /// Se llama cuando hay una imagen lista para el editor.
    @ObservationIgnored var onPicked: ((EditableImage) -> Void)?
    @ObservationIgnored var onError: ((String) -> Void)?

    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var started = false

    @ObservationIgnored lazy var webView: WKWebView = {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = true
        view.navigationDelegate = self
        view.uiDelegate = self
        observations = [
            view.observe(\.canGoBack) { [weak self] v, _ in MainActor.assumeIsolated { self?.canGoBack = v.canGoBack } },
            view.observe(\.canGoForward) { [weak self] v, _ in MainActor.assumeIsolated { self?.canGoForward = v.canGoForward } },
            view.observe(\.isLoading) { [weak self] v, _ in MainActor.assumeIsolated { self?.isLoading = v.isLoading } },
            view.observe(\.estimatedProgress) { [weak self] v, _ in
                MainActor.assumeIsolated { self?.progress = v.estimatedProgress }
            },
            view.observe(\.url) { [weak self] v, _ in MainActor.assumeIsolated { self?.currentURL = v.url } },
        ]
        return view
    }()

    /// Páginas de un fondo concreto: `/wallpaper/vertical/12641-spider-man….html`.
    var isWallpaperPage: Bool {
        currentURL?.path.contains("/wallpaper/") ?? false
    }

    func startIfNeeded() {
        guard !started else { return }
        started = true
        webView.load(URLRequest(url: Self.home))
    }

    func goHome() { webView.load(URLRequest(url: Self.home)) }

    // MARK: - Elegir el fondo de la página

    /// Busca en la página la imagen a máxima resolución y la abre en el editor.
    func pickFromPage() {
        guard !isPicking else { return }
        isPicking = true
        Task {
            defer { isPicking = false }
            do {
                let found = try await candidates()
                var best: (image: CGImage, url: URL)?
                for url in found.urls {
                    guard let image = try? await loadImage(at: url) else { continue }
                    if best == nil || image.width * image.height > best!.image.width * best!.image.height {
                        best = (image, url)
                    }
                    // Con una imagen más alta que la pantalla ya no hace falta probar más.
                    if image.height >= 2400 { break }
                }
                guard let best else { throw PickError.notFound }
                open(best.image, title: found.title)
            } catch {
                onError?(error.localizedDescription)
            }
        }
    }

    enum PickError: LocalizedError {
        case notFound
        var errorDescription: String? {
            "No encontré la imagen en esta página. Abre un fondo concreto o toca su botón de descarga."
        }
    }

    private struct Candidates: Decodable {
        var urls: [URL]
        var title: String
    }

    /// Enlaces a imágenes de la página (los de descarga primero) y la imagen más grande que se ve.
    private func candidates() async throws -> Candidates {
        let script = """
        (() => {
          const isImage = (u) => /\\.(jpe?g|png|webp)(\\?|#|$)/i.test(u);
          const links = [...document.querySelectorAll('a[href]')]
            .map(a => ({ href: a.href, text: (a.textContent || '') + ' ' + (a.getAttribute('download') !== null ? 'download' : '') }))
            .filter(l => isImage(l.href));
          links.sort((a, b) => (/descarg|download|original/i.test(b.text) ? 1 : 0) - (/descarg|download|original/i.test(a.text) ? 1 : 0));
          const imgs = [...document.images]
            .filter(i => i.naturalWidth > 0)
            .sort((a, b) => b.naturalWidth * b.naturalHeight - a.naturalWidth * a.naturalHeight)
            .slice(0, 2)
            .map(i => i.currentSrc || i.src);
          const urls = [...new Set([...links.map(l => l.href), ...imgs])].slice(0, 6);
          return JSON.stringify({ urls, title: document.title || 'Xtrafondos' });
        })()
        """
        guard let json = try await webView.evaluateJavaScript(script) as? String,
              let data = json.data(using: .utf8) else { throw PickError.notFound }
        let result = try JSONDecoder().decode(Candidates.self, from: data)
        guard !result.urls.isEmpty else { throw PickError.notFound }
        return result
    }

    // MARK: - Descargas

    /// Descarga una imagen con la misma sesión que el navegador (cookies y verificación incluidas).
    private func loadImage(at url: URL) async throws -> CGImage {
        if let data = try? await fetchInPage(url), let image = try? await ImageDownloader.decode(data) {
            return image
        }
        let data = try await fetchNatively(url)
        return try await ImageDownloader.decode(data)
    }

    /// Pide la imagen desde la propia página: así viaja con las cookies de la verificación.
    private func fetchInPage(_ url: URL) async throws -> Data? {
        let body = """
        try {
          const r = await fetch(url, { credentials: 'include' });
          if (!r.ok) return null;
          const b = await r.blob();
          if (!b.type.startsWith('image/')) return null;
          return await new Promise(res => {
            const fr = new FileReader();
            fr.onload = () => res(fr.result);
            fr.onerror = () => res(null);
            fr.readAsDataURL(b);
          });
        } catch (e) { return null; }
        """
        let result = try await webView.callAsyncJavaScript(body, arguments: ["url": url.absoluteString],
                                                           in: nil, contentWorld: .defaultClient)
        guard let dataURL = result as? String, let comma = dataURL.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...]))
    }

    /// Si la imagen está en otro dominio, la descarga la app con las cookies del navegador.
    private func fetchNatively(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        for (field, value) in HTTPCookie.requestHeaderFields(with: cookies.filter { cookie in
            guard let host = url.host else { return false }
            let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
            return host == domain || host.hasSuffix("." + domain)
        }) {
            request.setValue(value, forHTTPHeaderField: field)
        }
        if let agent = try? await webView.evaluateJavaScript("navigator.userAgent") as? String {
            request.setValue(agent, forHTTPHeaderField: "User-Agent")
        }
        if let page = currentURL { request.setValue(page.absoluteString, forHTTPHeaderField: "Referer") }
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw PickError.notFound
        }
        return data
    }

    /// Imagen que la web intentó abrir o descargar (p. ej. su botón «Descargar»).
    private func pickDirect(_ url: URL) {
        guard !isPicking else { return }
        isPicking = true
        Task {
            defer { isPicking = false }
            do {
                let image = try await loadImage(at: url)
                open(image, title: webView.title ?? "Xtrafondos")
            } catch {
                onError?("No se pudo descargar ese fondo. Inténtalo de nuevo.")
            }
        }
    }

    private func open(_ image: CGImage, title: String) {
        let clean = title
            .replacingOccurrences(of: #"\s*[-|–]\s*Xtrafondos.*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        onPicked?(EditableImage(preview: image, title: clean.isEmpty ? "Xtrafondos" : clean,
                                sourceURL: currentURL?.absoluteString, loadFull: nil))
    }

    private static func isXtrafondos(_ url: URL?) -> Bool {
        guard let host = url?.host?.lowercased() else { return false }
        return host == "xtrafondos.com" || host.hasSuffix(".xtrafondos.com")
    }
}

extension XtrafondosBrowser: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        let url = navigationAction.request.url
        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        // Dentro de la app solo se navega por Xtrafondos (y la verificación de Cloudflare).
        // Los enlaces que tocas hacia otras webs se abren en Safari; las redirecciones de anuncios se ignoran.
        if isMainFrame, let url, ["http", "https"].contains(url.scheme ?? ""),
           !Self.isXtrafondos(url), url.host != "challenges.cloudflare.com" {
            if navigationAction.navigationType == .linkActivated { _ = await UIApplication.shared.open(url) }
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        // El botón de descarga de la web abre la imagen o la descarga: la llevamos al editor.
        let mime = navigationResponse.response.mimeType ?? ""
        if navigationResponse.isForMainFrame, let url = navigationResponse.response.url,
           mime.hasPrefix("image/") || !navigationResponse.canShowMIMEType {
            if mime.hasPrefix("image/") || ["jpg", "jpeg", "png", "webp"].contains(url.pathExtension.lowercased()) {
                pickDirect(url)
            }
            return .cancel
        }
        return .allow
    }

    /// Enlaces que piden ventana nueva: se abren en la misma vista si son de Xtrafondos.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, Self.isXtrafondos(navigationAction.request.url) {
            webView.load(navigationAction.request)
        }
        return nil
    }
}

// MARK: - Vista

struct XtrafondosBrowserView: View {
    let browser: XtrafondosBrowser

    var body: some View {
        WebViewContainer(webView: browser.webView)
            .overlay(alignment: .top) {
                if browser.isLoading {
                    ProgressView(value: browser.progress)
                        .progressViewStyle(.linear)
                        .tint(.accentColor)
                }
            }
            .safeAreaInset(edge: .bottom) { bar }
            .onAppear { browser.startIfNeeded() }
    }

    private var bar: some View {
        HStack(spacing: 18) {
            Button { browser.webView.goBack() } label: { Image(systemName: "chevron.backward") }
                .disabled(!browser.canGoBack)
            Button { browser.webView.goForward() } label: { Image(systemName: "chevron.forward") }
                .disabled(!browser.canGoForward)
            Button { browser.goHome() } label: { Image(systemName: "house") }

            Spacer(minLength: 8)

            Button { browser.pickFromPage() } label: {
                if browser.isPicking {
                    ProgressView().tint(.white)
                        .frame(minWidth: 120)
                } else {
                    Label("Usar este fondo", systemImage: "crop")
                        .font(.subheadline.weight(.semibold))
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!browser.isWallpaperPage || browser.isPicking)
        }
        .font(.title3)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar, in: Capsule())
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }
}

private struct WebViewContainer: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
