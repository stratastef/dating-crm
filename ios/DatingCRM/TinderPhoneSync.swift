import Foundation
import UIKit
import WebKit

/// The one tinder.com web session this phone keeps for Tinder: a persistent website data store of its own, so Tinder
/// sees the same device on every sign-in and every sync. On 2026-12-08 five fresh "new device" sign-ins in an hour,
/// then bursts of reads from the server, got a real account locked; this replaces both.
enum TinderWebSession {
    private static let storeKey = "tinderWebStoreID"

    /// The data store every Tinder web view uses. Created once, then kept across launches.
    static var dataStore: WKWebsiteDataStore {
        WKWebsiteDataStore(forIdentifier: identifier)
    }

    private static var identifier: UUID {
        if let stored = UserDefaults.standard.string(forKey: storeKey).flatMap(UUID.init(uuidString:)) { return stored }
        let fresh = UUID()
        UserDefaults.standard.set(fresh.uuidString, forKey: storeKey)
        return fresh
    }

    /// Signs the phone out of tinder.com and forgets its device: copilot-only for Tinder.
    static func forget() async {
        guard let stored = UserDefaults.standard.string(forKey: storeKey).flatMap(UUID.init(uuidString:)) else { return }
        UserDefaults.standard.removeObject(forKey: storeKey)
        try? await WKWebsiteDataStore.remove(forIdentifier: stored)
    }

    /// A web view configuration for tinder.com with the hooks script and its message handler.
    static func configuration(handler: any WKScriptMessageHandler, extraScript: String = "") -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        // WKWebView leaves "Safari" out of its user agent, and tinder.com may then send phones to the App Store.
        let os = UIDevice.current.systemVersion.split(separator: ".").prefix(2).joined(separator: ".")
        configuration.applicationNameForUserAgent = "Version/\(os) Mobile/15E148 Safari/604.1"
        let controller = WKUserContentController()
        controller.add(WeakMessageHandler(handler), name: TinderPageScript.handlerName)
        controller.addUserScript(WKUserScript(
            source: TinderPageScript.source + extraScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        configuration.userContentController = controller
        return configuration
    }
}

/// WKUserContentController keeps its handlers strongly: this breaks the cycle with the web view's owner.
final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?
    init(_ target: any WKScriptMessageHandler) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}

/// The script inside tinder.com. It watches the page's own calls to api.gotinder.com: once one sent with the session
/// header is answered 200 on a signed-in page (`/app/...`), it keeps those headers and posts `ready`. Reads then go
/// through the page itself, with tinder.com's own headers, at a person's pace (a few seconds apart), so they look like
/// tinder.com opening the match list and a chat. Nothing leaves the page except what it posts to the app.
enum TinderPageScript {
    static let handlerName = "goodhourTinder"

    /// What the page posted.
    /// Sendable by hand: it holds only JSON values the page posted, and lives on the main actor.
    enum Event: Equatable, @unchecked Sendable {
        case ready
        /// Every match, as `{"has_messages": Bool, "match": Tinder's match JSON}`.
        case matches([[String: Any]])
        /// One chat's messages, as Tinder's message JSON.
        case messages(id: String, items: [[String: Any]])
        /// A read failed: Tinder's HTTP status (nil: no answer) and what was being read.
        case stopped(status: Int?, what: String)

        init?(_ body: Any) {
            guard let message = body as? [String: Any], let type = message["type"] as? String else { return nil }
            switch type {
            case "ready":
                self = .ready
            case "matches":
                guard let items = message["items"] as? [[String: Any]] else { return nil }
                self = .matches(items)
            case "messages":
                guard let id = message["id"] as? String, let items = message["items"] as? [[String: Any]] else { return nil }
                self = .messages(id: id, items: items)
            case "stopped":
                self = .stopped(status: (message["status"] as? NSNumber)?.intValue, what: message["what"] as? String ?? "")
            default:
                return nil
            }
        }

        static func == (lhs: Event, rhs: Event) -> Bool {
            switch (lhs, rhs) {
            case (.ready, .ready): true
            case let (.matches(a), .matches(b)): a.count == b.count
            case let (.messages(a, x), .messages(b, y)): a == b && x.count == y.count
            case let (.stopped(a, x), .stopped(b, y)): a == b && x == y
            default: false
            }
        }
    }

