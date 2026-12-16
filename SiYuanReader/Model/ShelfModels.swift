import Foundation
import SwiftUI

// MARK: - 文档节点

/// 一次性拉全树后的节点。
///
/// 与旧的 `DocNode` 的关键区别：**子节点在构造时就已存在**，
/// 折叠/展开纯本地、零请求、零 loading 竞态。
final class ShelfNode: Identifiable {
  let id: String
  let title: String
  /// 逻辑路径（`/金融/货币金融学`），用于面包屑
  let hpath: String
  /// 树键：`金融/货币金融学`（去掉前导斜杠与 .sy 后缀）
  let key: String
  let notebookId: String
  let emoji: String?
  let coverColors: [Color]?
  let created: String?
  let updated: String?
  /// 直接子文档数
  let childCount: Int
  /// 全部后代数（不含自己）
  let descendantCount: Int
  /// 自己有多少个有内容的非文档块（0 = 自身没有正文）
  let ownBlockCount: Int
  let sort: Int

  var expanded = false
  var children: [ShelfNode] = []

  init(
    row: ShelfRow,
    key: String,
    childCount: Int,
    descendantCount: Int
  ) {
    self.id = row.id
    self.title = row.title
    self.hpath = row.hpath ?? "/" + key
    self.key = key
    self.notebookId = row.box
    self.emoji = row.emoji
    self.coverColors = row.coverColors
    self.created = row.created
    self.updated = row.updated
    self.childCount = childCount
    self.descendantCount = descendantCount
    self.ownBlockCount = row.ownBlockCount
    self.sort = row.sort ?? 0
  }

  var hasChildren: Bool { !children.isEmpty }

  /// 自身有没有正文。
  ///
  /// 思源里几乎每个文档都会有几个空段落块，`own` 的 SQL 已经过滤了
  /// `length(content) = 0`，所以 0 就是真的没有可读内容。
  var hasOwnContent: Bool { ownBlockCount > 0 }

  /// **容器文档**：有子文档但自己没有正文。
  ///
  /// 典型形态就是作者建一个顶层文档当"文件夹"，正文只放一串指向子文档的
  /// 书名链接。全库实测 36/617 篇。点进阅读页只能看到那串链接（甚至空白），
  /// 用户的理解是「显示 n 篇，点进去没有」——所以目录里把它降级成**展开器**，
  /// 不进入阅读页。
  var isContainer: Bool { hasChildren && !hasOwnContent }

  /// 面包屑（去掉前导斜杠）
  var breadcrumb: [String] { key.split(separator: "/").map(String.init) }

  /// 按先序拉平（"上一章/下一章"用）
  func flatten() -> [ShelfNode] {
    var out: [ShelfNode] = [self]
    for child in children { out.append(contentsOf: child.flatten()) }
    return out
  }

  /// 目录项：一章正文，或者一个「卷」（容器文档）。
  ///
  /// ## 为什么卷也要占一行
  ///
  /// 之前 `toc()` 把容器整个跳过，只留它的子节点。结果是**卷本身从目录里消失了**——
  /// 一个空卷（有子文档但子文档都没写内容，或者卷下面还没建文档）在目录里
  /// 一行都不出现，用户只会觉得「这里少了一块」。
  ///
  /// 卷现在是一行**不编号**的标题行：它不占「第 N 章」的号，
  /// 但它在目录里可见，并且它的子章节缩进在它下面。
  struct TocItem: Identifiable {
    let node: ShelfNode
    let depth: Int
    /// 阅读顺序的序号（1-based）。卷为 nil——卷不是一章。
    let number: Int?

    var id: String { node.id }
    var isVolume: Bool { number == nil }
  }

  /// 目录 = 阅读顺序：先序遍历，卷占一行但不编号。
  ///
  /// 为什么需要一个单独的方法：扉页目录要编号、「读至第 N 章」、「从第一章开始」
  /// 要取第一个可读节点。这三处以前各自在 `flatten()` 上做过滤，于是踩了同一个坑：
  ///
  /// - `firstChapter` = `flatten().first { $0.id != book.id }`——
  ///   第一个子级若是容器（有子文档、自己没正文），点「开始阅读」就打开空白页；
  /// - `chapterIndex` = `flatten()` 的下标，而 `flatten()` **包含容器**，
  ///   于是第一版真实章节显示成「第 2 章」。
  ///
  /// 现在只有一个定义：**卷不算一章**。所以「第 N 章」里的 N
  /// 是用户数得出来的那个数（可读文档的序号），不是树里的位置。
  ///
  /// - 根（书自己）不进目录。
  /// - 无正文、无子文档的空叶子跳过：点进去是空白页，编号也会凭空断一号。
  /// - 卷即使没有可读子节点也保留一行，否则用户会以为这块内容丢了。
  func toc() -> [TocItem] {
    var out: [TocItem] = []
    var counter = 0
    appendToc(into: &out, counter: &counter, depth: 0)
    return out
  }

