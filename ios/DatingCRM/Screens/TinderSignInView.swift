import SwiftUI
import WebKit

/// Sign in to Tinder inside the app: tinder.com in a web view, which goes straight to its "Log in" dialog. Tinder
/// runs its own sign-in (phone code, Apple, Facebook, its own bot checks), so nothing here imitates its login API.
/// Once signed in, tinder.com calls api.gotinder.com with the session token in the `X-Auth-Token` header; a script
/// catches that header and tinder.com's other headers (device and version IDs), and reads `TinderWeb/APIToken`
/// from local storage as a second source. Each token is checked against Tinder before it is handed over, so a
/// token from before sign-in is never sent. The app never sees the password.
struct TinderSignInView: View {
    /// Called once with a session token Tinder accepted, and the headers it needed with it (nil: the token alone).
    let onToken: (String, [String: String]?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var loading = true
    @State private var note: String?

    var body: some View {
        NavigationStack {
            TinderWebView(loading: $loading, note: $note, onToken: onToken)
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) {
                    if loading { ProgressView().padding(.top, 24) }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    Text(note ?? "Use your phone number or Apple. Google sign-in doesn't work inside other apps.")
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
    @Binding var note: String?
    let onToken: (String, [String: String]?) -> Void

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
        private var checking: Set<TinderTokenScript.Found> = []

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
            guard !delivered, let found = TinderTokenScript.parse(message.body), !checking.contains(found) else { return }
            checking.insert(found)
            Task {
                await check(found)
                checking.remove(found)
            }
        }

        /// Hands the token over only once Tinder lists matches with it, the server's first call: first alone, as
        /// the server sends it, then with tinder.com's other headers. A token Tinder refuses (one from before
        /// sign-in ends, which can already read the profile) is skipped, and checked again when it shows up again.
        private func check(_ found: TinderTokenScript.Found) async {
            var status = await TinderTokenScript.matchesStatus(token: found.token, headers: [:])
            if status == 200 {
                deliver(found.token, nil)
                return
            }
            if !found.headers.isEmpty {
                status = await TinderTokenScript.matchesStatus(token: found.token, headers: found.headers)
                if status == 200 {
                    deliver(found.token, found.headers)
                    return
                }
            }
            if !delivered {
                parent.note = "Waiting for Tinder to finish signing you in (it answered \(status.map(String.init) ?? "nothing") so far). If you're already in, tap Cancel and paste a token instead."
            }
        }

        private func deliver(_ token: String, _ headers: [String: String]?) {
            guard !delivered else { return }
            delivered = true
            parent.onToken(token, headers)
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

/// The script that finds the session token on tinder.com, the check of what it posts, and the check with Tinder.
enum TinderTokenScript {
    struct Found: Hashable {
        let token: String
        let headers: [String: String]
    }

    static let source = """
    (function () {
      var lastHeaders = {};
      var sent = {};
      function post(token, headers) {
        if (typeof token !== 'string' || token.length < 16) return;
        // The same token again at most every 5 s: one refused mid-sign-in may be accepted once sign-in ends.
        var key = token + JSON.stringify(headers || {});
        var now = Date.now();
        if (sent[key] && now - sent[key] < 5000) return;
        sent[key] = now;
        try {
          window.webkit.messageHandlers.\(TinderWebView.handlerName).postMessage({ token: token, headers: headers || {} });
        } catch (e) {}
      }
      function isTinderAPI(url) {
        try { return /(^|\\.)gotinder\\.com$/.test(new URL(url, location.href).hostname); } catch (e) { return false; }
      }
      function toObject(headers) {
        var out = {};
        if (!headers) return out;
        if (typeof Headers !== 'undefined' && headers instanceof Headers) {
          headers.forEach(function (value, name) { out[String(name).toLowerCase()] = String(value); });
        } else if (Array.isArray(headers)) {
          headers.forEach(function (pair) { out[String(pair[0]).toLowerCase()] = String(pair[1]); });
        } else {
          for (var name in headers) { out[String(name).toLowerCase()] = String(headers[name]); }
        }
        return out;
      }
      function seen(headers) {
        var token = headers['x-auth-token'];
        if (!token) return;
        delete headers['x-auth-token'];
        lastHeaders = headers;
        post(token, headers);
      }
      var originalFetch = window.fetch;
      if (originalFetch) {
        window.fetch = function (input, init) {
          try {
            var url = typeof input === 'string' ? input : (input && input.url);
            if (isTinderAPI(url)) {
              var headers = toObject(input && input.headers);
              var own = toObject(init && init.headers);
              for (var name in own) headers[name] = own[name];
              seen(headers);
            }
          } catch (e) {}
          return originalFetch.apply(this, arguments);
        };
      }
      var open = XMLHttpRequest.prototype.open;
      var setHeader = XMLHttpRequest.prototype.setRequestHeader;
      var send = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.open = function (method, url) {
        try { this.__goodhour = isTinderAPI(url) ? {} : null; } catch (e) {}
        return open.apply(this, arguments);
      };
      XMLHttpRequest.prototype.setRequestHeader = function (name, value) {
        try { if (this.__goodhour) this.__goodhour[String(name).toLowerCase()] = String(value); } catch (e) {}
        return setHeader.apply(this, arguments);
      };
      XMLHttpRequest.prototype.send = function () {
        try { if (this.__goodhour) seen(this.__goodhour); } catch (e) {}
        return send.apply(this, arguments);
      };
      setInterval(function () {
        try { post(localStorage.getItem('TinderWeb/APIToken'), lastHeaders); } catch (e) {}
      }, 1000);
      // Straight to sign-in: on the signed-out home page, open its "Log in" dialog once.
      var clicked = false;
      var tries = 0;
      var timer = setInterval(function () {
        tries += 1;
        if (clicked || tries > 40 || location.pathname.indexOf('/app/') === 0) { clearInterval(timer); return; }
        var candidates = document.querySelectorAll('a, button, [role="button"]');
        for (var i = 0; i < candidates.length; i++) {
          var label = (candidates[i].textContent || '').trim().toLowerCase();
          if (label === 'log in' || label === 'login' || label === 'sign in') {
            clicked = true;
            candidates[i].click();
            clearInterval(timer);
            return;
          }
        }
      }, 500);
    })();
    """

    /// What the script posted, if it holds a token: without the JSON quotes local storage may keep around it.
    static func parse(_ body: Any) -> Found? {
        guard let message = body as? [String: Any], var token = message["token"] as? String else { return nil }
        token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.count >= 2, token.hasPrefix("\""), token.hasSuffix("\"") { token = String(token.dropFirst().dropLast()) }
        guard token.count >= 16, !token.contains(where: \.isWhitespace) else { return nil }
        let headers = (message["headers"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
        return Found(token: token, headers: headers.filter { $0.key != "x-auth-token" })
    }

    /// The server sync's first call, from this phone. 200 means the session can sync.
    static let matchesPath = "/v2/matches?count=60&message=0"

    /// Tinder's HTTP status for listing matches with this token: 200 means it is fully signed in. Nil: no answer.
    static func matchesStatus(token: String, headers: [String: String]) async -> Int? {
        await status(of: matchesPath, token: token, headers: headers)
    }

    /// Tinder's HTTP status for a GET from this phone, with the token and headers. Nil: no answer.
    static func status(of path: String, token: String, headers: [String: String]) async -> Int? {
        var request = URLRequest(url: URL(string: "https://api.gotinder.com" + path)!)
        request.timeoutInterval = 15
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue(token, forHTTPHeaderField: "X-Auth-Token")
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return nil }
        return (response as? HTTPURLResponse)?.statusCode
    }
}
