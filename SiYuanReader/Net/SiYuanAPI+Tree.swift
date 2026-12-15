import Foundation

/// 目录树 / 书架数据源。
///
/// 全部走 `/api/query/sql`（带 `mode: "readonly"`），不用 `/api/filetree/listDocsByPath`：
///
/// 1. **只读保证更强**。`listDocsByPath` 是内部接口（只出现在 `kernel/api/router.go`，
///    不在公开 API 文档里），而 `blocks` 表是公开数据模型，SQL 又由内核强制只读。
/// 2. **一次请求拿到整棵树**。旧实现每展开一层发一次请求，5 层深目录要点 5 次；
///    这里一次 SQL 拿全（实测 246 篇的笔记本结果集只有几十 KB）。
/// 3. **能拿到 `ial`**。`listDocsByPath` 不返回 `title-img` / `icon` 原始串，
///    但封面生成需要它们（62 篇有 CSS 渐变、93 篇有 emoji）。
extension SiYuanAPI {

  /// 拉取整个笔记本的文档树（扁平结果，由 `ShelfStore.buildTree` 组装）。
  ///
  /// 只取文档块（`type = 'd'`），不碰标题/段落——那些在阅读时由导出接口给。
  func fetchDocTree(notebookId: String) async throws -> [ShelfRow] {
    let escaped = Self.sqlEscape(notebookId)
    let sql = """
    select id, box, path, hpath, content, ial, sort, updated
    from blocks
    where type = 'd' and box = '\(escaped)'
    order by path
    """
    let rows = try await runReadOnlySQL(sql)
    return rows.compactMap(Self.decodeShelfRow)
  }

  /// 单个文档的元信息（扉页 / 书架直达用）
  func fetchDocMeta(docId: String) async throws -> ShelfRow? {
    let escaped = Self.sqlEscape(docId)
    let rows = try await runReadOnlySQL(
      "select id, box, path, hpath, content, ial, sort, updated from blocks where type = 'd' and id = '\(escaped)' limit 1"
    )
    return rows.first.flatMap(Self.decodeShelfRow)
  }

  /// 全库最近更新的文档（「最近更新」区用）
  func fetchRecentDocs(limit: Int = 12) async throws -> [ShelfRow] {
    let rows = try await runReadOnlySQL(
      """
      select id, box, path, hpath, content, ial, sort, updated
      from blocks
      where type = 'd'
      order by updated desc
      limit \(max(1, min(limit, 100)))
      """
    )
    return rows.compactMap(Self.decodeShelfRow)
  }

  // MARK: - 解码

  /// SQL 结果里数字可能以 `Int` / `String` / `NSNumber` 三种形态出现
  /// （内核 JSON 序列化路径不同），必须容忍全部。
  private static func decodeShelfRow(_ raw: [String: Any]) -> ShelfRow? {
    guard let id = raw["id"] as? String else { return nil }
    return ShelfRow(
      id: id,
      box: (raw["box"] as? String) ?? "",
      path: (raw["path"] as? String) ?? "/\(id).sy",
      hpath: raw["hpath"] as? String,
      content: raw["content"] as? String,
      ial: raw["ial"] as? String,
      sort: intValue(raw["sort"]),
      updated: raw["updated"] as? String
    )
  }

  private static func intValue(_ any: Any?) -> Int? {
    if let value = any as? Int { return value }
    if let value = any as? NSNumber { return value.intValue }
    if let value = any as? String { return Int(value) }
    return nil
  }
}
