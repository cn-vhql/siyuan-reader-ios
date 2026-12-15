import Foundation

/// 目录树 / 书架数据源。
///
/// 全部走 `/api/query/sql`（带 `mode: "readonly"`），不用 `/api/filetree/listDocsByPath`：
///
/// 1. **只读保证更强**。`listDocsByPath` 是内部接口（只出现在 `kernel/api/router.go`，
///    不在公开 API 文档里），而 `blocks` 表是公开数据模型，SQL 又由内核强制只读。
/// 2. **一次请求拿到整棵树**。旧实现每展开一层发一次请求，5 层深目录要点 5 次；
///    这里一次 SQL 拿全（实测 246 篇的笔记本结果集只有几十 KB、耗时 0.08s）。
/// 3. **能拿到 `ial`**。`listDocsByPath` 不返回 `title-img` / `icon` 原始串，
///    但封面生成需要它们（62 篇有 CSS 渐变、93 篇有 emoji）。
extension SiYuanAPI {

  /// 文档行的统一列清单。
  ///
  /// `own` 子查询统计「本文档自己有多少个有内容的非文档块」——用来区分
  /// **容器文档**（只是子文档的集合，自身没有正文）与真正的文稿。
  /// 全库实测 36/617 篇是容器，点进去只能看到一串书名链接，
  /// 这正是「目录里显示 n 篇，点进去没有」的来源。
  private static let docColumns = """
  b.id, b.box, b.path, b.hpath, b.content, b.ial, b.sort, b.created, b.updated,
  (select count(*) from blocks c
   where c.root_id = b.id and c.type not in ('d', 'l', 's') and length(c.content) > 0) as own
  """

  /// 拉取整个笔记本的文档树（扁平结果，由 `ShelfStore.buildTree` 组装）。
  ///
  /// **必须显式写 `limit -1`。** 思源的 `/api/query/sql` 有隐式默认 `limit 64`，
  /// 不写就只返回前 64 行、且不报错。实测「实践」笔记本真实 246 篇，
  /// 不带 limit 只返回 64 篇——后 182 篇静默消失，就是「目录显示不全」的根因。
  func fetchDocTree(notebookId: String) async throws -> [ShelfRow] {
    let escaped = Self.sqlEscape(notebookId)
    let sql = """
    select \(Self.docColumns)
    from blocks b
    where b.type = 'd' and b.box = '\(escaped)'
    order by b.path
    limit -1
    """
    let rows = try await runReadOnlySQL(sql)
    return rows.compactMap(Self.decodeShelfRow)
  }

  /// 单个文档的元信息（扉页 / 书架直达用）
  func fetchDocMeta(docId: String) async throws -> ShelfRow? {
    let escaped = Self.sqlEscape(docId)
    let rows = try await runReadOnlySQL(
      """
      select \(Self.docColumns)
      from blocks b
      where b.type = 'd' and b.id = '\(escaped)'
      limit 1
      """
    )
    return rows.first.flatMap(Self.decodeShelfRow)
  }

  /// 全库最近创建的文档（「为你推荐」的「新」来源）
  func fetchRecentDocs(limit: Int = 40) async throws -> [ShelfRow] {
    let rows = try await runReadOnlySQL(
      """
      select \(Self.docColumns)
      from blocks b
      where b.type = 'd'
      order by b.created desc
      limit \(max(1, min(limit, 200)))
      """
    )
    return rows.compactMap(Self.decodeShelfRow)
  }

  /// 全库最近更新的文档（备用：「最近更新」区）
  func fetchUpdatedDocs(limit: Int = 20) async throws -> [ShelfRow] {
    let rows = try await runReadOnlySQL(
      """
      select \(Self.docColumns)
      from blocks b
      where b.type = 'd'
      order by b.updated desc
      limit \(max(1, min(limit, 200)))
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
      created: raw["created"] as? String,
      updated: raw["updated"] as? String,
      ownBlockCount: intValue(raw["own"]) ?? 0
    )
  }

  private static func intValue(_ any: Any?) -> Int? {
    if let value = any as? Int { return value }
    if let value = any as? NSNumber { return value.intValue }
    if let value = any as? String { return Int(value) }
    return nil
  }
}