    static let source = """
    (function () {
      if (window.__goodhour) return;
      var g = window.__goodhour = { headers: null, ready: false };
      var originalFetch = window.fetch;
      function post(message) {
        try { window.webkit.messageHandlers.\(handlerName).postMessage(message); } catch (e) {}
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
      // One of tinder.com's own calls was answered. A signed-in page's 200 with the session header: ready.
      function answered(headers, status) {
        if (status !== 200 || !headers['x-auth-token'] || location.pathname.indexOf('/app/') !== 0) return;
        g.headers = headers;
        if (!g.ready) { g.ready = true; post({ type: 'ready' }); }
      }
      if (originalFetch) {
        window.fetch = function (input, init) {
          var headers = null;
          try {
            var url = typeof input === 'string' ? input : (input && input.url);
            if (isTinderAPI(url)) {
              headers = toObject(input && input.headers);
              var own = toObject(init && init.headers);
              for (var name in own) headers[name] = own[name];
            }
          } catch (e) {}
          var result = originalFetch.apply(this, arguments);
          if (headers) {
            result.then(function (response) { try { answered(headers, response.status); } catch (e) {} }, function () {});
          }
          return result;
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
        try {
          var request = this;
          if (request.__goodhour) {
            request.addEventListener('loadend', function () { try { answered(request.__goodhour, request.status); } catch (e) {} });
          }
        } catch (e) {}
        return send.apply(this, arguments);
      };

      // Reads, for the app: through the page, with tinder.com's own headers, a few seconds apart.
      function wait(min, max) {
        return new Promise(function (resolve) { setTimeout(resolve, (min + Math.random() * (max - min)) * 1000); });
      }
      function get(path) {
        return originalFetch.call(window, 'https://api.gotinder.com' + path, { headers: g.headers }).then(function (response) {
          if (response.status !== 200) { var error = new Error('status'); error.status = response.status; throw error; }
          return response.json();
        });
      }
      function pages(path, key, each) {
        function page(token) {
          var url = path + (path.indexOf('?') < 0 ? '?' : '&') + 'count=60' + (token ? '&page_token=' + encodeURIComponent(token) : '');
          return get(url).then(function (body) {
            var data = (body && body.data) || {};
            (data[key] || []).forEach(each);
            if (data.next_page_token) return wait(2, 5).then(function () { return page(data.next_page_token); });
          });
        }
        return page(null);
      }
      g.readMatches = function () {
        var items = [];
        pages('/v2/matches?message=0', 'matches', function (match) { items.push({ has_messages: false, match: match }); })
          .then(function () { return wait(2, 5); })
          .then(function () {
            return pages('/v2/matches?message=1', 'matches', function (match) { items.push({ has_messages: true, match: match }); });
          })
          .then(function () { post({ type: 'matches', items: items }); })
          .catch(function (error) { post({ type: 'stopped', status: error.status || null, what: 'matches' }); });
      };
      g.readChat = function (id) {
        var items = [];
        pages('/v2/matches/' + encodeURIComponent(id) + '/messages', 'messages', function (message) { items.push(message); })
          .then(function () { post({ type: 'messages', id: id, items: items }); })
          .catch(function (error) { post({ type: 'stopped', status: error.status || null, what: 'messages' }); });
      };
    })();
    """
}