  private func appendToc(into out: inout [TocItem], counter: inout Int, depth: Int) {
    for child in children {
      if child.isContainer {
        // 卷：占一行，不编号。没有可读子节点时也留着——
        // 直接消失会让用户以为这里的结构坏了。
        out.append(TocItem(node: child, depth: depth, number: nil))
        child.appendToc(into: &out, counter: &counter, depth: depth + 1)
        continue
      }

      // 空叶子（没正文也没子文档）不占位
      if !child.hasOwnContent { continue }

      counter += 1
      out.append(TocItem(node: child, depth: depth, number: counter))
      child.appendToc(into: &out, counter: &counter, depth: depth + 1)
    }
  }

  /// 只包含可读章节（剔除卷行），用于「第一篇」「第 N 章」「下一篇」。
  func readableToc() -> [TocItem] { toc().filter { $0.number != nil } }
}

// MARK: - SQL 行

/// `select id, box, path, hpath, content, ial, sort, created, updated, <own> from blocks where type='d'`
struct ShelfRow: Decodable {
  let id: String
  let box: String
  let path: String
  let hpath: String?
  let content: String?
  let ial: String?
  let sort: Int?
  let created: String?
  let updated: String?
  /// 自身有内容的非文档块数量（见 `SiYuanAPI.docColumns` 的 `own` 子查询）
  let ownBlockCount: Int
  /// 正文采样（标题 + 前几段），供「为你推荐」做内容相似度计算。
  /// 空字符串 = 自身没有正文（容器 / 归档夹），这类文档不应被推荐。
  let sample: String

  /// 全文字符数（所有后代块 content 之和）
  let totalTextLength: Int
  /// 最长一个段落的字符数
  let maxParagraphLength: Int
  /// 子文档数（由 `ShelfStore` 在本地按 `parentKey` 聚合后回填，
  /// 见 `SiYuanAPI.fetchDocTree` 的注释：不做成 SQL 关联子查询）
  var childDocCount: Int = 0

  /// 这篇文档是「目录页」吗——即它本身没什么可读正文，只是一个索引。
  ///
  /// 「为你推荐」必须排除这类文档：推荐一篇目录，点进去只有一串书名链接，
  /// 与「推荐一本书然后让用户再选」是同一个毛病。
  ///
  /// 判定用两个**实测出来**的信号（全库 617 篇的统计见 docs/DESIGN.md §14）：
  ///
  /// - `childDocCount > 0`：有子文档。这类文档在书架上本来就是「书」，
  ///   推荐位要推的是书里的一篇，不是书本身（98/617）。
  /// - `maxParagraphLength < 80` 且正文有量：整篇没有一段超过 80 字，
  ///   说明它是标题/链接的堆叠，不是文章（73/617 个叶子符合）。
  ///
  /// 剩下的 437 个叶子才是真正的可读文章。
  var isIndexDocument: Bool {
    if childDocCount > 0 { return true }
    // 几乎空的文档（daily note 里的空日期页）也不推
    if totalTextLength < 100 { return true }
    // 没有一段超过 80 字 = 列表/目录，不是文章
    return maxParagraphLength < 80
  }

