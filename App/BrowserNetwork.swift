import WebKit

enum BrowserNetwork {
    @MainActor
    static func install(in controller: WKUserContentController, world: WKContentWorld) {
        controller.addUserScript(WKUserScript(
            source: collect, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world
        ))
        controller.addUserScript(WKUserScript(
            source: observe, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page
        ))
    }

    // WebKit resource timing entries can omit even same-origin response statuses.
    private static let observe = #"""
    (() => {
        const report = (kind, method, address, status, start) => {
            try {
                const url = new URL(address, location.href);
                if (!["http:", "https:"].includes(url.protocol)) return;
                const detail = JSON.stringify([kind, method, url.origin + url.pathname, status, start]);
                window.dispatchEvent(new CustomEvent("synth-request", { detail }));
            } catch {}
        };
        const fetch = window.fetch;
        window.fetch = function(input, options) {
            const start = performance.now();
            const pending = fetch.apply(this, arguments);
            const address = input instanceof Request ? input.url : input;
            const method = options?.method || (input instanceof Request ? input.method : "GET");
            pending.then(response => report("fetch", method, address, response.status, start),
                         () => report("fetch", method, address, 0, start));
            return pending;
        };
        const open = XMLHttpRequest.prototype.open;
        const send = XMLHttpRequest.prototype.send;
        const requests = new WeakMap();
        XMLHttpRequest.prototype.open = function(method, url) {
            const result = open.apply(this, arguments);
            requests.set(this, [method, url]);
            return result;
        };
        XMLHttpRequest.prototype.send = function() {
            const request = requests.get(this);
            const start = performance.now();
            if (request) this.addEventListener("loadend", () => {
                report("xmlhttprequest", ...request, this.status, start);
            }, {once:true});
            return send.apply(this, arguments);
        };
    })();
    """#

    private static let collect = #"""
    globalThis.synthRequests = [];
    window.addEventListener("synth-request", event => {
        try {
            if (typeof event.detail !== "string" || event.detail.length > 4096) return;
            const [kind, method, path, status, start] = JSON.parse(event.detail);
            if (!["fetch", "xmlhttprequest"].includes(kind)) return;
            if (typeof method !== "string" || !/^[a-z]{1,16}$/i.test(method) ||
                !Number.isInteger(status) || status < 0 || status > 599 || !Number.isFinite(start)) return;
            const url = new URL(path);
            if (!["http:", "https:"].includes(url.protocol)) return;
            const requests = globalThis.synthRequests;
            requests.push({kind, method: method.toUpperCase(), path: url.origin + url.pathname, status, start});
            if (requests.length > 80) requests.shift();
        } catch {}
    });
    """#
}
