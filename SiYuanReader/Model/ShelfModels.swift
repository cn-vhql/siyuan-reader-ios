import Foundation
import SwiftUI

// MARK: - 文档节点

/// 一次性拉全树后的节点。
///
/// 与旧的 `DocNode` 的关键区别：**子节点在构造时就已存在**，
/// 折叠/展开纯本地、零请求、零 loading 竞态。
/// 旧实现每次展开都要 `listDocsByPath`，展开三层就是三个来回，
/// 而且需要 `loadingIds` 去防连点——那套状态机在这里整块消失了。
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
  let updated: String?
  /// 直接子文档数
  let childCount: Int
  /// 全部后代数（不含自己）
  let descendantCount: Int
  let sort: Int

  var expanded = false
  var children: [ShelfNode] = []

  init(row: ShelfRow, key: String, childCount: Int, descendantCount: Int) {
    self.id = row.id
    self.title = row.title
    self.hpath = row.hpath ?? "/" + key
    self.key = key
    self.notebookId = row.box
    self.emoji = row.emoji
    self.coverColors = row.coverColors
    self.updated = row.updated
    self.childCount = childCount
    self.descendantCount = descendantCount
    self.sort = row.sort ?? 0
  }

  var hasChildren: Bool { !children.isEmpty }

  /// 面包屑（去掉前导斜杠）
  var breadcrumb: [String] { key.split(separator: "/").map(String.init) }

  /// 按先序拉平（"上一章/下一章"用）
  func flatten() -> [ShelfNode] {
    var out: [ShelfNode] = [self]
    for child in children { out.append(contentsOf: child.flatten()) }
    return out
  }
}

// MARK: - SQL 行

/// `select id, box, path, hpath, content, ial, sort, updated from blocks where type='d'`
struct ShelfRow: Decodable {
  let id: String
  let box: String
  let path: String
  let hpath: String?
  let content: String?
  let ial: String?
  let sort: Int?
  let updated: String?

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

/// 书架上的一本书 = 一个顶层文档。
struct Book: Identifiable, Hashable {
  let id: String
  let title: String
  let notebookId: String
  let notebookName: String
  /// 直接子文档数
  let chapterCount: Int
  let descendantCount: Int
  let emoji: String?
  let coverColors: [Color]?
  let updated: String?

  var subtitle: String? {
    guard chapterCount > 0 else { return nil }
    return descendantCount == chapterCount
      ? "\(chapterCount) 章"
      : "\(chapterCount) 章 · 共 \(descendantCount) 篇"
  }

  static func == (lhs: Book, rhs: Book) -> Bool { lhs.id == rhs.id }
  func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// MARK: - 书架数据

/// 一个笔记本的书架切片。
struct ShelfSection: Identifiable {
  let notebook: Notebook
  let books: [Book]
  /// 没有子文档的顶层文档，汇总成底部一个入口
  let looseCount: Int

  var id: String { notebook.id }
}

@MainActor
final class ShelfStore: ObservableObject {
  @Published private(set) var sections: [ShelfSection] = []
  @Published private(set) var isLoading = false
  @Published private(set) var errorText: String?

  /// 全树缓存：notebookId → 顶层节点。进书时不再发请求。
  private(set) var trees: [String: [ShelfNode]] = [:]
  private var loaded = false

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

        let books = roots.map { node in
          Book(
            id: node.id,
            title: node.title,
            notebookId: notebook.id,
            notebookName: notebook.name,
            chapterCount: node.childCount,
            descendantCount: node.descendantCount,
            emoji: node.emoji,
            coverColors: node.coverColors,
            updated: node.updated
          )
        }
        // 只把"像书"的（有子文档）放进网格；纯散篇汇总成一个入口。
        // 「实践」的顶层全是分类夹（代码 246 篇、生活…），如果强行当书，
        // 会出现一本 246 章的"书"，目录没法用。
        let bookRows = books.filter { $0.chapterCount > 0 }
        let loose = books.count - bookRows.count
        if !bookRows.isEmpty || loose > 0 {
          newSections.append(ShelfSection(notebook: notebook, books: bookRows, looseCount: loose))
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

  /// 无子文档的顶层文档（「散篇」入口用）
  func looseDocs(notebookId: String) -> [ShelfNode] {
    tree(for: notebookId).filter { $0.childCount == 0 }
  }

  private static func find(_ id: String, in nodes: [ShelfNode]) -> ShelfNode? {
    for node in nodes {
      if node.id == id { return node }
      if let hit = find(id, in: node.children) { return hit }
    }
    return nil
  }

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
  private static func order(_ lhs: ShelfNode, _ rhs: ShelfNode) -> Bool {
    let leftRank = lhs.sort
    let rightRank = rhs.sort
    if leftRank == rightRank {
      return lhs.key < rhs.key
    }
    return leftRank < rightRank
  }
}
