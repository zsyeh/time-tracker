import SwiftUI
import WebKit

/// 100% offline Markdown + KaTeX math renderer backed by the compact bundled KaTeX assets (~604 KB).
/// Automatically adapts to Light/Dark mode, system typography, and formula theme without network calls.
public struct KaTeXMarkdownView: UIViewRepresentable {
    public let markdown: String
    public var fontSize: CGFloat = 15
    public var mathStyle: String = "classic"
    @Environment(\.colorScheme) private var colorScheme

    public init(markdown: String, fontSize: CGFloat = 15, mathStyle: String = "classic") {
        self.markdown = markdown
        self.fontSize = fontSize
        self.mathStyle = mathStyle
    }

    public func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.dataDetectorTypes = []
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        return webView
    }

    public func updateUIView(_ webView: WKWebView, context: Context) {
        let isDark = colorScheme == .dark
        let key = "\(isDark)-\(fontSize)-\(mathStyle)-\(markdown.hashValue)"
        if context.coordinator.lastKey == key { return }
        context.coordinator.lastKey = key

        let katexDir = Bundle.main.resourceURL?.appendingPathComponent("KaTeX", isDirectory: true)
        let html = Self.buildHTML(markdown: markdown, isDark: isDark, fontSize: fontSize, mathStyle: mathStyle)
        webView.loadHTMLString(html, baseURL: katexDir ?? Bundle.main.resourceURL)
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public final class Coordinator {
        var lastKey: String = ""
    }

    public static func buildHTML(markdown: String, isDark: Bool, fontSize: CGFloat, mathStyle: String, reportHeight: Bool = false) -> String {
        let textColor = isDark ? "#F2F2F7" : "#1C1C1E"
        let secondaryColor = isDark ? "#AEAEB2" : "#636366"
        let codeBg = isDark ? "rgba(255,255,255,0.08)" : "rgba(0,0,0,0.05)"
        let borderColor = isDark ? "rgba(255,255,255,0.14)" : "rgba(0,0,0,0.12)"
        let mathAccent = mathStyle == "blueprint" ? "#0A84FF" : textColor

        let escapedJSON: String
        if let data = try? JSONSerialization.data(withJSONObject: [markdown]),
           let str = String(data: data, encoding: .utf8) {
            escapedJSON = str
        } else {
            escapedJSON = "[\"\"]"
        }

        let bodyPadding = reportHeight ? "2px 0 6px 0" : "4px 2px 16px 2px"
        let heightReporterJS = reportHeight ? """
              function postHeight() {
                const h = Math.ceil(Math.max(root.scrollHeight, root.getBoundingClientRect().height) + 8);
                if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.katexHeight) {
                  window.webkit.messageHandlers.katexHeight.postMessage(h);
                }
              }
              postHeight();
              setTimeout(postHeight, 60);
              setTimeout(postHeight, 220);
              if (typeof ResizeObserver === "function") {
                const ro = new ResizeObserver(postHeight);
                ro.observe(root);
              }
              window.addEventListener("load", postHeight);
        """ : ""

        return """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8" />
          <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=3.0" />
          <link rel="stylesheet" href="katex.min.css" />
          <style>
            :root { color-scheme: \(isDark ? "dark" : "light"); }
            html, body {
              margin: 0;
              padding: 0;
              background: transparent;
            }
            body {
              padding: \(bodyPadding);
              font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif;
              font-size: \(Int(fontSize))px;
              line-height: 1.62;
              color: \(textColor);
              word-wrap: break-word;
              overflow-wrap: anywhere;
            }
            #root > :first-child { margin-top: 0; }
            #root > :last-child { margin-bottom: 0; }
            h1, h2, h3, h4 { margin: 0.9em 0 0.4em; font-weight: 600; line-height: 1.3; }
            h1 { font-size: 1.3em; }
            h2 { font-size: 1.18em; }
            h3 { font-size: 1.06em; }
            p { margin: 0.45em 0; }
            blockquote {
              margin: 0.6em 0;
              padding: 0.35em 0.85em;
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
            table { border-collapse: collapse; width: 100%; margin: 0.7em 0; font-size: 0.93em; }
            th, td { border: 1px solid \(borderColor); padding: 6px 8px; text-align: left; }
            th { background: \(codeBg); font-weight: 600; }
            ul, ol { padding-left: 1.35em; margin: 0.45em 0; }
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
              \(heightReporterJS)
            })();
          </script>
        </body>
        </html>
        """
    }
}

