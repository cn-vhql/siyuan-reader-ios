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

  /// 目录（即阅读顺序）：本书下所有**可读文档**，按先序遍历，容器不占位。
  ///
  /// 为什么需要一个单独的方法：扉页目录要编号、「读至第 N 章」、「从第一章开始」
  /// 要取第一个可读节点。这三处以前各自在 `flatten()` 上做过滤，于是踩了同一个坑：
  ///
  /// - `firstChapter` = `flatten().first { $0.id != book.id }`——
  ///   第一个子级若是容器（有子文档、自己没正文），点「开始阅读」就打开空白页；
  /// - `chapterIndex` = `flatten()` 的下标，而 `flatten()` **包含容器**，
  ///   于是第一版真实章节显示成「第 2 章」。
  ///
  /// 现在只有一个定义：**容器不算一章**。所以「第 N 章」里的 N
  /// 是用户数得出来的那个数（可读文档的序号），不是树里的位置。
  ///
  /// - 根（书自己）不进目录。
  /// - 无正文、无子文档的空文档跳过：否则编号会在它那里凭空断一号。
  /// - 每项带 `depth`：容器不占行，但它的子节点缩进一级，
  ///   于是「卷 → 节」的形状仍然保留，不需要多一次展开。
  func toc() -> [(node: ShelfNode, depth: Int)] {
    toc(startingAt: 0)
  }

  private func toc(startingAt depth: Int) -> [(node: ShelfNode, depth: Int)] {
    var out: [(node: ShelfNode, depth: Int)] = []

    for child in children {
      // 空的叶子直接跳过；容器和正常文档都要看。
      if !child.isContainer && !child.hasOwnContent && !child.hasChildren { continue }

      if !child.isContainer {
        out.append((node: child, depth: depth))
      }
      // 子节点永远比父节点深一级。容器自己不占行，
      // 所以它的子节点正好落在容器「本来该在」的那一级上。
      out.append(contentsOf: child.toc(startingAt: depth + 1))
    }
    return out
  }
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

  var id: String { book.id }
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
    var firstError: String?

    for notebook in notebooks {
      do {
        let rows = try await api.fetchDocTree(notebookId: notebook.id)
        let roots = Self.buildTree(rows: rows, notebookId: notebook.id)
        newTrees[notebook.id] = roots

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

  /// 重算推荐池。
  ///
  /// 排序依据（权重从高到低）：
  /// 1. **最近打开过**——`ReadingProgress.lastOpened` 里有时间戳的，按时间近远加成
  /// 2. **最近创建**——`blocks.created` 是 14 位时间串，可直接字符串比较
  /// 3. 有封面的优先（观感），纯散篇略降权（推荐里用户更想要"一本书"）
  ///
  /// 不做真正的协同过滤：本地只有一个用户，没有群体数据。
  /// 能做到的是「把你最近碰过/刚建的东西往前放」，这已经覆盖了推荐的实际价值。
  ///
  /// 候选池覆盖**书 + 散篇**：只有书的话，几乎全是单篇的笔记本（如「便签」）
  /// 会一条推荐都推不出来，而那里恰恰是「最近新建」最集中的地方。
  private func rebuildRecommendations(api: SiYuanAPI) {
    // 同一个文档可能同时出现在 books 与 looseDocs 里吗？不会，分类互斥；
    // 但跨笔记本的顶层标题可能重名，所以用 id 去重。
    var seen = Set<String>()
    var candidates: [Book] = []
    for section in sections {
      for book in section.books + section.looseDocs where !seen.contains(book.id) {
        seen.insert(book.id)
        candidates.append(book)
      }
    }
    guard !candidates.isEmpty else {
      recommendPool = []
      recommendBatches = []
      recommendation = nil
      return
    }

    let opened = ReadingProgress.shared.openedTimestamps()
    let now = Date().timeIntervalSince1970

    struct Scored {
      let item: RecommendItem
      let score: Double
      let tieBreak: String
    }

    // 收集全库文档的最近打开关系：一本书的任一章节被打开，整本书算「碰过」
    var bookOpenedAt: [String: Double] = [:]
    for (docId, stamp) in opened {
      guard let bookId = bookId(forDocId: docId) ?? (node(for: docId)?.id) else { continue }
      let current = bookOpenedAt[bookId] ?? 0
      if stamp > current { bookOpenedAt[bookId] = stamp }
    }

    let scored: [Scored] = candidates.map { book in
      var score = 0.0
      // 理由字符串与分数同源：取贡献最大的那一条，不另算一套
      var reasons: [(weight: Double, text: String)] = []

      // ① 最近打开：24h 内 +60，逐日衰减，30 天后归零
      if let stamp = bookOpenedAt[book.id] {
        let days = max((now - stamp) / 86_400, 0)
        let weight = max(60 - days * 2, 0)
        score += weight
        let dayText = days < 1 ? "今天读过" : "\(Int(days)) 天前读过"
        reasons.append((weight, dayText))
      }

      // ② 最近创建：14 位时间串 `20261214072600`，转成 epoch 量级后按天衰减
      if let created = book.created, let epoch = DocDateFormat.epoch(created) {
        let days = max((now - epoch) / 86_400, 0)
        let weight = max(40 - days * 0.5, 0)
        score += weight
        if days < 1 {
          reasons.append((weight, "今天新建"))
        } else if days < 30 {
          reasons.append((weight, "\(Int(days)) 天前新建"))
        } else if let text = DocDateFormat.relative(created) {
          reasons.append((weight * 0.5, "创建于 \(text)"))
        }
      }

      // ③ 最近更新：只在既没读过也没检查到新建时作为理由（避免三条信息堆一起）
      if let updated = book.updated,
         let epoch = DocDateFormat.epoch(updated),
         reasons.isEmpty,
         let text = DocDateFormat.relative(updated) {
        let days = max((now - epoch) / 86_400, 0)
        reasons.append((max(20 - days, 0), "\(text)更新"))
      }

      // ④ 有封面 / emoji 的略微优先：推荐位是"展示位"，观感差的往后排
      if book.coverColors != nil || book.emoji != nil { score += 6 }

      // ⑤ 纯散篇略降权（推荐里"一本书"比"一篇笔记"更值得展示）
      if book.kind == .single { score -= 4 }

      let best = reasons.max { $0.weight < $1.weight }?.text
      let fallback = book.kind == .book ? "\(book.descendantCount) 篇的书" : "独立文稿"
      return Scored(
        item: RecommendItem(book: book, reason: best ?? fallback),
        score: score,
        tieBreak: book.id
      )
    }

    // 先按分数降序，同分按 id 保证稳定（否则每次进首页顺序都在变）
    let ordered = scored.sorted { lhs, rhs in
      if lhs.score == rhs.score {
        return lhs.tieBreak < rhs.tieBreak
      }
      return lhs.score > rhs.score
    }.map(\.item)

    recommendPool = ordered

    // 切成若干批，每批 6 条。最后一批不足 6 条时用前面的补齐，
    // 避免出现"换一批"后只剩 2 个卡片的情况。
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
