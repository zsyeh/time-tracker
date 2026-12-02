import SwiftUI
import WebKit

/// 100% offline Markdown + KaTeX math renderer backed by the compact bundled KaTeX assets (~604 KB).
/// Automatically adapts to Light/Dark mode, system typography, zoom scale, pinch-to-zoom,
/// and dynamic content height reporting without network calls.
public struct KaTeXMarkdownView: UIViewRepresentable {
    public let markdown: String
    public var fontSize: CGFloat = 15
    public var mathStyle: String = "classic"
    public var zoomScale: CGFloat = 1.0
    public var enablePinchZoom: Bool = false
    public var onContentHeightChange: ((CGFloat) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme

    public init(
        markdown: String,
        fontSize: CGFloat = 15,
        mathStyle: String = "classic",
        zoomScale: CGFloat = 1.0,
        enablePinchZoom: Bool = false,
        onContentHeightChange: ((CGFloat) -> Void)? = nil
    ) {
        self.markdown = markdown
        self.fontSize = fontSize
        self.mathStyle = mathStyle
        self.zoomScale = zoomScale
        self.enablePinchZoom = enablePinchZoom
        self.onContentHeightChange = onContentHeightChange
    }

    public func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.dataDetectorTypes = []
        let proxy = WeakScriptMessageHandler(delegate: context.coordinator)
        config.userContentController.add(proxy, name: Coordinator.heightMessageName)

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        applyScrollZoomConfig(to: webView)
        return webView
    }

    public func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onContentHeightChange = onContentHeightChange
        applyScrollZoomConfig(to: webView)

        let isDark = colorScheme == .dark
        let clampedZoom = Self.clampedZoom(zoomScale)
        let effectiveFontSize = max(10, fontSize * clampedZoom)
        let contentKey = "\(isDark)-\(mathStyle)-\(enablePinchZoom)-\(markdown.hashValue)"
        let sizeKey = String(format: "%.2f", effectiveFontSize)

        if context.coordinator.lastContentKey == contentKey {
            if context.coordinator.lastSizeKey != sizeKey {
                context.coordinator.lastSizeKey = sizeKey
                let js = """
                (function(){
                  document.body.style.fontSize = '\(sizeKey)px';
                  if (typeof window.__katexPostHeight === 'function') {
                    requestAnimationFrame(window.__katexPostHeight);
                  }
                })();
                """
                webView.evaluateJavaScript(js, completionHandler: nil)
            }
            return
        }

        context.coordinator.lastContentKey = contentKey
        context.coordinator.lastSizeKey = sizeKey
        context.coordinator.lastReportedHeight = 0

