import SwiftUI
import UIKit
import WebKit

/// Lightweight Charts (Apache-2.0) bundled locally in a WKWebView, fed with our own data. The built-in TradingView
/// attribution logo stays on, as the license requires.
struct ChartWebView: UIViewRepresentable {
    let payloadJSON: String?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.navigationDelegate = context.coordinator
        context.coordinator.webView = view
        if let url = Bundle.main.url(forResource: "chart", withExtension: "html") {
            view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.pending = payloadJSON
        context.coordinator.flush()
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        weak var webView: WKWebView?
        var pending: String?
        private var loaded = false
        private var lastSent: String?

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            loaded = true
            flush()
        }

        func flush() {
            guard loaded, let webView, let pending, pending != lastSent else { return }
            lastSent = pending
            webView.evaluateJavaScript("window.render(\(pending));")
        }
    }
}

extension UIColor {
    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }
}

struct ChartSection: View {
    let daily: [Bar]
    let intraday: [Bar]
    let snapshot: TickerSnapshot?
    let plan: LevelPlan?
    let earningsDates: [Date]

    @Environment(\.colorScheme) private var scheme
    @State private var timeframe: ChartTimeframe = .daily
    @State private var overlays = ChartOverlays()
    @State private var showOverlays = false

    var body: some View {
        Panel("Chart") {
            Picker("Timeframe", selection: $timeframe) {
                ForEach(ChartTimeframe.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            ChartWebView(payloadJSON: payload)
                .frame(height: 320)
                .overlay {
                    if payload == nil { Text("No bars for this timeframe.").font(Theme.small).foregroundStyle(Theme.inkFaint) }
                }

            DisclosureGroup("Overlays", isExpanded: $showOverlays) {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    GridRow { toggle("SMA 50", $overlays.sma50); toggle("SMA 200", $overlays.sma200) }
                    GridRow { toggle("EMA 9", $overlays.ema9); toggle("EMA 21", $overlays.ema21) }
                    GridRow { toggle("VWAP (5M)", $overlays.vwap); toggle("Support / resistance", $overlays.levels) }
                    GridRow { toggle("Entry / stop / target", $overlays.plan); toggle("Earnings", $overlays.earnings) }
                }
                .padding(.top, 4)
            }
            .font(Theme.small)
            .foregroundStyle(Theme.inkSoft)
        }
    }

    private func toggle(_ title: String, _ binding: Binding<Bool>) -> some View {
        Toggle(title, isOn: binding).font(Theme.small).toggleStyle(.switch).tint(Theme.ink)
    }

    private var payload: String? {
        let traits = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
        func hex(_ color: Color) -> String { UIColor(color).resolvedColor(with: traits).hexString }
        let palette = ChartPalette(sheet: hex(Theme.sheet), rule: hex(Theme.rule), ink: hex(Theme.ink), inkSoft: hex(Theme.inkSoft),
                                   seal: hex(Theme.seal), gain: hex(Theme.gain), loss: hex(Theme.loss))
        return ChartPayload.json(timeframe: timeframe, daily: daily, intraday: intraday, overlays: overlays,
                                 snapshot: snapshot, plan: plan, earningsDates: earningsDates, palette: palette)
    }
}
