import Foundation

/// App 全局状态。所有网络请求都经由这里，便于统一处理错误与鉴权失效。
@MainActor
final class AppState: ObservableObject {
  @Published var server: ServerConfig?
  @Published var notebooks: [Notebook] = []
  @Published var isLoadingNotebooks = false
  @Published var lastError: String?

  private(set) var api: SiYuanAPI?

  // MARK: - 启动

  func bootstrap() {
    guard let base = KeychainStore.loadBaseURL(), let url = URL(string: base) else { return }
    guard let token = KeychainStore.load(for: base), !token.isEmpty else {
      // URL 还在但 token 没了（重装/钥匙串被清）：清掉陈旧地址，
      // 否则登录页会预填一个注定连不上的地址
      KeychainStore.clearBaseURL()
      return
    }
    let config = ServerConfig(baseURL: url, token: token)
    server = config
    api = SiYuanAPI(server: config)
  }

  // MARK: - 登录

  func signIn(baseURLText: String, token: String) async -> Bool {
    let text = baseURLText.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)

    guard !text.isEmpty, !trimmedToken.isEmpty else {
      lastError = "请填写思源地址与 API token"
      return false
    }

    var normalized = text
    if !normalized.lowercased().hasPrefix("http://") && !normalized.lowercased().hasPrefix("https://") {
      normalized = "http://" + normalized
    }
    while normalized.hasSuffix("/") { normalized.removeLast() }

    guard let url = URL(string: normalized), url.host != nil else {
      lastError = "地址无效：\(text)"
      return false
    }

    let config = ServerConfig(baseURL: url, token: trimmedToken)
    let candidate = SiYuanAPI(server: config)
    do {
      _ = try await candidate.version()
      server = config
      api = candidate
      KeychainStore.saveBaseURL(normalized)
      KeychainStore.save(token: trimmedToken, for: normalized)
      lastError = nil
      await loadNotebooks()
      return true
    } catch {
      lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
      return false
    }
  }

  func signOut() {
    if let base = KeychainStore.loadBaseURL() {
      KeychainStore.delete(for: base)
      KeychainStore.clearBaseURL()
    }
    server = nil
    api = nil
    notebooks = []
    // 换服务器后 docId 可能撞名，缓存必须清：否则会拿上一个库的同名正文。
    documentCache.removeAllObjects()
    // 单例书架活过 signOut，必须显式清：否则下一个服务器登录后，
    // 阅读页会拿上一个库的树算「下一篇」，跳到一个不存在的文档 id。
    ShelfStore.shared.reset()
  }

  // MARK: - 数据加载

  func loadNotebooks() async {
    guard let api else { return }
    isLoadingNotebooks = true
    defer { isLoadingNotebooks = false }
    do {
      notebooks = try await api.listNotebooks()
      lastError = nil
    } catch {
      lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
  }

  // MARK: - 对外辅助

  /// 已打开过的文档正文。
  ///
  /// 为什么需要：返回上一页再点回来、从「相关内容」绕一圈回到同一篇，是最常见的
  /// 两条路径。有这层缓存的区别是「点下去立刻就有」，而不是再等一次
  /// `exportMdContent` 的往返（局域网也会看到一下空白）。
  ///
  /// **它省的是网络往返，不是 WebView 的启动成本**：保存一篇文档还是会新建一个
  /// `WKWebView`、重新解析 500KB JS。那一块要另做 WebView 池化才能省，本次没做
  /// （见 `docs/DESIGN.md` §12.14）。
  ///
  /// 用 `NSCache` 而不是字典：它自己会响应内存警告，也在后台被压缩。
  /// 总量上限 50 篇，按每篇几十 KB 估，只防失控。
  private let documentCache: NSCache<NSString, CachedDocument> = {
    let cache = NSCache<NSString, CachedDocument>()
    cache.countLimit = 50
    return cache
  }()

  /// 打开文档：拉取 Markdown 并构造阅读器载荷。
  ///
  /// 命中缓存直接返回，不打接口。`forceReload` 只给菜单里的「重新加载」用——
  /// 那是用户明确要求拿服务端最新内容，不能还他一份旧正文。
  func loadDocument(docId: String, fallbackTitle: String = "", forceReload: Bool = false) async throws -> ReaderPayload {
    guard let api else { throw APIError.badURL("未登录") }

    let key = docId as NSString
    if !forceReload, let cached = documentCache.object(forKey: key) {
      return cached.payload
    }

    let (markdown, hPath) = try await api.exportMarkdown(docId: docId)
    let title = hPath.split(separator: "/").last.map(String.init) ?? fallbackTitle
    let payload = ReaderPayload(docId: docId, title: title, markdown: markdown, hPath: hPath)
    documentCache.setObject(CachedDocument(payload), forKey: key)
    return payload
  }
}

/// `NSCache` 只收引用类型。包一层而不是 `NSCache<NSString, ReaderPayloadBox>` 里直接放
/// `ReaderPayload`（它是 struct）。
private final class CachedDocument {
  let payload: ReaderPayload
  init(_ payload: ReaderPayload) { self.payload = payload }
}