        let katexDir = Bundle.main.resourceURL?.appendingPathComponent("KaTeX", isDirectory: true)
        let html = Self.buildHTML(
            markdown: markdown,
            isDark: isDark,
            fontSize: effectiveFontSize,
            mathStyle: mathStyle,
            enablePinchZoom: enablePinchZoom
        )
        webView.loadHTMLString(html, baseURL: katexDir ?? Bundle.main.resourceURL)
    }

    public static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Coordinator.heightMessageName)
        webView.navigationDelegate = nil
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    private func applyScrollZoomConfig(to webView: WKWebView) {
        if enablePinchZoom {
            webView.scrollView.isScrollEnabled = true
            webView.scrollView.minimumZoomScale = 0.65
            webView.scrollView.maximumZoomScale = 3.2
            webView.scrollView.bouncesZoom = true
        } else {
            webView.scrollView.minimumZoomScale = 1.0
            webView.scrollView.maximumZoomScale = 1.0
            webView.scrollView.bouncesZoom = false
        }
    }

    private static func clampedZoom(_ raw: CGFloat) -> CGFloat {
        max(0.6, min(3.2, raw))
    }

    // MARK: - Weak Proxy to Prevent WKUserContentController Retain Cycles

    @MainActor
    private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
        weak var delegate: WKScriptMessageHandler?

        init(delegate: WKScriptMessageHandler) {
            self.delegate = delegate
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            delegate?.userContentController(userContentController, didReceive: message)
        }
    }

    // MARK: - Coordinator

    @MainActor
    public final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        static let heightMessageName = "katexContentHeight"

        var lastContentKey: String = ""
        var lastSizeKey: String = ""
        var lastReportedHeight: CGFloat = 0
        var onContentHeightChange: ((CGFloat) -> Void)?

        public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == Self.heightMessageName else { return }
            let rawHeight: CGFloat?
            if let num = message.body as? NSNumber {
                rawHeight = CGFloat(num.doubleValue)
            } else if let dbl = message.body as? Double {
                rawHeight = CGFloat(dbl)
            } else {
                rawHeight = nil
            }
            guard let height = rawHeight, height.isFinite, height > 0 else { return }
            let rounded = ceil(height)
            if abs(rounded - lastReportedHeight) > 0.5 {
                lastReportedHeight = rounded
                onContentHeightChange?(rounded)
            }
        }

        public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.evaluateJavaScript(
                "if (typeof window.__katexPostHeight === 'function') { window.__katexPostHeight(); }",
                completionHandler: nil
            )
        }
    }

    // MARK: - Offline HTML Builder

    private static func buildHTML(
        markdown: String,
        isDark: Bool,
        fontSize: CGFloat,
        mathStyle: String,
        enablePinchZoom: Bool
    ) -> String {
        let textColor = isDark ? "#F2F2F7" : "#1C1C1E"
        let secondaryColor = isDark ? "#AEAEB2" : "#636366"
        let codeBg = isDark ? "rgba(255,255,255,0.08)" : "rgba(0,0,0,0.05)"
        let borderColor = isDark ? "rgba(255,255,255,0.14)" : "rgba(0,0,0,0.12)"
        let mathAccent = mathStyle == "blueprint" ? "#0A84FF" : textColor
        let viewportMeta = enablePinchZoom
            ? "width=device-width, initial-scale=1.0, minimum-scale=0.65, maximum-scale=3.2, user-scalable=yes"
            : "width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no"
        let fontPx = String(format: "%.2f", fontSize)

        let escapedJSON: String
        if let data = try? JSONSerialization.data(withJSONObject: [markdown]),
           let str = String(data: data, encoding: .utf8) {
            escapedJSON = str
        } else {
            escapedJSON = "[\"\"]"
        }

        return """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8" />
          <meta name="viewport" content="\(viewportMeta)" />
          <link rel="stylesheet" href="katex.min.css" />
          <style>
            :root { color-scheme: \(isDark ? "dark" : "light"); }
            html, body { height: auto; }
            body {
              margin: 0;
              padding: 4px 2px 16px 2px;
              font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif;
              font-size: \(fontPx)px;
              line-height: 1.65;
              color: \(textColor);
              background: transparent;
              word-wrap: break-word;
              -webkit-text-size-adjust: 100%;
            }
            h1, h2, h3, h4 { margin: 1.0em 0 0.45em; font-weight: 600; line-height: 1.3; }
            h1 { font-size: 1.35em; }
            h2 { font-size: 1.2em; }
            h3 { font-size: 1.08em; }
            p { margin: 0.55em 0; }
            blockquote {
              margin: 0.7em 0;
              padding: 0.4em 0.9em;
              border-left: 3px solid \(borderColor);
              color: \(secondaryColor);
            }
            code {
              font-family: ui-monospace, "SF Mono", Menlo, monospace;
              font-size: 0.9em;
              background: \(codeBg);
              padding: 2px 5px;
              border-radius: 5px;
            }
            pre {
              background: \(codeBg);
              padding: 10px 12px;
              border-radius: 10px;
              overflow-x: auto;
            }
            pre code { background: transparent; padding: 0; }
            table { border-collapse: collapse; width: 100%; margin: 0.8em 0; font-size: 0.94em; }
            th, td { border: 1px solid \(borderColor); padding: 6px 8px; text-align: left; }
            th { background: \(codeBg); font-weight: 600; }
            ul, ol { padding-left: 1.35em; margin: 0.5em 0; }
            .katex { color: \(mathAccent); }
            .katex-display { overflow-x: auto; overflow-y: hidden; padding: 4px 0; }
          </style>
        </head>
        <body>
          <div id="root"></div>
          <script src="katex.min.js"></script>
          <script src="auto-render.min.js"></script>
          <script>
            (function() {
              const raw = (\(escapedJSON))[0] || "";
              function esc(s) {
                return s.replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;");
              }
              function renderSimpleMarkdown(md) {
                const lines = md.replace(/\\r\\n/g, "\\n").split("\\n");
                let html = "";
                let inCode = false;
                let inList = false;
                for (let i = 0; i < lines.length; i++) {
                  const line = lines[i];
                  if (line.trim().startsWith("```")) {
                    if (inList) { html += "</ul>"; inList = false; }
                    html += inCode ? "</code></pre>" : "<pre><code>";
                    inCode = !inCode;
                    continue;
                  }
                  if (inCode) { html += esc(line) + "\\n"; continue; }
                  if (/^#{1,4}\\s+/.test(line)) {
                    if (inList) { html += "</ul>"; inList = false; }
                    const level = line.match(/^(#+)/)[1].length;
                    html += "<h" + level + ">" + inlineFmt(line.replace(/^#+\\s+/, "")) + "</h" + level + ">";
                  } else if (/^[-*]\\s+/.test(line.trim())) {
                    if (!inList) { html += "<ul>"; inList = true; }
                    html += "<li>" + inlineFmt(line.trim().replace(/^[-*]\\s+/, "")) + "</li>";
                  } else if (/^>\\s?/.test(line.trim())) {
                    if (inList) { html += "</ul>"; inList = false; }
                    html += "<blockquote>" + inlineFmt(line.trim().replace(/^>\\s?/, "")) + "</blockquote>";
                  } else if (line.trim() === "") {
                    if (inList) { html += "</ul>"; inList = false; }
                  } else {
                    if (inList) { html += "</ul>"; inList = false; }
                    html += "<p>" + inlineFmt(line) + "</p>";
                  }
                }
                if (inList) html += "</ul>";
                if (inCode) html += "</code></pre>";
                return html;
              }
              function inlineFmt(s) {
                let out = esc(s);
                out = out.replace(/\\*\\*(.+?)\\*\\*/g, "<strong>$1</strong>");
                out = out.replace(/`([^`]+)`/g, "<code>$1</code>");
                return out;
              }
              const root = document.getElementById("root");
              root.innerHTML = renderSimpleMarkdown(raw);
              if (typeof renderMathInElement === "function") {
                renderMathInElement(root, {
                  delimiters: [
                    { left: "$$", right: "$$", display: true },
                    { left: "\\\\[", right: "\\\\]", display: true },
                    { left: "$", right: "$", display: false },
                    { left: "\\\\(", right: "\\\\)", display: false }
                  ],
                  throwOnError: false
                });
              }

              function postHeight() {
                try {
                  const handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(Coordinator.heightMessageName);
                  if (!handler) return;
                  const docH = Math.ceil(document.documentElement.scrollHeight || 0);
                  const rootRectH = root ? Math.ceil(root.getBoundingClientRect().height + 20) : docH;
                  const rootScrollH = root ? Math.ceil(root.scrollHeight + 20) : docH;
                  const measured = Math.max(rootRectH, rootScrollH);
                  const finalHeight = Math.max(24, measured > 20 ? measured : docH);
                  handler.postMessage(finalHeight);
                } catch (e) {}
              }
              window.__katexPostHeight = postHeight;

              postHeight();
              requestAnimationFrame(postHeight);
              setTimeout(postHeight, 120);
              if (document.fonts && document.fonts.ready) {
                document.fonts.ready.then(postHeight);
              }
              if (typeof ResizeObserver !== "undefined" && root) {
                const ro = new ResizeObserver(function() {
                  requestAnimationFrame(postHeight);
                });
                ro.observe(root);
              }
              window.addEventListener("load", postHeight);
            })();
          </script>
        </body>
        </html>
        """
    }
}
