import SwiftUI
import WebKit

/// Sign in to Tinder inside the app: tinder.com in a web view, which goes straight to its "Log in" dialog. Tinder
/// runs its own sign-in (phone code, Apple, Facebook, its own bot checks), so nothing here imitates its login API.
/// The session stays in this phone's one Tinder web session (`TinderWebSession`), so Tinder sees the same device
/// every time, and it never leaves the phone: the server is told only that Tinder syncs here (`TinderPhoneSync`).
/// Done once tinder.com's own calls are answered on a signed-in page. The app never sees the password.
struct TinderSignInView: View {
    /// Called once tinder.com is signed in.
    let onSignedIn: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var loading = true

    var body: some View {
        NavigationStack {
            TinderWebView(loading: $loading, onSignedIn: onSignedIn)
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

/// The web view itself, on the phone's one persistent Tinder web session. Already signed in (a reconnect), it is
/// done at once, without a new sign-in.
private struct TinderWebView: UIViewRepresentable {
    @Binding var loading: Bool
    let onSignedIn: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let configuration = TinderWebSession.configuration(handler: context.coordinator, extraScript: Self.openLogIn)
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
            webView.configuration.userContentController.removeScriptMessageHandler(forName: TinderPageScript.handlerName)
            webView.stopLoading()
        }
    }

    /// Straight to sign-in: on the signed-out home page, open its "Log in" dialog once.
    static let openLogIn = """
    (function () {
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
            guard !delivered, TinderPageScript.Event(message.body) == .ready else { return }
            delivered = true
            parent.onSignedIn()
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
