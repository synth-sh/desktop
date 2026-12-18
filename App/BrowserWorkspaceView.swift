import SwiftUI
import WebKit

struct BrowserWorkspaceView: View {
    let tab: BrowserTab
    @State private var address = ""
    @State private var finding = false
    @State private var viewport: BrowserViewport = .fit
    @State private var clearing = false
    @FocusState private var editingAddress: Bool

    private var locked: Bool { tab.control == .synth }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
                .disabled(locked)
            if tab.control != .ready { controlBar }
            if finding && !locked { BrowserFindBar(webView: tab.webView, showing: $finding) }
            Divider()
            if let error = tab.error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                Divider()
            }
            if let size = viewport.size {
                ScrollView([.horizontal, .vertical]) {
                    page.frame(width: size.width, height: size.height)
                }
                .background(.quaternary)
            } else {
                page
            }
        }
        .onChange(of: tab.url, initial: true) {
            if !editingAddress { address = tab.url?.absoluteString ?? "" }
        }
        .onChange(of: locked) {
            if locked {
                editingAddress = false
                address = tab.url?.absoluteString ?? ""
            }
        }
        .confirmationDialog("Clear this tab’s history, cookies and website data?", isPresented: $clearing) {
            Button("Clear Browsing Data", role: .destructive) {
                finding = false
                tab.clearData()
            }
        }
    }

    private var page: some View {
        BrowserWebView(webView: tab.webView)
            .id(ObjectIdentifier(tab.webView))
            .allowsHitTesting(!locked)
            .accessibilityHidden(locked)
            .overlay {
                if tab.url == nil && !tab.isLoading {
                    ContentUnavailableView(
                        "Open a Page", systemImage: "globe",
                        description: Text("Enter an address or ask Synth to open one.")
                    )
                    .background(.background)
                }
                if locked { BrowserCursor(point: tab.cursor) }
            }
    }

    private var controlBar: some View {
        HStack {
            Label(locked ? activity : "You have control", systemImage: locked ? "lock.fill" : "hand.raised.fill")
                .lineLimit(1)
            Spacer()
            Button(locked ? "Take Control" : "Allow Synth") {
                if locked { tab.takeControl() } else { tab.allowSynth() }
            }
            .buttonStyle(.bordered)
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.tint.opacity(0.1))
    }

    private var activity: String {
        switch tab.action {
        case .navigate: "Synth is opening a page"
        case .fill: "Synth is filling a field"
        case .click: "Synth is clicking"
        case .scroll: "Synth is scrolling"
        case .network: "Synth is checking requests"
        case .snapshot: "Synth is reading"
        default: "Synth has control"
        }
    }

    private var toolbar: some View {
        HStack(spacing: 2) {
            tool("Go Back", "chevron.left", tab.goBack).disabled(!tab.canGoBack)
            tool("Go Forward", "chevron.right", tab.goForward).disabled(!tab.canGoForward)
            if tab.isLoading {
                tool("Stop Loading", "xmark", tab.stop)
            } else {
                tool("Reload Page", "arrow.clockwise", tab.reload)
                    .keyboardShortcut("r")
                    .disabled(tab.url == nil)
            }
            TextField("Enter an address", text: $address)
                .textFieldStyle(.plain)
                .focused($editingAddress)
                .onSubmit {
                    editingAddress = false
                    tab.openAddress(address)
                }
                .onExitCommand {
                    address = tab.url?.absoluteString ?? ""
                    editingAddress = false
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(.quaternary, in: .rect(cornerRadius: 9))
                .padding(.horizontal, 4)
            Menu {
                BrowserMenu(tab: tab, finding: $finding, viewport: $viewport, clearing: $clearing)
            } label: {
                Image(systemName: "ellipsis").frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Browser Options")
            .accessibilityLabel("Browser Options")
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 6)
    }

    private func tool(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(title)
        .accessibilityLabel(title)
    }
}

private struct BrowserCursor: View {
    let point: CGPoint?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let target = point ?? CGPoint(x: 0.5, y: 0.5)
            Image(systemName: "cursorarrow")
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(.indigo)
                .shadow(color: .white, radius: 1)
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                .position(x: target.x * geometry.size.width + 6, y: target.y * geometry.size.height + 10)
                .opacity(point == nil ? 0 : 1)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: point)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct BrowserWebView: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