/// Syncs Tinder from the phone: when Goodhour comes to the foreground, at most every `gap`, a hidden tinder.com
/// (the same session the user signed in to) lists the matches, the server stores them and names the chats with
/// something new, and the page reads those, at most `chatsPerRun`, several seconds apart. The server never calls
/// Tinder. Any refusal stops the run; one that means the session ended (401 on the match list, or a page that is no
/// longer signed in) stops Tinder until the user signs in again.
final class TinderPhoneSync: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let shared = TinderPhoneSync()

    static let gap: TimeInterval = 30 * 60
    static let chatsPerRun = 12
    private static let lastRunKey = "tinderPhoneSyncLastRun"

    private var webView: WKWebView?
    private var running = false
    private var buffered: [TinderPageScript.Event] = []
    private var waiting: (id: UUID, continuation: CheckedContinuation<TinderPageScript.Event?, Never>)?

    /// Starts a run if Tinder syncs on this phone and the last run is `gap` ago. Call on every foreground.
    func runIfDue(client: APIClient) {
        let last = UserDefaults.standard.object(forKey: Self.lastRunKey) as? Date ?? .distantPast
        guard !running, Date.now.timeIntervalSince(last) >= Self.gap else { return }
        Task { await run(client: client) }
    }

    /// One run, now (right after sign-in), unless one is running.
    func run(client: APIClient) async {
        guard !running else { return }
        guard let tinder = try? await client.connectedApps().first(where: { $0.app == "tinder" }),
              tinder.onPhone == true, tinder.state == .connected else { return }
        running = true
        // Stamped first: a run that fails does not start again at the next foreground.
        UserDefaults.standard.set(Date.now, forKey: Self.lastRunKey)
        defer { finish() }
        guard let page = start() else { return }

        switch await next(within: .seconds(45)) {
        case .ready?:
            break
        default:
            // Not signed in any more: tinder.com left its signed-in pages. Anything else (slow, a check we cannot
            // see) stops quietly and tries again at the next run.
            if !(page.url?.path.hasPrefix("/app/") ?? false), page.url?.host?.hasSuffix("tinder.com") == true {
                try? await client.reportTinderStopped(status: nil, what: "signed out")
            }
            return
        }
        await pause(3, 6)
        _ = try? await page.callAsyncJavaScript("window.__goodhour.readMatches()", contentWorld: .page)
        let unread: [TinderUnreadChat]
        switch await next(within: .seconds(150)) {
        case let .matches(items)?:
            guard let body = try? JSONSerialization.data(withJSONObject: ["matches": items]),
                  let read = try? await client.uploadTinderMatches(body) else { return }
            unread = read
        case let .stopped(status, what)?:
            await stopped(status: status, what: what, client: client)
            return
        default:
            return
        }
        for chat in unread.prefix(Self.chatsPerRun) {
            await pause(4, 9)
            _ = try? await page.callAsyncJavaScript(
                "window.__goodhour.readChat(id)", arguments: ["id": chat.id], contentWorld: .page)
            switch await next(within: .seconds(60)) {
            case let .messages(id, items)? where id == chat.id:
                guard let body = try? JSONSerialization.data(withJSONObject: ["match_id": id, "them": chat.them, "messages": items]) else { return }
                try? await client.uploadTinderMessages(body)
            default:
                // One chat refused, or no answer: stop this run without calling the session ended. The match list
                // tells at the next run.
                return
            }
        }
    }

    /// A refused match list: a 401 or 403 stops Tinder on the server. Busy answers just end this run.
    private func stopped(status: Int?, what: String, client: APIClient) async {
        guard status == 401 || status == 403 else { return }
        try? await client.reportTinderStopped(status: status, what: what)
    }

    /// A full-screen, invisible web view behind the app's own views: in a window, so tinder.com's timers run.
    private func start() -> WKWebView? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let window = scene?.keyWindow ?? scene?.windows.first else { return nil }
        let page = WKWebView(frame: window.bounds, configuration: TinderWebSession.configuration(handler: self))
        page.alpha = 0
        page.isUserInteractionEnabled = false
        page.accessibilityElementsHidden = true
        page.navigationDelegate = self
        window.insertSubview(page, at: 0)
        buffered = []
        webView = page
        page.load(URLRequest(url: URL(string: "https://tinder.com/app/recs")!))
        return page
    }

    private func finish() {
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: TinderPageScript.handlerName)
        webView?.stopLoading()
        webView?.removeFromSuperview()
        webView = nil
        running = false
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let event = TinderPageScript.Event(message.body) else { return }
        if let waiting {
            self.waiting = nil
            waiting.continuation.resume(returning: event)
        } else {
            buffered.append(event)
        }
    }

    /// tinder.com's "Open the app" links use tinder:// or itms-apps://: never leave the page.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        let scheme = navigationAction.request.url?.scheme?.lowercased() ?? ""
        return ["https", "http", "about", "blob"].contains(scheme) ? .allow : .cancel
    }

    /// The page's next event, or nil after `within`.
    private func next(within timeout: Duration) async -> TinderPageScript.Event? {
        if !buffered.isEmpty { return buffered.removeFirst() }
        let id = UUID()
        return await withCheckedContinuation { continuation in
            waiting = (id, continuation)
            Task { @MainActor in
                try? await Task.sleep(for: timeout)
                if let waiting = self.waiting, waiting.id == id {
                    self.waiting = nil
                    waiting.continuation.resume(returning: nil)
                }
            }
        }
    }

    /// A person's pause: between `min` and `max` seconds.
    private func pause(_ min: Double, _ max: Double) async {
        try? await Task.sleep(for: .seconds(Double.random(in: min...max)))
    }
}
