import SwiftUI
import WebKit

/// An AI reply, formatted: Markdown (headings, lists, bold, code, tables) and maths in LaTeX ($…$, $$…$$, \(…\), \[…\])
/// typeset with KaTeX. Grows to fit; updates in place while the reply streams in. Without a connection it shows
/// the text plainly.
struct RichText: UIViewRepresentable {
    let text: String
    @Environment(\.colorScheme) var scheme
    @State private var height: CGFloat = 24
    func makeCoordinator() -> Coord { Coord(self) }
    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(context.coordinator, name: "h")
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.isOpaque = false; w.backgroundColor = .clear; w.scrollView.backgroundColor = .clear
        w.scrollView.isScrollEnabled = false
        w.navigationDelegate = context.coordinator
        context.coordinator.web = w
        w.loadHTMLString(Self.page(dark: scheme == .dark), baseURL: URL(string: "https://cdn.jsdelivr.net/"))
        return w
    }
    func updateUIView(_ w: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.push(text)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: WKWebView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 300, height: max(20, context.coordinator.height))
    }
    final class Coord: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: RichText
        weak var web: WKWebView?
        var ready = false, pending: String?, shown: String?
        var height: CGFloat = 24
        init(_ p: RichText) { parent = p }
        func push(_ t: String) {
            guard t != shown else { return }
            guard ready, let w = web else { pending = t; return }
            shown = t
            let js = (try? String(data: JSONEncoder().encode(t), encoding: .utf8)) ?? "\"\""
            w.evaluateJavaScript("show(\(js))")
        }
        func webView(_ w: WKWebView, didFinish n: WKNavigation!) { ready = true; push(pending ?? parent.text) }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            guard let h = m.body as? Double, abs(CGFloat(h) - height) > 1 else { return }
            height = CGFloat(h)
            web?.invalidateIntrinsicContentSize()
            DispatchQueue.main.async { self.parent.height = self.height }
        }
        func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if a.navigationType == .linkActivated, let u = a.request.url { UIApplication.shared.open(u); decisionHandler(.cancel); return }
            decisionHandler(.allow)
        }
    }
    static func page(dark: Bool) -> String {
        let ink = dark ? "#f2f2f7" : "#1d1d1f", mut = dark ? "#a1a1aa" : "#6e6e73", code = dark ? "rgba(255,255,255,.08)" : "rgba(0,0,0,.05)"
        return """
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">
        <link rel="stylesheet" href="https://cdn.jsdelivr.net/npm/katex@0.16.11/dist/katex.min.css">
        <script src="https://cdn.jsdelivr.net/npm/katex@0.16.11/dist/katex.min.js"></script>
        <script src="https://cdn.jsdelivr.net/npm/marked@12/marked.min.js"></script>
        <style>
        html,body{margin:0;padding:0;background:transparent;color:\(ink);font:15px/1.45 -apple-system,system-ui;-webkit-text-size-adjust:100%;word-wrap:break-word}
        p{margin:0 0 .55em} h1,h2,h3{font-size:1.05em;margin:.6em 0 .3em} ul,ol{margin:.2em 0 .6em;padding-left:1.3em} li{margin:.15em 0}
        code{background:\(code);border-radius:5px;padding:1px 4px;font:13px ui-monospace,Menlo} pre{background:\(code);border-radius:8px;padding:8px;overflow-x:auto} pre code{background:none;padding:0}
        table{border-collapse:collapse;margin:.4em 0} td,th{border:1px solid \(mut);padding:3px 7px}
        blockquote{margin:.3em 0;padding-left:.7em;border-left:3px solid \(mut);color:\(mut)} a{color:#0a84ff}
        .katex-display{margin:.5em 0;overflow-x:auto;overflow-y:hidden} #t{white-space:pre-wrap}
        </style></head><body><div id="o"></div><script>
        function size(){window.webkit.messageHandlers.h.postMessage(document.body.scrollHeight)}
        function show(src){
          var o=document.getElementById('o');
          if(!window.marked||!window.katex){o.innerHTML='';var d=document.createElement('div');d.id='t';d.textContent=src;o.appendChild(d);size();return}
          var math=[];
          var s=src.replace(/\\$\\$([\\s\\S]+?)\\$\\$|\\\\\\[([\\s\\S]+?)\\\\\\]|\\\\\\(([\\s\\S]+?)\\\\\\)|\\$([^\\n$]+?)\\$/g,function(m,a,b,c,d){
            var disp=!!(a||b);math.push([a||b||c||d,disp]);return disp?'\\n\\n@@M'+(math.length-1)+'@@\\n\\n':'@@M'+(math.length-1)+'@@'});
          var h=marked.parse(s,{breaks:true});
          h=h.replace(/@@M(\\d+)@@/g,function(m,i){var x=math[+i];try{return katex.renderToString(x[0],{displayMode:x[1],throwOnError:false})}catch(e){return x[0]}});
          o.innerHTML=h;size();
        }
        new ResizeObserver(size).observe(document.body);
        </script></body></html>
        """
    }
}
