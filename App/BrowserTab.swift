import Observation
import SynthProtocol
import WebKit

enum BrowserPreference {
    static let enabled = "workspaceBrowserEnabled"
}

@MainActor
@Observable
final class BrowserTab: NSObject, WKNavigationDelegate {
    let id = UUID()
    enum Control { case ready, synth, user }

    private(set) var control = Control.ready {
        didSet { webView.inputLocked = control == .synth }
    }
    private(set) var cursor: CGPoint?
    private(set) var action: Synth.BrowserRequest.Operation?
    private var generation = UUID()
    private var navigationStatus = 0
    private var needsSnapshot = false
    private(set) var webView: BrowserPageView
    var zoom = 100 {
        didSet { webView.pageZoom = CGFloat(zoom) / 100 }
    }
    var isSelected = true
    private(set) var url: URL?
    private(set) var isLoading = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var error: String?
    @ObservationIgnored private var pageObservers: [NSKeyValueObservation] = []
    @ObservationIgnored private var navigation: WKNavigation?
    private static let contentWorld = WKContentWorld.world(name: "Synth Browser")
    @ObservationIgnored private var closed = false

    private static func makeWebView() -> BrowserPageView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        BrowserNetwork.install(in: configuration.userContentController, world: contentWorld)
        // WebKit requires developer extras for the local inspector to appear.
        if configuration.preferences.responds(to: NSSelectorFromString("_setDeveloperExtrasEnabled:")) {
            configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
        }
        if let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari"),
           let version = Bundle(url: safari)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            configuration.applicationNameForUserAgent = "Version/\(version) Safari/605.1.15"
        }
        let view = BrowserPageView(frame: NSRect(x: 0, y: 0, width: 960, height: 720), configuration: configuration)
        view.configureInspector()
        return view
    }

    override init() {
        webView = Self.makeWebView()
        super.init()
        observePage()
    }

    func clearData() {
        guard control != .synth else { return }
        webView.navigationDelegate = nil
        webView.stopLoading()
        webView = Self.makeWebView()
        observePage()
        navigation = nil
        isLoading = false
        error = nil
        zoom = 100
        syncPage()
    }

    static func httpURL(_ address: String?) -> URL? {
        guard let address, let url = URL(string: address),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host(), !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return url
    }

    func openAddress(_ text: String) {
        let address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultURL = URL(string: "https://" + address)
        let loopback = ["localhost", "127.0.0.1", "[::1]"].contains(defaultURL?.host()?.lowercased() ?? "")
        let input = address.contains("://") ? address : (loopback ? "http://" : "https://") + address
        guard let target = Self.httpURL(input) else {
            error = "Enter a valid HTTP or HTTPS address."
            return
        }
        open(target)
    }

    func goBack() { started(webView.goBack()) }
    func goForward() { started(webView.goForward()) }
    func reload() { started(webView.reload()) }

    func stop() {
        webView.stopLoading()
        navigation = nil
        isLoading = false
        error = "Navigation stopped."
    }

    func close() {
        closed = true
        pageObservers.removeAll()
        generation = UUID()
        stop()
        webView.navigationDelegate = nil
    }

    func takeControl() {
        generation = UUID()
        needsSnapshot = true
        if control == .synth && isLoading {
            stop()
            error = nil
        }
        control = .user
        cursor = nil
    }

    func allowSynth() {
        control = .ready
    }

    func endTurn() {
        guard control == .synth else { return }
        generation = UUID()
        cursor = nil
        control = .ready
    }

    func run(_ request: Synth.BrowserRequest) async -> Synth.BrowserResult {
        if let rejection = validate(request) { return rejection }
        return await performAction(request)
    }

    private var paused: Synth.BrowserResult {
        Synth.BrowserResult(
            "The user has control. Stop browser calls until they choose Allow Synth, then take a fresh snapshot.",
            isError: true
        )
    }

    private func validate(_ request: Synth.BrowserRequest) -> Synth.BrowserResult? {
        guard control != .user else { return paused }
        guard !closed, !Task.isCancelled, action == nil else {
            return .init("The browser is busy or unavailable.", isError: true)
        }
        if request.operation == .release {
            takeControl()
            return .init("Handed control to the user. Wait for them to choose Allow Synth.")
        }
        if needsSnapshot && [.click, .fill].contains(request.operation) {
            return .init("Control changed. Take a new browser_snapshot first.", isError: true)
        }
        return nil
    }

    private func performAction(_ request: Synth.BrowserRequest) async -> Synth.BrowserResult {
        if let responder = webView.window?.firstResponder as? NSView, responder.isDescendant(of: webView) {
            webView.window?.makeFirstResponder(nil)
        }
        control = .synth
        action = request.operation
        defer { action = nil }
        let token = generation
        do {
            let result: Synth.BrowserResult
            if request.operation == .navigate {
                cursor = nil
                result = try await navigate(request.arguments.url)
            } else {
                try await waitForPage()
                guard generation == token else { return paused }
                guard url != nil else { throw Failure.message("Open a page with browser_navigate first.") }
                result = try await interact(request, token: token)
            }
            guard generation == token else { return paused }
            if request.operation == .snapshot && !result.isError { needsSnapshot = false }
            return result
        } catch {
            if generation != token { return paused }
            if Task.isCancelled { endTurn() }
            return .init(error.localizedDescription, isError: true)
        }
    }

    private func navigate(_ address: String?) async throws -> Synth.BrowserResult {
        guard let target = Self.httpURL(address) else { throw Failure.message("Enter an absolute HTTP or HTTPS URL.") }
        open(target)
        let startedNavigation = navigation
        do {
            try await waitForPage()
        } catch {
            if navigation != nil, navigation === startedNavigation { stop() }
            throw error
        }
        guard let url else { throw Failure.message("The page did not open.") }
        return .init("Opened \(url.absoluteString). Use browser_snapshot to inspect it.")
    }

    private func runScript(_ arguments: [String: Any], token: UUID) async throws -> [String: Any]? {
        try Task.checkCancellation()
        guard generation == token else { throw CancellationError() }
        let deadline = ContinuousClock.now + .seconds(10)
        var reply: Result<Any, any Error>?
        webView.callAsyncJavaScript(
            BrowserPageScript.source, arguments: arguments, in: nil, in: Self.contentWorld
        ) { reply = $0 }
        while generation == token {
            try Task.checkCancellation()
            if let reply { return try reply.get() as? [String: Any] }
            guard ContinuousClock.now < deadline else {
                throw Failure.message("The page script timed out. Reload the page if it is unresponsive.")
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw CancellationError()
    }

    private func interact(_ request: Synth.BrowserRequest, token: UUID) async throws -> Synth.BrowserResult {
        var arguments: [String: Any] = [
            "operation": request.operation.rawValue,
            "navigationStatus": navigationStatus,
            "ref": request.arguments.ref ?? "",
            "text": request.arguments.text ?? "",
            "direction": request.arguments.direction ?? ""
        ]
        if [.click, .fill, .scroll].contains(request.operation) {
            arguments["preview"] = true
            let preview = try await runScript(arguments, token: token)
            guard token == generation else { throw CancellationError() }
            guard let horizontal = preview?["x"] as? CGFloat, let vertical = preview?["y"] as? CGFloat else {
                return .init(preview?["content"] as? String ?? "Take a new snapshot.", isError: true)
            }
            cursor = CGPoint(x: horizontal, y: vertical)
            try await Task.sleep(for: .milliseconds(300))
            guard token == generation else { throw CancellationError() }
        }
        arguments["preview"] = false
        try Task.checkCancellation()
        let result = try await runScript(arguments, token: token)
        guard let content = result?["content"] as? String else {
            throw Failure.message("The page changed before the browser could finish. Take a new snapshot.")
        }
        if request.operation == .click, result?["isError"] as? Bool != true {
            try await Task.sleep(for: .milliseconds(120))
            try await waitForPage()
        }
        return .init(content, isError: result?["isError"] as? Bool ?? false)
    }
}

extension BrowserTab {
    private func open(_ url: URL) {
        started(webView.load(URLRequest(url: url, timeoutInterval: 25)))
    }

    private func started(_ load: WKNavigation?) {
        guard let load else { return }
        navigation = load
        error = nil
        isLoading = true
    }

    private func waitForPage() async throws {
        let deadline = ContinuousClock.now + .seconds(27)
        while isLoading {
            guard ContinuousClock.now < deadline else { throw Failure.message("The page took too long to load.") }
            try await Task.sleep(for: .milliseconds(100))
        }
        try Task.checkCancellation()
        if closed { throw Failure.message("The browser tab was closed.") }
        if let error { throw Failure.message(error) }
    }

    private func observePage() {
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        pageObservers = [
            observe(\.url),
            observe(\.canGoBack),
            observe(\.canGoForward)
        ]
    }

    private func observe<Value>(_ keyPath: KeyPath<BrowserPageView, Value>) -> NSKeyValueObservation {
        webView.observe(keyPath) { [weak self] _, _ in
            Task { @MainActor in self?.syncPage() }
        }
    }

    private func syncPage() {
        url = webView.url.flatMap { Self.httpURL($0.absoluteString) }
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let address = action.request.url else { return .cancel }

        if action.targetFrame?.isMainFrame == false,
           ["about", "blob", "data"].contains(address.scheme?.lowercased() ?? "") { return .allow }
        guard Self.httpURL(address.absoluteString) != nil else { return .cancel }
        if action.shouldPerformDownload { return control == .synth ? .cancel : .download }
        if action.targetFrame == nil {
            started(webView.load(action.request))
            return .cancel
        }
        return .allow
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor response: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        if response.canShowMIMEType {
            if response.isForMainFrame {
                navigationStatus = (response.response as? HTTPURLResponse)?.statusCode ?? 0
            }
            return .allow
        }
        return response.isForMainFrame && control != .synth ? .download : .cancel
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        started(navigation)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        syncPage()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(navigation)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        finish(navigation, error: error.localizedDescription)
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
    ) {
        finish(navigation, error: error.localizedDescription)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        navigation = nil
        isLoading = false
        error = "The page stopped responding. Reload it to continue."
    }

    private func finish(_ load: WKNavigation?, error: String? = nil) {
        guard load === navigation else { return }
        navigation = nil
        isLoading = false
        self.error = error
        syncPage()
    }
}

extension BrowserTab {
    private enum Failure: LocalizedError {
        case message(String)

        var errorDescription: String? {
            switch self {
            case .message(let text): text
            }
        }
    }
}
