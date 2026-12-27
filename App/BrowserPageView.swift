import WebKit

final class BrowserPageView: WKWebView {
    private let inspectorAttachment = NSView(frame: .zero)

    func configureInspector() {
        let setter = NSSelectorFromString("_setInspectorAttachmentView:")
        guard responds(to: setter) else { return }
        // WebKit disables docking for hidden attachment views and keeps only a weak reference.
        inspectorAttachment.isHidden = true
        perform(setter, with: inspectorAttachment)
    }

    var inputLocked = false {
        didSet { allowsBackForwardNavigationGestures = !inputLocked }
    }

    override var acceptsFirstResponder: Bool { !inputLocked && super.acceptsFirstResponder }

    override func hitTest(_ point: NSPoint) -> NSView? {
        inputLocked ? nil : super.hitTest(point)
    }
}

extension BrowserTab: WKDownloadDelegate {
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(
        _ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String
    ) async -> URL? {
        guard control != .synth, let window = webView.window else { return nil }
        let panel = NSSavePanel()
        panel.directoryURL = .downloadsDirectory
        panel.nameFieldStringValue = (suggestedFilename as NSString).lastPathComponent
        guard await panel.beginSheetModal(for: window) == .OK, control != .synth else { return nil }
        return panel.url
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        guard (error as? URLError)?.code != .cancelled else { return }
        NSAlert(error: error).runModal()
    }
}