  var title: String {
    let trimmed = (content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.isEmpty { return trimmed }
    // 空标题文档：用文件名兜底，别显示空白行
    let file = (path as NSString).lastPathComponent
    let stem = file.hasSuffix(".sy") ? String(file.dropLast(3)) : file
    return stem.isEmpty ? "未命名文档" : stem
  }

  /// ial 里的 `icon="1f4d5"` 是 Unicode codepoint，转成 emoji
  var emoji: String? {
    guard let ial,
          let range = ial.range(of: #"icon="[0-9a-fA-F]{4,6}""#, options: .regularExpression)
    else { return nil }
    let matched = String(ial[range])
    let hex = matched.dropFirst("icon=\"".count).dropLast()
    guard let code = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(code) else { return nil }
    return String(Character(scalar))
  }

  /// ial 里的 `title-img` 内联样式。实测库里没有真图片，全是 CSS 渐变。
  var titleImgStyle: String? {
    guard let ial,
          let range = ial.range(of: #"title-img="[^"]*""#, options: .regularExpression)
    else { return nil }
    var text = String(ial[range])
    text.removeFirst("title-img=\"".count)
    text.removeLast()
    return text.isEmpty ? nil : text
  }

  var coverColors: [Color]? {
    titleImgStyle.flatMap { CoverPalette.colors(fromTitleImg: $0) }
  }

  /// `/金融/货币金融学.sy` → `["金融", "货币金融学"]`
  var pathComponents: [String] {
    path.split(separator: "/").map { component -> String in
      let text = String(component)
      return text.hasSuffix(".sy") ? String(text.dropLast(3)) : text
    }
  }

  /// `/金融/货币金融学` （无前导斜杠、无后缀）
  var key: String { pathComponents.joined(separator: "/") }

  /// 父文档的 key（顶层文档为 nil）。
  ///
  /// 用它数子文档：`path` 的最后一段去掉就得到父路径。本地一次遍历即可，
  /// 不需要在 SQL 里做前缀匹配（那会把查询拖慢 200 倍）。
  var parentKey: String? {
    let parts = pathComponents
    guard parts.count > 1 else { return nil }
    return parts.dropLast().joined(separator: "/")
  }

  /// 回填子文档数（本机聚合，见 `SiYuanAPI.fetchDocTree`）。
  func withSubtreeDocCount(_ count: Int) -> ShelfRow {
    var copy = self
    copy.childDocCount = count
    return copy
  }

  var depth: Int { pathComponents.count }
}

// MARK: - 书

/// 书架格子里的一张卡。
///
/// 两种形态，共用一个类型、共用一套布局，但**视觉和交互不同**：
/// - `.book`：有子文档的顶层文档（一本书）
/// - `.single`：没有子文档的顶层文档（一篇文稿）
///
/// 之所以不拆成两个类型，是因为它们除了 `kind` 之外所有字段都一样，
/// 拆开会让「散篇」列表、推荐区、搜索跳转都要写两套分支。
struct Book: Identifiable, Hashable {
  enum Kind: Hashable {
    case book
    case single
  }

  let id: String
  let title: String
  let notebookId: String
  let notebookName: String
  /// 直接子文档数
  let chapterCount: Int
  let descendantCount: Int
  let emoji: String?
  let coverColors: [Color]?
  let created: String?
  let updated: String?

  /// 有子文档 = 书；否则 = 单篇文稿。
  ///
  /// 判断依据只有子文档数，不看正文——因为「容器文档」这类
  /// （有子文档、自己没正文）在书架层仍然是一本书，只是进入目录后
  /// 会被降级成展开器（见 `ShelfNode.isContainer`）。
  var kind: Kind { chapterCount > 0 ? .book : .single }

  var subtitle: String? {
    switch kind {
    case .book:
      guard chapterCount > 0 else { return nil }
      // 有卷的书，`chapterCount` 是**直接子节点数**，其中一部分是卷不是章；
      // 而 `descendantCount` 才是可读文档总数。两者不等时以篇数为准，
      // 否则会出现「1 章 · 共 12 篇」这种自相矛盾的副标题。
      return descendantCount == chapterCount
        ? "\(chapterCount) 篇"
        : "\(descendantCount) 篇"
    case .single:
      guard let updated, updated.count >= 8 else { return nil }
      return DocDateFormat.compact(updated)
    }
  }

  static func == (lhs: Book, rhs: Book) -> Bool { lhs.id == rhs.id }
  func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// MARK: - 书架数据

/// 一个笔记本的书架切片。
struct ShelfSection: Identifiable {
  let notebook: Notebook
  /// 有子文档的顶层文档（书）
  let books: [Book]
  /// 没有子文档的顶层文档（单篇文稿）
  let looseDocs: [Book]

  var id: String { notebook.id }
}

/// 「为你推荐」的一批。
///
/// 每一项带一个 `reason`：满屏封面里，用户需要一句“为什么给我推这个”
/// 才能分辨这是推荐而不是随便排的。理由完全由本地信号得出（最近打开 / 新建 / 更新），
/// 不伪造任何个性化数据。
struct RecommendItem: Identifiable, Hashable {
  let book: Book
  let reason: String
  /// 被推荐的**文档** id。等于 `book.id`（推荐项一律包装成单篇），
  /// 单独留一个字段是为了让「推荐的是哪一篇」在类型上显式可见。
  let docId: String
  /// 引擎算出的分数，仅用于调试与稳定排序
  let score: Double

  var id: String { docId }
}

struct ShelfRecommendation: Identifiable {
  let items: [RecommendItem]
  let index: Int

  var id: Int { index }
  var books: [Book] { items.map(\.book) }
}

@MainActor
final class ShelfStore: ObservableObject {
  /// 全局唯一实例。
  ///
  /// 阅读页需要拿「同目录下的下一篇」，而那个关系只存在于书架树里。
  /// 把树再做一份给阅读页既浪费又容易不同步，所以改成共享一份。
  ///
  /// **但阅读页不 `@ObservedObject` 它**（见 `ReaderView.nextEntry(after:)`）：
  /// 阅读页位于深栈顶端，一重绘就可能被 iOS 15 弹掉；它只需要一次快照，
  /// 不需要跟着 `sections` 的发布重算。
  static let shared = ShelfStore()

  @Published private(set) var sections: [ShelfSection] = []
  @Published private(set) var isLoading = false
  @Published private(set) var errorText: String?
  /// 「为你推荐」当前展示的一批
  @Published private(set) var recommendation: ShelfRecommendation?

  /// 全树缓存：notebookId → 顶层节点。进书时不再发请求。
  private(set) var trees: [String: [ShelfNode]] = [:]
  private var loaded = false

  /// 全库文档行快照（含正文采样），供「为你推荐」按内容排序。
  ///
  /// 不复用 `trees`：树是**顶层**结构，而推荐要的是每一篇可读文档。
  /// 一份扁平数组比反复遍历所有子树便宜，且推荐算法需要 `sample`
  /// 这种只在这里存的字段。
  private var documents: [ShelfRow] = []
  /// notebookId → 笔记本名（推荐卡片要显示来源）
  private var notebookNames: [String: String] = [:]

  /// 推荐候选池（每次加载重算，换一批只在这批里轮转，不再发请求）
  private var recommendPool: [RecommendItem] = []
  private var recommendBatches: [[RecommendItem]] = []
  private var recommendCursor = 0

  /// 推荐每批的条数
  private let recommendBatchSize = 6

  func loadIfNeeded(api: SiYuanAPI, notebooks: [Notebook], force: Bool = false) async {
    guard force || !loaded else { return }
    guard !notebooks.isEmpty else { return }
    isLoading = true
    errorText = nil
    defer { isLoading = false }

    var newTrees: [String: [ShelfNode]] = [:]
    var newSections: [ShelfSection] = []
    var newDocuments: [ShelfRow] = []
    var newNames: [String: String] = [:]
    var firstError: String?

    for notebook in notebooks {
      do {
        let rows = try await api.fetchDocTree(notebookId: notebook.id)
        let roots = Self.buildTree(rows: rows, notebookId: notebook.id)
        newTrees[notebook.id] = roots
        newDocuments.append(contentsOf: rows)
        newNames[notebook.id] = notebook.name

        let all = roots.map { node in
          Book(
            id: node.id,
            title: node.title,
            notebookId: notebook.id,
            notebookName: notebook.name,
            chapterCount: node.childCount,
            descendantCount: node.descendantCount,
            emoji: node.emoji,
            coverColors: node.coverColors,
            created: node.created,
            updated: node.updated
          )
        }
        // 有子文档的当"书"；纯单篇并进「散篇」，但**仍然单独成卡**（见 ShelfView）。
        // 「实践」的顶层全是分类夹（代码 246 篇），若强行当书会出现一本 246 章的"书"，
        // 目录没法用——所以按子文档数而不是按后代数判断。
        let books = all.filter { $0.kind == .book }
        let singles = all.filter { $0.kind == .single }
        if !books.isEmpty || !singles.isEmpty {
          newSections.append(
            ShelfSection(notebook: notebook, books: books, looseDocs: singles)
          )
        }
      } catch {
        // 单个笔记本失败不拖垮整页
        if firstError == nil {
          firstError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
      }
    }

    trees = newTrees
    sections = newSections
    documents = newDocuments
    notebookNames = newNames
    errorText = firstError
    if !newSections.isEmpty { loaded = true }

    rebuildRecommendations(api: api)
  }

  // MARK: - 查询

  /// 退出登录时清空。
  ///
  /// 单例带来的新义务：以前 `ShelfStore` 是 `ShelfView` 的 `@StateObject`，
  /// 换服务器/重新登录时整个书架重建，旧数据自然就没了。
  /// 现在 `shared` 活过 `signOut()`，不清就会把**上一个服务器**的树
  /// 交给阅读页算「下一篇」——那会跳到另一台机器上的文档 id，必然报错。
  func reset() {
    trees = [:]
    sections = []
    documents = []
    notebookNames = [:]
    recommendation = nil
    recommendPool = []
    recommendBatches = []
    recommendCursor = 0
    errorText = nil
    isLoading = false
    loaded = false
  }

  func tree(for notebookId: String) -> [ShelfNode] {
    trees[notebookId] ?? []
  }

  func node(for bookId: String) -> ShelfNode? {
    for (_, roots) in trees {
      if let hit = Self.find(bookId, in: roots) { return hit }
    }
    return nil
  }

  /// 文档所属的书（顶层祖先）。散篇返回它自己。
  func bookId(forDocId docId: String) -> String? {
    guard let node = node(for: docId) else { return nil }
    return node.breadcrumb.first.flatMap { rootKey in
      for (_, roots) in trees {
        if let top = roots.first(where: { $0.key == rootKey }) { return top.id }
      }
      return nil
    }
  }

  /// 同一父节点下的兄弟列表（含自己），按树的自然顺序。
  ///
  /// 阅读页的「下一篇」靠它算：只看**同目录**，不跨目录拉平——
  /// 跨目录会让「读完第二章」直接跳到下一本书的第三章。
  /// 找不到时返回空数组（搜索进入的文档不在书架树里）。
  func siblings(of docId: String) -> [ShelfNode] {
    for (_, roots) in trees {
      if let hit = Self.siblingList(containing: docId, in: roots) { return hit }
    }
    return []
  }

  /// 所有顶层文档（每本“书”的根）。
  ///
  /// 给阅读页判断「同级读完之后全书还有没有」用：同级没有下一篇时，
  /// 需要回到所在的那本书，再看全书阅读顺序里还有没有后面的文档。
  /// 只读快照，不订阅。
  var allRoots: [ShelfNode] {
    trees.values.flatMap { $0 }
  }

  /// 含 `id` 的那一层节点数组。从根开始逐层下探。
  private static func siblingList(containing id: String, in nodes: [ShelfNode]) -> [ShelfNode]? {
    if nodes.contains(where: { $0.id == id }) { return nodes }
    for node in nodes {
      if let hit = siblingList(containing: id, in: node.children) { return hit }
    }
    return nil
  }

  private static func find(_ id: String, in nodes: [ShelfNode]) -> ShelfNode? {
    for node in nodes {
      if node.id == id { return node }
      if let hit = find(id, in: node.children) { return hit }
    }
    return nil
  }

  // MARK: - 为你推荐

  /// 换一批。纯本地轮转，不发请求。
  func shuffleRecommendation() {
    guard recommendBatches.count > 1 else { return }
    recommendCursor = (recommendCursor + 1) % recommendBatches.count
    recommendation = ShelfRecommendation(items: recommendBatches[recommendCursor], index: recommendCursor)
  }

  /// 重算推荐池（按内容相似度，见 `RecommendationEngine`）。
  ///
  /// 与上一版的区别，也是这次改动的**全部理由**：
  ///
  /// | | 上一版 | 这一版 |
  /// |---|---|---|
  /// | 推荐对象 | 书（顶层文档） | **文档**（可直接阅读的那一篇） |
  /// | 依据 | 只按时间戳 | **正文内容的相似度** + 时间加成 |
  /// | 候选池 | 书架顶层的书 + 散篇 | 全库所有**有正文**的文档 |
  /// | 目录文档 | 会被推出来（点进去空白） | 在 SQL 层用 `own > 0` 排除 |
  ///
  /// 候选池从「顶层」改成「全库」是必要的：只推顶层的话，一本 46 篇的书
  /// 只能贡献 1 个候选，而读者真正要读的是书里某一篇。
  private func rebuildRecommendations(api: SiYuanAPI) {
    // 候选：全库所有**真正可读**的文档。
    //
    // 两道过滤缺一不可：
    // ① `own > 0 && sample 非空` —— 自身没有正文的（容器、空归档页）不推；
    // ② `!isIndexDocument` —— 有正文但只是目录的也不推。实测「/产品」这篇
    //    有 77 个块、以「📄 项目沟通管理」这样的一行行链接为主体，
    //    内容相似度算出来很高（它把子文档标题全抄了一遍），
    //    于是一度排在「与你读过的『审批流』相关」第一位——推一篇目录毫无意义。
    let docs = readableDocs()

    guard !docs.isEmpty else {
      recommendPool = []
      recommendBatches = []
      recommendation = nil
      return
    }

    let progress = ReadingProgress.shared
    // 种子必须**在候选池内**：`openedTimestamps()` 记的是「打开过的文档」，
    // 其中可以有被过滤掉的目录页（用户确实点开过 `/产品` 这种索引页）。
    // 拿索引页当种子等于用一堆书名去算画像，会把推荐带偏；
    // 这里直接丢掉不在候选池里的 id，画像就只由真正的文章构成。
    let candidateIds = Set(docs.map(\.id))
    let opened = progress.openedTimestamps().filter { candidateIds.contains($0.key) }
    // 读过 = 有进度记录的。推荐位是「接下来读什么」，读过的要降权。
    let read = Set(progress.readDocIds()).intersection(candidateIds)

    let engine = RecommendationEngine()
    let items = engine.recommend(
      RecommendationEngine.Input(
        docs: docs,
        openedAt: opened,
        readDocIds: read,
        now: Date().timeIntervalSince1970
      )
    )

    // 映射回 `RecommendItem`（视图层不需要知道引擎的内部类型）。
    // `compactMap`：文档可能不在树里（比如刚被删/刚移动，而书架缓存还没刷新），
    // 那种项直接丢掉，不要造一个没有标题的卡片。
    let ordered: [RecommendItem] = items.compactMap { item in
      guard let book = bookForDocument(id: item.doc.id) else { return nil }
      return RecommendItem(
        book: book,
        reason: item.reason,
        docId: item.doc.id,
        score: item.score
      )
    }

    recommendPool = ordered

    // 切成若干批，每批 6 条。最后一批不足时用前面的补齐，
    // 避免「换一批」之后只剩 2 个卡片。
    var batches: [[RecommendItem]] = []
    var index = 0
    while index < ordered.count {
      var batch = Array(ordered[index..<min(index + recommendBatchSize, ordered.count)])
      if batch.count < recommendBatchSize {
        let need = recommendBatchSize - batch.count
        let fillers = ordered.prefix(need).filter { candidate in
          !batch.contains(where: { $0.id == candidate.id })
        }
        batch.append(contentsOf: fillers.prefix(need))
      }
      batches.append(batch)
      index += recommendBatchSize
    }

    recommendBatches = batches
    recommendCursor = 0
    recommendation = batches.isEmpty
      ? nil
      : ShelfRecommendation(items: batches[0], index: 0)
  }

  /// 某笔记本里「今天创建或更新」的文档，按更新时间降序。
  ///
  /// 直接扫 `documents`（全库扁平快照）而不是遍历 `trees`：树只有顶层，
  /// 而「今日」要的是任意深度的文档——深在「/AI与技术/产业与趋势/…/某篇」
  /// 也是一篇今天改过的文章。
  ///
  /// 用 14 位时间串的前 8 位做字符串前缀比较，不解析成 `Date`：
  /// 全库 617 条，逐个 `DocDateFormat.parsed` 是几百次 `Calendar` 构造，
  /// 而前缀比较只是一次 `hasPrefix`。
  ///
  /// ## 为什么这里**不能**复用 `isIndexDocument`（2026-12-16 修）
  ///
  /// 上一版用的是 `ownBlockCount > 0 && !isIndexDocument`，结果用户当天新建的
  /// 「杭钢国贸交流会」在「今日」里完全不显示。实测那篇是
  /// `own=38, total=510, maxp=18`：全篇都是短句提纲（「以现货为主，期货服务现货」
  /// 「追求稳定，确定性高的业务利润」），**没有一段超过 80 字**。
  ///
  /// 而 `isIndexDocument` 的 `maxParagraphLength < 80` 是为「为你推荐」设计的判据：
  /// 推荐要的是「一篇文章」，把只有标题链接堆叠的目录页推给用户没意义。
  /// 但「今日」回答的是完全不同的问题——**「我今天动过哪些文档」**。
  /// 今天新写的大纲、待办、会议纪要本来就都是短句，用「像不像一篇文章」
  /// 去筛「今天做过什么」是范畴错误。
  ///
  /// 所以这里只保留真正必要的条件：
  /// - `hasOwnContent`：自己完全没有正文的（空日期页、空归档夹）进来看不到东西；
  /// 并且不再额外排掉「有子文档的」：一篇今天写过的正文即使下面挂了几个
  /// 子文档，它自己仍是今天动过的内容（容器文档已被 `ownBlockCount > 0`
  /// 这一条自然排除——容器就是「有子文档但自己没正文」）。
  ///
  /// 其余全部放行：今日页宁可多显示几篇，也不该静默漏掉用户刚写的东西。
  func todayRows(in notebookId: String, dayStamp: String) -> [ShelfRow] {
    guard !dayStamp.isEmpty else { return [] }
    return documents
      .filter { $0.box == notebookId }
      .filter { $0.ownBlockCount > 0 }
      .filter { row in
        (row.updated ?? "").hasPrefix(dayStamp) || (row.created ?? "").hasPrefix(dayStamp)
      }
      .sorted { lhs, rhs in
        (lhs.updated ?? "") > (rhs.updated ?? "")
      }
  }

  /// 全库「真正可读」的文档，映射成推荐引擎的输入类型。
  ///
  /// 首页推荐与阅读页「相关文档」共用这一个候选池——过滤条件只写一次，
  /// 两处就不会出现「首页滤掉了目录 / 底部推荐没滤」这种不一致。
  private func readableDocs() -> [RecommendationEngine.Doc] {
    documents
      .filter { $0.ownBlockCount > 0 && !$0.sample.isEmpty && !$0.isIndexDocument }
      .map { row in
        RecommendationEngine.Doc(
          id: row.id,
          title: row.title,
          notebookId: row.box,
          notebookName: notebookNames[row.box] ?? "",
          sample: row.sample,
          created: row.created,
          updated: row.updated
        )
      }
  }

  /// 与某一篇内容相近的其他文档（阅读页底部「相关内容」）。
  ///
  /// 返回 `Book` 而不是引擎的 `RecommendItem`：阅读页只需要「点一下能打开」，
  /// 不需要推荐位那套理由文案与打分。`chapterCount` 置 0 让它按单篇打开。
  ///
  /// 候选池里**不含**当前文档自身（`related` 内部也会再排一次），
  /// 且沿用与首页相同的三道过滤：空文档、目录页、噪声转储。
  /// 只算「哪几篇 + 什么理由」，不碰 UI 模型——这一步可以挪到后台线程。
  ///
  /// 拆成两步是因为 `ShelfStore` 是 `@MainActor`：`Task.detached` 里不能直接
  /// 调它的方法。所以先在主线程取出纯值快照（`readableDocs()` 只是数组映射），
  /// 再把纯计算交给 `RecommendationEngine`（它是 struct，没有 actor 归属）。
  nonisolated static func relatedItemIds(
    in docs: [RecommendationEngine.Doc],
    to docId: String,
    limit: Int = 3
  ) -> [(id: String, reason: String)] {
    RecommendationEngine()
      .related(to: docId, in: docs, limit: limit)
      .map { (id: $0.doc.id, reason: $0.reason) }
  }

  /// 主线程侧：取候选快照（供后台算），算完再用 `books(for:)` 映射回卡片。
  func relatedCandidateSnapshot() -> [RecommendationEngine.Doc] {
    readableDocs()
  }

  func relatedDocs(to docId: String, limit: Int = 3) -> [(book: Book, reason: String)] {
    let items = RecommendationEngine().related(to: docId, in: readableDocs(), limit: limit)
    return items.compactMap { item in
      guard let node = node(for: item.doc.id) else { return nil }
      let book = Book(
        id: node.id,
        title: node.title,
        notebookId: node.notebookId,
        notebookName: notebookNames[node.notebookId] ?? "",
        chapterCount: 0,
        descendantCount: 0,
        emoji: node.emoji,
        coverColors: node.coverColors,
        created: node.created,
        updated: node.updated
      )
      return (book, item.reason)
    }
  }

  /// 笔记本显示名。找不到时退回空串（推荐卡的出处行会自然少一段）。
  func notebookName(for notebookId: String) -> String {
    notebookNames[notebookId] ?? ""
  }

  /// 文档 id → 可打开的书卡壳。
  ///
  /// 推荐项是**文档**，但 push 需要 `Book`（扉页/正文都从它取标题与形态）。
  /// 这里不用 `Book.kind` 的语义（书/散篇），只借这个壳：`chapterCount`
  /// 决定点进去是扉页还是直接正文——推荐的目标是「读这一篇」，
  /// 所以只要它自己有正文，就应该直接进正文。
  private func bookForDocument(id: String) -> Book? {
    guard let node = node(for: id) else { return nil }
    return Book(
      id: node.id,
      title: node.title,
      notebookId: node.notebookId,
      notebookName: notebookNames[node.notebookId] ?? "",
      // 关键：推荐项一律当作单篇，点进去直接读正文。
      chapterCount: 0,
      descendantCount: node.descendantCount,
      emoji: node.emoji,
      coverColors: node.coverColors,
      created: node.created,
      updated: node.updated
    )
  }
  // MARK: - 建树

  /// 由扁平的 SQL 结果重建树。
  ///
  /// **必须用 `path` 连边，不能用 `parent_id`**：
  /// 思源里文档的 `parent_id` 恒为空串（实测
  /// `select count(*) from blocks where type='d' and parent_id != ''` = 0），
  /// 文档的父子关系只存在于文件系统路径里。
  static func buildTree(rows: [ShelfRow], notebookId: String) -> [ShelfNode] {
    // 按路径深度升序，保证父节点先建好。
    // 同样不用三元表达式：`depth` / `key` 都是链式计算属性，
    // 把它们写进一个三元里会让类型检查器多推几轮（CI 上曾因此超时）。
    let sorted = rows.sorted { lhs, rhs in
      let leftDepth = lhs.depth
      let rightDepth = rhs.depth
      if leftDepth == rightDepth {
        return lhs.key < rhs.key
      }
      return leftDepth < rightDepth
    }

    // 一次遍历同时算「直接子数」与「全部后代数」：
    // 对每个节点的所有祖先（长度 1..<n）累加 descendants；
    // 只有倒数第二级（长度 n-1）累加 childCount。
    var childCounts: [String: Int] = [:]
    var descendantCounts: [String: Int] = [:]
    for row in sorted {
      let components = row.pathComponents
      guard components.count > 1 else { continue }
      for length in 1..<components.count {
        let ancestor = components.prefix(length).joined(separator: "/")
        descendantCounts[ancestor, default: 0] += 1
        if length == components.count - 1 {
          childCounts[ancestor, default: 0] += 1
        }
      }
    }

    var nodes: [String: ShelfNode] = [:]
    nodes.reserveCapacity(sorted.count)
    for row in sorted {
      let key = row.key
      nodes[key] = ShelfNode(
        row: row,
        key: key,
        childCount: childCounts[key] ?? 0,
        descendantCount: descendantCounts[key] ?? 0
      )
    }

    var roots: [ShelfNode] = []
    for row in sorted {
      let components = row.pathComponents
      guard let node = nodes[row.key] else { continue }
      if components.count == 1 {
        roots.append(node)
      } else {
        let parentKey = components.dropLast().joined(separator: "/")
        if let parent = nodes[parentKey] {
          parent.children.append(node)
        } else {
          // 路径缺失的孤儿（笔记本根文档被删但子文档还在）：提到顶层，别静默丢掉
          roots.append(node)
        }
      }
    }

    // 思源用 `sort` 字段排序，全为 0 时才回退到路径序。
    //
    // 两个坑（CI 上真实踩过，报错都指在这一带）：
    // 1. `Array.sort(by:)` 是 mutating 方法，不能作用于 `let` 参数，
    //    所以用非 mutating 的 `sorted(by:)` 返回新数组（`ShelfNode` 是 class，
    //    子节点的 `children` 仍按引用原地更新，递归一层即可）。
    // 2. 比较器不能写成内联三元：`sort` 既是 `ShelfNode` 的属性名、
    //    又是 `Array.sort(by:)` 的方法名，闭包里再出现两个 Bool 的 `<` 比较，
    //    Swift 类型检查器会穷举重载直到超时
    //    （CI 原文："the compiler is unable to type-check this expression in reasonable time"）。
    roots = Self.sortedTree(roots)

    _ = notebookId
    return roots
  }

  /// 递归排序：用 `order` 比较器逐层 `sorted(by:)`。
  ///
  /// 取一个新名字而不叫 `sort`，避免与 `ShelfNode.sort` 属性互相遮蔽。
  private static func sortedTree(_ list: [ShelfNode]) -> [ShelfNode] {
    let ordered = list.sorted(by: Self.order)
    for node in ordered {
      node.children = sortedTree(node.children)
    }
    return ordered
  }

  /// 节点的稳定排序比较器：`sort` 升序，相同时按路径键。
  ///
  /// 单独提成 static 方法而不是内联闭包：见 `buildTree` 末尾的注释（类型检查器会超时）。
  ///
  /// 你的库里 `sort` 全是 0（实测 `where type='d' and sort != 0` = 0 行），
  /// 所以实际生效的永远是路径序；但代码不能假定这一点。
  private static func order(_ lhs: ShelfNode, _ rhs: ShelfNode) -> Bool {
    let leftRank = lhs.sort
    let rightRank = rhs.sort
    if leftRank == rightRank {
      return lhs.key < rhs.key
    }
    return leftRank < rightRank
  }
}
