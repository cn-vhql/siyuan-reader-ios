import Foundation

/// 思源统一响应信封。
///
/// 必须声明在类型作用域而非 `envelope(_:body:)` 内部：Swift 不允许在泛型函数里嵌套类型。
private struct Envelope<T: Decodable>: Decodable {
  let code: Int
  let msg: String?
  let data: T?
}

/// 思源内核 HTTP API 的**只读**封装。
///
/// 这里刻意只保留查询类接口，不提供任何 create/update/delete/rename/move 能力，
/// 使「客户端只读」成为结构性保证，而不是约定。
struct SiYuanAPI {
  let server: ServerConfig
  private let session: URLSession

  init(server: ServerConfig, session: URLSession = .shared) {
    self.server = server
    self.session = session
  }

  // MARK: - 底层

  /// 拼接接口地址。endpoint 形如 `/api/xxx`，
  /// 用 URL(string:relativeTo:) 而不是 appendingPathComponent，
  /// 后者会把 baseURL 里已有的子路径（如反向代理的 /siyuan）和末尾斜杠处理错。
  private func endpointURL(_ endpoint: String) -> URL? {
    var base = server.baseURL.absoluteString
    if !base.hasSuffix("/") { base += "/" }
    let path = endpoint.hasPrefix("/") ? String(endpoint.dropFirst()) : endpoint
    guard let url = URL(string: path, relativeTo: URL(string: base)) else { return nil }
    return url.absoluteURL
  }

  private func envelope<T: Decodable>(_ endpoint: String, body: [String: Any]) async throws -> T {
    guard let url = endpointURL(endpoint) else { throw APIError.badURL(endpoint) }

    var request = URLRequest(url: url, timeoutInterval: 25)
    request.httpMethod = "POST"
    request.setValue("Token \(server.token)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.httpBody = try JSONSerialization.data(withJSONObject: body)

    let (data, response) = try await session.data(for: request)
    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
      throw APIError.http(http.statusCode)
    }

    do {
      let decoded = try JSONDecoder().decode(Envelope<T>.self, from: data)
      if decoded.code != 0 {
        throw APIError.envelope(code: decoded.code, message: decoded.msg ?? "")
      }
      guard let payload = decoded.data else {
        throw APIError.decoding("data 为空")
      }
      return payload
    } catch let error as APIError {
      throw error
    } catch {
      throw APIError.decoding(error.localizedDescription)
    }
  }

  // MARK: - 只读接口

  /// 连通性与版本探测
  func version() async throws -> String {
    try await envelope("/api/system/version", body: [:])
  }

  func listNotebooks() async throws -> [Notebook] {
    struct Payload: Decodable { let notebooks: [Notebook] }
    let payload: Payload = try await envelope("/api/notebook/lsNotebooks", body: [:])
    return payload.notebooks.filter { !($0.closed ?? false) }
  }

  /// 目录列表。
  ///
  /// 两点来自内核源码（kernel/api/filetree.go 的 listDocsByPathContract）：
  /// 1. `maxListCount` 默认取 `conf.fileTree.maxListCount`，**超出会静默截断**；
  ///    传 0 表示不限制（内核将其视为 math.MaxInt）。
  /// 2. 该接口未出现在官方公开 API 文档中，属于内部接口，不承诺兼容性——
  ///    因此上层必须容忍字段缺失（下文全部用可选类型解码）。
  func listDocs(notebookId: String, path: String = "/") async throws -> [DocFileEntry] {
    struct Payload: Decodable { let files: [DocFileEntry]? }
    let payload: Payload = try await envelope(
      "/api/filetree/listDocsByPath",
      body: ["notebook": notebookId, "path": path, "maxListCount": 0]
    )
    return payload.files ?? []
  }

  /// 全文搜索，分页
  func fullTextSearch(keyword: String, page: Int = 1, pageSize: Int = 20) async throws -> SearchPage {
    struct Payload: Decodable {
      let blocks: [SearchBlock]?
      let matchedBlockCount: Int?
      let matchedRootCount: Int?
      let pageCount: Int?
    }
    let payload: Payload = try await envelope(
      "/api/search/fullTextSearchBlock",
      body: ["query": keyword, "page": page, "pageSize": pageSize, "method": 0, "orderBy": 0]
    )
    return SearchPage(
      blocks: payload.blocks ?? [],
      matchedBlockCount: payload.matchedBlockCount ?? 0,
      matchedRootCount: payload.matchedRootCount ?? 0,
      pageCount: payload.pageCount ?? 0
    )
  }

  /// 导出文档 Markdown（带 frontmatter，正文干净、无块属性噪音）
  ///
  /// `preserveTaskMarkers: true`：默认行为会把 `[/]`（进行中）、`[-]`（已取消）
  /// 一律归一化成 `[X]`，丢失任务状态。传 true 保留原始标记，由前端渲染成对应样式。
  func exportMarkdown(docId: String) async throws -> (markdown: String, hPath: String) {
    struct Payload: Decodable {
      let content: String?
      let hPath: String?
    }
    let payload: Payload = try await envelope(
      "/api/export/exportMdContent",
      body: ["id": docId, "preserveTaskMarkers": true]
    )
    return (payload.content ?? "", payload.hPath ?? "")
  }

  /// 只读 SQL：解析块 / 文档归属关系，用于链接跳转
  /// 只读 SQL。
  ///
  /// 必须显式传 `mode: "readonly"`：官方文档（docs/API.zh-CN.md 的 `/api/query/sql` 段）
  /// 明确说明**省略 mode 时允许单条读写语句**（INSERT/UPDATE/DELETE/DDL 都会真的执行）。
  /// 本地 `hasPrefix("select")` 检查只是门口的栅栏，真正的保证必须来自内核的 readonly 模式。
  func runReadOnlySQL(_ stmt: String) async throws -> [[String: Any]] {
    let normalized = stmt.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard normalized.hasPrefix("select") || normalized.hasPrefix("with") else {
      throw APIError.badURL("仅允许 select / with 查询")
    }

    guard let url = endpointURL("api/query/sql") else { throw APIError.badURL("api/query/sql") }
    var request = URLRequest(url: url, timeoutInterval: 20)
    request.httpMethod = "POST"
    request.setValue("Token \(server.token)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONSerialization.data(withJSONObject: ["stmt": stmt, "mode": "readonly"])

    let (data, response) = try await session.data(for: request)
    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
      throw APIError.http(http.statusCode)
    }

    guard
      let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let rows = root["data"] as? [[String: Any]]
    else {
      throw APIError.decoding("SQL 响应结构异常")
    }
    return rows
  }

  /// 块 ID → 所属文档 ID（用于块引用跳转）
  func documentId(forBlockId blockId: String) async throws -> String? {
    let escaped = blockId.replacingOccurrences(of: "'", with: "''")
    let rows = try await runReadOnlySQL(
      "select root_id as root from blocks where id = '\(escaped)' limit 1"
    )
    return rows.first?["root"] as? String
  }
}
