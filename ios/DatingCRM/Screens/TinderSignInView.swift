import SwiftUI
import WebKit

/// Sign in to Tinder inside the app: tinder.com in a web view. Tinder runs its own sign-in (phone code, Apple,
/// Facebook, its own bot checks), so nothing here imitates its login API. Once signed in, tinder.com calls
/// api.gotinder.com with the session token in the `X-Auth-Token` header; a script catches that header, and
/// reads `TinderWeb/APIToken` from local storage as a second source. The app never sees the password.
struct TinderSignInView: View {
    /// Called once with the session token. The caller submits it and closes this view.
    let onToken: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var loading = true

    var body: some View {
        NavigationStack {
            TinderWebView(loading: $loading, onToken: onToken)
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) {
                    if loading { ProgressView().padding(.top, 24) }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    Text("Use your phone number or Apple. Google sign-in doesn't work inside other apps.")
                        .font(.footnote)
                        .fontDesign(.serif)
                        .foregroundStyle(.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(.bar)
                }
                .navigationTitle("Sign in to Tinder")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
    }
}

/// The web view itself. A fresh, non-persistent website data store each time, so an old session never
/// hands over a stale token, and nothing of Tinder's stays on the phone after the sheet closes.
private struct TinderWebView: UIViewRepresentable {
    @Binding var loading: Bool
    let onToken: (String) -> Void

    static let handlerName = "goodhourToken"

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        // WKWebView leaves "Safari" out of its user agent, and tinder.com may then send phones to the App Store.
        let os = UIDevice.current.systemVersion.split(separator: ".").prefix(2).joined(separator: ".")
        configuration.applicationNameForUserAgent = "Version/\(os) Mobile/15E148 Safari/604.1"
        let controller = WKUserContentController()
        controller.add(WeakMessageHandler(context.coordinator), name: Self.handlerName)
        controller.addUserScript(WKUserScript(
            source: TinderTokenScript.source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        configuration.userContentController = controller

        let container = UIView()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        context.coordinator.container = container
        context.coordinator.add(webView, to: container)
        webView.load(URLRequest(url: URL(string: "https://tinder.com/")!))
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {}

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        for case let webView as WKWebView in uiView.subviews {
            webView.configuration.userContentController.removeScriptMessageHandler(forName: handlerName)
            webView.stopLoading()
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        let parent: TinderWebView
        weak var container: UIView?
        private var delivered = false

        init(_ parent: TinderWebView) { self.parent = parent }

        func add(_ webView: WKWebView, to container: UIView) {
            webView.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(webView)
            NSLayoutConstraint.activate([
                webView.topAnchor.constraint(equalTo: container.topAnchor),
                webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ])
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !delivered, let token = TinderTokenScript.clean(message.body) else { return }
            delivered = true
            parent.onToken(token)
        }

        // Apple and Facebook sign in in a pop-up window: show it over the page until it closes itself.
        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            guard let container else { return nil }
            let popup = WKWebView(frame: .zero, configuration: configuration)
            popup.navigationDelegate = self
            popup.uiDelegate = self
            add(popup, to: container)
            return popup
        }

        func webViewDidClose(_ webView: WKWebView) {
            if webView.superview?.subviews.first !== webView { webView.removeFromSuperview() }
        }

        // tinder.com's "Open the app" links use tinder:// or itms-apps://: stay on the web sign-in.
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            let scheme = navigationAction.request.url?.scheme?.lowercased() ?? ""
            return ["https", "http", "about", "blob"].contains(scheme) ? .allow : .cancel
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { parent.loading = false }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            parent.loading = false
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            parent.loading = false
        }
    }
}

/// WKUserContentController keeps its handlers strongly: this breaks the cycle with the coordinator.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?
    init(_ target: any WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

/// The script that finds the session token on tinder.com, and the check on what it posts.
enum TinderTokenScript {
    static let source = """
    (function () {
      var sent = null;
      function post(value) {
        if (typeof value !== 'string' || value.length < 16 || value === sent) return;
        sent = value;
        try { window.webkit.messageHandlers.\(TinderWebView.handlerName).postMessage(value); } catch (e) {}
      }
      function isTinderAPI(url) {
        try { return /(^|\\.)gotinder\\.com$/.test(new URL(url, location.href).hostname); } catch (e) { return false; }
      }
      function fromHeaders(headers) {
        if (!headers) return null;
        if (typeof Headers !== 'undefined' && headers instanceof Headers) return headers.get('X-Auth-Token');
        if (Array.isArray(headers)) {
          for (var i = 0; i < headers.length; i++) {
            if (String(headers[i][0]).toLowerCase() === 'x-auth-token') return headers[i][1];
          }
          return null;
        }
        for (var key in headers) { if (key.toLowerCase() === 'x-auth-token') return headers[key]; }
        return null;
      }
      var originalFetch = window.fetch;
      if (originalFetch) {
        window.fetch = function (input, init) {
          try {
            var url = typeof input === 'string' ? input : (input && input.url);
            if (isTinderAPI(url)) post(fromHeaders(init && init.headers) || fromHeaders(input && input.headers));
          } catch (e) {}
          return originalFetch.apply(this, arguments);
        };
      }
      var open = XMLHttpRequest.prototype.open;
      var setHeader = XMLHttpRequest.prototype.setRequestHeader;
      XMLHttpRequest.prototype.open = function (method, url) {
        try { this.__goodhourTinder = isTinderAPI(url); } catch (e) {}
        return open.apply(this, arguments);
      };
      XMLHttpRequest.prototype.setRequestHeader = function (name, value) {
        try { if (this.__goodhourTinder && String(name).toLowerCase() === 'x-auth-token') post(value); } catch (e) {}
        return setHeader.apply(this, arguments);
      };
      setInterval(function () {
        try { post(localStorage.getItem('TinderWeb/APIToken')); } catch (e) {}
      }, 1000);
    })();
    """

    /// The token as the server wants it: a string, without the JSON quotes local storage may keep around it.
    static func clean(_ body: Any) -> String? {
        guard var token = body as? String else { return nil }
        token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.count >= 2, token.hasPrefix("\""), token.hasSuffix("\"") { token = String(token.dropFirst().dropLast()) }
        guard token.count >= 16, !token.contains(where: \.isWhitespace) else { return nil }
        return token
    }
}
