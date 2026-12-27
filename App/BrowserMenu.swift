import SwiftUI
import WebKit

enum BrowserViewport: String, CaseIterable {
    case fit = "Fit to Pane"
    case phone = "Phone (390 × 844)"
    case tablet = "Tablet (768 × 1024)"
    case laptop = "Laptop (1280 × 800)"

    var size: CGSize? {
        switch self {
        case .fit: nil
        case .phone: CGSize(width: 390, height: 844)
        case .tablet: CGSize(width: 768, height: 1024)
        case .laptop: CGSize(width: 1280, height: 800)
        }
    }
}

struct BrowserMenu: View {
    let tab: BrowserTab
    @Binding var finding: Bool
    @Binding var viewport: BrowserViewport
    @Binding var clearing: Bool

    var body: some View {
        if tab.control == .ready {
            Button("Take Control", systemImage: "hand.raised", action: tab.takeControl)
            Divider()
        }
        Group {
            Button("Developer Tools", systemImage: "hammer") { tab.inspect() }
                .keyboardShortcut("i", modifiers: [.command, .option])
            Button("Find in Page", systemImage: "magnifyingglass") { finding = true }
                .keyboardShortcut("f")
            Button("Print…", systemImage: "printer") {
                tab.webView.printOperation(with: .shared).run()
            }
            Button("Save Screenshot…", systemImage: "camera") { Task { await tab.saveScreenshot() } }
        }
        .disabled(tab.url == nil)
        Divider()
        Menu("Zoom (\(tab.zoom)%)") {
            Button("Zoom In") { tab.zoom += 10 }.disabled(tab.zoom >= 200)
            Button("Zoom Out") { tab.zoom -= 10 }.disabled(tab.zoom <= 50)
            Button("Actual Size") { tab.zoom = 100 }
        }
        Picker("Viewport", selection: $viewport) {
            ForEach(BrowserViewport.allCases, id: \.self) { option in
                Text(option.rawValue).tag(option)
            }
        }
        .pickerStyle(.menu)
        Divider()
        if let url = tab.url {
            Button("Copy Address", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
            }
            Button("Open in Default Browser", systemImage: "arrow.up.forward.square") {
                NSWorkspace.shared.open(url)
            }
        }
        Button("Show Downloads in Finder", systemImage: "arrow.down.circle") {
            NSWorkspace.shared.open(URL.downloadsDirectory)
        }
        Menu("History") {
            let list = tab.webView.backForwardList
            ForEach(list.forwardList.reversed(), id: \.self) { item in historyItem(item) }
            if let current = list.currentItem {
                Label(current.title ?? current.url.absoluteString, systemImage: "checkmark")
            }
            ForEach(list.backList.reversed(), id: \.self) { item in historyItem(item) }
        }
        .disabled(tab.url == nil)
        Button("Clear Browsing Data…") { clearing = true }
    }

    private func historyItem(_ item: WKBackForwardListItem) -> some View {
        Button(item.title ?? item.url.absoluteString) { tab.webView.go(to: item) }
    }
}

extension BrowserTab {
    func inspect() {
        webView.isInspectable = true
        // WebKit exposes inspection publicly, but opening the local inspector requires a private selector.
        let getter = NSSelectorFromString("_inspector")
        let show = NSSelectorFromString("show")
        if webView.responds(to: getter),
           let inspector = webView.perform(getter)?.takeUnretainedValue() as? NSObject,
           inspector.responds(to: show) {
            inspector.perform(show)
            let detach = NSSelectorFromString("detach")
            if !webView.responds(to: NSSelectorFromString("_setInspectorAttachmentView:")),
               inspector.responds(to: detach) {
                // WebKit ignores detach until the inspector frontend has opened.
                inspector.perform(detach, with: nil, afterDelay: 0.25)
            }
        } else {
            let alert = NSAlert()
            alert.messageText = "Inspect in Safari"
            alert.informativeText = "In Safari’s Develop menu, choose this Mac, then Synth and this page."
            alert.runModal()
        }
    }

    func saveScreenshot() async {
        guard let window = webView.window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Screenshot.png"
        do {
            let image = try await webView.takeSnapshot(configuration: nil)
            guard await panel.beginSheetModal(for: window) == .OK, let destination = panel.url else { return }
            guard let data = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try png.write(to: destination, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

struct BrowserFindBar: View {
    let webView: WKWebView
    @Binding var showing: Bool
    @State private var query = ""
    @State private var missing = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            TextField("Find in page", text: $query)
                .focused($focused)
                .onSubmit { find() }
                .onExitCommand { showing = false }
                .onChange(of: query) { missing = false }
            if missing { Text("No match").foregroundStyle(.secondary) }
            Group {
                Button("Previous", systemImage: "chevron.up") { find(backwards: true) }
                Button("Next", systemImage: "chevron.down") { find() }
            }
            .labelStyle(.iconOnly)
            .disabled(query.isEmpty)
            Button("Done") { showing = false }
        }
        .padding(8)
        .onAppear { focused = true }
    }

    private func find(backwards: Bool = false) {
        guard !query.isEmpty else { return }
        let config = WKFindConfiguration()
        config.backwards = backwards
        config.wraps = true
        webView.find(query, configuration: config) { missing = !$0.matchFound }
    }
}
