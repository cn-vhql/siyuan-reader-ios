import SwiftUI
import WebKit

/// WKWebView 的 SwiftUI 封装。
///
/// - 用 `loadFileURL` 载入内置 `webassets/index.html`（离线、不联网）
/// - 注册 `siyuan-asset://` 处理思源鉴权图片
/// - 通过 `reader` messageHandler 接收 JS 事件（ready / siyuanLink / externalLink / rendered）
struct ReaderWebView: UIViewRepresentable {
  let api: SiYuanAPI
  let payload: ReaderPayload?
  let isDark: Bool

  /// JS 桥回调（WebKit 在主线程回调，闭包按 MainActor 声明，
  /// 避免与非隔离上下文互转触发 actor 隔离诊断）
  var onSiYuanLink: @MainActor (String) -> Void
  var onExternalLink: @MainActor (String) -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator(self)
  }

  func makeUIView(context: Context) -> WKWebView {
    let config = WKWebViewConfiguration()
    config.allowsInlineMediaPlayback = true
    config.dataDetectorTypes = []

    let controller = WKUserContentController()
    controller.add(context.coordinator, name: "reader")
    config.userContentController = controller

    config.setURLSchemeHandler(AssetSchemeHandler(api: api), forURLScheme: AssetSchemeHandler.scheme)

    let webView = WKWebView(frame: .zero, configuration: config)
    webView.isOpaque = false
    webView.backgroundColor = .clear
    webView.scrollView.backgroundColor = .clear
    webView.scrollView.contentInsetAdjustmentBehavior = .always
    webView.navigationDelegate = context.coordinator
    webView.allowsBackForwardNavigationGestures = false

    context.coordinator.attach(webView)
    context.coordinator.loadBundledPage(in: webView)
    return webView
  }

  func updateUIView(_ webView: WKWebView, context: Context) {
    context.coordinator.parent = self
    context.coordinator.applyTheme(isDark)
    context.coordinator.apply(payload: payload)
  }

  static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
    coordinator.detach()
    webView.stopLoading()
    webView.configuration.userContentController.removeScriptMessageHandler(forName: "reader")
  }

  // MARK: - Coordinator

  /// Coordinator 整体是 `@MainActor`（要访问 `ReaderWebView` 的 @MainActor 回调）。
  /// 但 `WKScriptMessageHandler` / `WKNavigationDelegate` 的要求是 nonisolated，
  /// 所以这两个回调标 `nonisolated` 后显式 hop 回主线程。
  /// 注意：不能用 `@preconcurrency` 修饰 conformance——那是 Swift 6 才支持的语法，
  /// Xcode 15（Swift 5.9/5.10）会直接报 “attribute can only be applied to declarations, not types”。
  @MainActor
  final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    var parent: ReaderWebView
    private weak var webView: WKWebView?
    private var isPageReady = false
    /// 已渲染内容的指纹（docId + 正文长度 + 内容哈希），用于避免重复注入大段 Markdown。
    /// 哈希用 Swift 的 Hasher（每次进程启动种子不同，但对「同一次运行内比较」完全够用）。
    private var renderedKey: String?
    /// 视图已销毁。WebKit 的回调可能晚于 dismantle 到达，必须挡住，
    /// 否则会对已释放的 webView 调 evaluateJavaScript。
    private var isTornDown = false
    private var pendingPayload: ReaderPayload?

    init(_ parent: ReaderWebView) {
      self.parent = parent
    }

    func attach(_ webView: WKWebView) {
      self.webView = webView
    }

    func detach() {
      isTornDown = true
      webView = nil
      pendingPayload = nil
      renderedKey = nil
    }

    func loadBundledPage(in webView: WKWebView) {
      guard
        let indexURL = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "webassets")
          ?? Bundle.main.url(forResource: "index", withExtension: "html")
      else {
        assertionFailure("webassets/index.html 未打包进 App")
        return
      }
      webView.loadFileURL(indexURL, allowingReadAccessTo: indexURL.deletingLastPathComponent())
    }

    // MARK: 主题

    func applyTheme(_ isDark: Bool) {
      guard !isTornDown, isPageReady else { return }
      webView?.evaluateJavaScript("window.ReaderApp && window.ReaderApp.setTheme(\(isDark));", completionHandler: nil)
    }

    // MARK: 内容

    func apply(payload: ReaderPayload?) {
      guard !isTornDown, let payload else { return }
      guard isPageReady else {
        pendingPayload = payload
        return
      }
      let key = Self.key(for: payload)
      if renderedKey == key { return }
      renderedKey = key
      render(payload)
    }

    private static func key(for payload: ReaderPayload) -> String {
      "\(payload.docId)-\(payload.markdown.count)-\(payload.markdown.hashValue)"
    }

    private func render(_ payload: ReaderPayload) {
      guard !isTornDown, let webView else { return }
      guard
        let data = try? JSONSerialization.data(withJSONObject: ["markdown": payload.markdown]),
        let json = String(data: data, encoding: .utf8)
      else { return }

      let script = """
      (function(){
        var payload = \(json);
        window.scrollTo(0, 0);
        window.ReaderApp.render(payload.markdown);
      })();
      """
      webView.evaluateJavaScript(script, completionHandler: nil)
    }

    // MARK: WKScriptMessageHandler

    nonisolated func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
      // WKScriptMessage.body 在主 actor 上隔离（WKScriptMessage.h 里声明为 readonly copy id body）；
      // 在 nonisolated 上上下文里直接读，Swift 6 语言模式下会报错。
      // 注意不能用 MainActor.assumeIsolated：它要求 iOS 17，而本项目支持 iOS 15。
      // 这里只把读取移进 @MainActor 闭包，不在非隔离上下文里触碰 body。
      Task { @MainActor [weak self] in
        self?.handle(body: message.body)
      }
    }

    private func handle(body: Any) {
      guard let body = body as? [String: Any], let type = body["type"] as? String else { return }

      switch type {
      case "ready":
        guard !isTornDown else { return }
        isPageReady = true
        applyTheme(parent.isDark)
        if let pending = pendingPayload {
          pendingPayload = nil
          renderedKey = Self.key(for: pending)
          render(pending)
        }
      case "siyuanLink":
        if let href = body["href"] as? String { parent.onSiYuanLink(href) }
      case "externalLink":
        if let href = body["href"] as? String { parent.onExternalLink(href) }
      default:
        break
      }
    }

    // MARK: WKNavigationDelegate

    nonisolated func webView(
      _ webView: WKWebView,
      didFailProvisionalNavigation navigation: WKNavigation!,
      withError error: Error
    ) {
      let detail = error.localizedDescription
      // 载入内置页面失败属于打包问题，只在 Debug 断言，避免线上崩溃
      Task { @MainActor in
        assertionFailure("WebView 载入失败：\(detail)")
      }
    }
  }
}
