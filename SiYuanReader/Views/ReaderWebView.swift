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
  /// 正文底部需要额外留出的空间（pt）。
  ///
  /// 由 Swift 算、交给 JS 设成 `body` 的 `padding-bottom`：本页的「下一篇」条是
  /// `overlay` 盖在正文上的，不把这段空间让出来，最后一行就会压在条下面。
  /// 不能用 CSS 的 `env(safe-area-inset-bottom)` 代替：webView 铺到了屏幕底部，
  /// 那里实测拿到的是 0。
  let bottomInset: CGFloat

  /// JS 桥回调（WebKit 在主线程回调，闭包按 MainActor 声明，
  /// 避免与非隔离上下文互转触发 actor 隔离诊断）
  var onSiYuanLink: @MainActor (String) -> Void
  var onExternalLink: @MainActor (String) -> Void
  /// 在文档顶部继续下拉时触发（→「下一篇」）。
  /// 用可选闭包：不是每个宿主都想要这个手势，不传就相当于不存在。
  var onPullNext: (@MainActor () -> Void)?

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
    context.coordinator.applyBottomInset(bottomInset)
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
    /// 已下发的底部留白（pt），避免每帧重复注入同一段 JS。
    private var appliedBottomInset: CGFloat = -1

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

    /// 把「下一篇」条 / 家指示条的高度交给页面，作为正文的底部留白。
    ///
    /// **每次都下发绝对值，不做增量累加**：视图高度变化（出现/消失「下一篇」条、
    /// 旋转、从 iPad 分屏恢复）只会让这个数字变成另一个绝对值，
    /// 累加式更新在这些场景里会越积越多。
    func applyBottomInset(_ inset: CGFloat) {
      guard !isTornDown, isPageReady else { return }
      guard abs(inset - appliedBottomInset) > 0.5 else { return }
      appliedBottomInset = inset
      let px = String(format: "%.1f", Double(inset))
      webView?.evaluateJavaScript(
        "window.ReaderApp && window.ReaderApp.setBottomInset(\(px));",
        completionHandler: nil
      )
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
        // 页面就绪后补发底部留白（进入阅读页前它可能已经算好了，
        // 但那时页面还没 ready，`applyBottomInset` 会提前返回）。
        appliedBottomInset = -1
        applyBottomInset(parent.bottomInset)
        if let pending = pendingPayload {
          pendingPayload = nil
          renderedKey = Self.key(for: pending)
          render(pending)
        }
      case "siyuanLink":
        if let href = body["href"] as? String { parent.onSiYuanLink(href) }
      case "externalLink":
        if let href = body["href"] as? String { parent.onExternalLink(href) }
      case "nextDoc":
        parent.onPullNext?()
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