/// Auto-sizing Markdown + KaTeX view that expands to its full rendered content height inside a ScrollView
/// so multi-line grading commentary and formulas are never clipped or trapped in nested scrolling.
public struct AutoHeightKaTeXMarkdownView: View {
    public let markdown: String
    public var fontSize: CGFloat = 14
    public var mathStyle: String = "classic"

    @State private var contentHeight: CGFloat = 32

    public init(markdown: String, fontSize: CGFloat = 14, mathStyle: String = "classic") {
        self.markdown = markdown
        self.fontSize = fontSize
        self.mathStyle = mathStyle
    }

    public var body: some View {
        AutoHeightKaTeXWebView(
            markdown: markdown,
            fontSize: fontSize,
            mathStyle: mathStyle,
            contentHeight: $contentHeight
        )
        .frame(height: max(24, contentHeight))
    }
}

private struct AutoHeightKaTeXWebView: UIViewRepresentable {
    let markdown: String
    let fontSize: CGFloat
    let mathStyle: String
    @Binding var contentHeight: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.dataDetectorTypes = []
        let proxy = WeakHeightMessageProxy(coordinator: context.coordinator)
        config.userContentController.add(proxy, name: "katexHeight")

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.showsVerticalScrollIndicator = false
        webView.scrollView.showsHorizontalScrollIndicator = false
        webView.navigationDelegate = context.coordinator
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.onHeightChange = { newHeight in
            if abs(contentHeight - newHeight) > 1.0 {
                DispatchQueue.main.async {
                    contentHeight = newHeight
                }
            }
        }
        let isDark = colorScheme == .dark
        let key = "\(isDark)-\(fontSize)-\(mathStyle)-\(markdown.hashValue)"
        if context.coordinator.lastKey == key { return }
        context.coordinator.lastKey = key

        let katexDir = Bundle.main.resourceURL?.appendingPathComponent("KaTeX", isDirectory: true)
        let html = KaTeXMarkdownView.buildHTML(
            markdown: markdown,
            isDark: isDark,
            fontSize: fontSize,
            mathStyle: mathStyle,
            reportHeight: true
        )
        webView.loadHTMLString(html, baseURL: katexDir ?? Bundle.main.resourceURL)
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "katexHeight")
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastKey: String = ""
        var onHeightChange: ((CGFloat) -> Void)?

        func handleHeightMessage(_ value: Any) {
            if let num = value as? NSNumber {
                let h = CGFloat(truncating: num)
                if h.isFinite && h > 8 {
                    onHeightChange?(h)
                }
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.evaluateJavaScript("Math.ceil((document.getElementById('root')?.scrollHeight || document.body.scrollHeight || 24) + 8)") { [weak self] result, _ in
                if let num = result as? NSNumber {
                    let h = CGFloat(truncating: num)
                    if h.isFinite && h > 8 {
                        self?.onHeightChange?(h)
                    }
                }
            }
        }
    }

    private final class WeakHeightMessageProxy: NSObject, WKScriptMessageHandler {
        weak var coordinator: Coordinator?
        init(coordinator: Coordinator) { self.coordinator = coordinator }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            coordinator?.handleHeightMessage(message.body)
        }
    }
}

/// Fast, never-truncating multi-line text renderer for exam grading notes & AI commentary.
/// Uses native SwiftUI Text (zero WebView overhead, 120fps scroll) for plain/inline-markdown text,
/// and seamlessly upgrades to AutoHeightKaTeXMarkdownView whenever LaTeX math, tables, or fenced code appear.
public struct RichGradingTextView: View {
    public let text: String
    public var fontSize: CGFloat = 14
    public var foregroundStyle: Color = .primary

    public init(text: String, fontSize: CGFloat = 14, foregroundStyle: Color = .primary) {
        self.text = text
        self.fontSize = fontSize
        self.foregroundStyle = foregroundStyle
    }

    public static func needsKaTeXWebView(_ text: String) -> Bool {
        text.contains("$")
            || text.contains("\\(")
            || text.contains("\\[")
            || text.contains("```")
            || text.contains("|---")
    }

    public var body: some View {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            EmptyView()
        } else if Self.needsKaTeXWebView(trimmed) {
            AutoHeightKaTeXMarkdownView(markdown: trimmed, fontSize: fontSize)
        } else if let attributed = try? AttributedString(
            markdown: trimmed,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace,
                failurePolicy: .returnPartiallyParsedIfPossible
            )
        ) {
            Text(attributed)
                .font(.system(size: fontSize))
                .foregroundStyle(foregroundStyle)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        } else {
            Text(trimmed)
                .font(.system(size: fontSize))
                .foregroundStyle(foregroundStyle)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
    }
}
