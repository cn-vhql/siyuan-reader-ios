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
    // 单例书架活过 signOut，必须显式清：否则下一个服务器登录后，
    // 阅读页会拿上一个库的树算「下一篇」，跳到一个不存在的文档 id。
    ShelfStore.shared.reset()
    // 底部栏的隐藏计数也可能带着上一个会话的残留，一并清掉。
    TabBarState.shared.reset()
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

  /// 打开文档：拉取 Markdown 并构造阅读器载荷
  func loadDocument(docId: String, fallbackTitle: String = "") async throws -> ReaderPayload {
    guard let api else { throw APIError.badURL("未登录") }
    let (markdown, hPath) = try await api.exportMarkdown(docId: docId)
    let title = hPath.split(separator: "/").last.map(String.init) ?? fallbackTitle
    return ReaderPayload(docId: docId, title: title, markdown: markdown, hPath: hPath)
  }
}
