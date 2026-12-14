import Foundation
import SwiftUI

// MARK: - 服务器配置

struct ServerConfig: Equatable {
  var baseURL: URL
  var token: String

  var hostLabel: String {
    baseURL.host.map { "\($0)\(baseURL.port.map { ":\($0)" } ?? "")" } ?? baseURL.absoluteString
  }
}

// MARK: - 笔记本

struct Notebook: Decodable, Identifiable, Hashable {
  let id: String
  let name: String
  let icon: String?
  let closed: Bool?
  let sort: Int?
}

// MARK: - 目录树条目

/// `/api/filetree/listDocsByPath` 返回的 files 元素。
///
/// 字段语义以内核源码 `kernel/model/file.go` 的 `newDocTreeFile` 为准：
/// - `name` = `ial["title"]`，即**文档标题**，不是文件名；标题为空时是空串（配合 `titleEmpty`）。
/// - `id` 由路径里的根块 ID 得出，比 ial 里的 id 可靠。
/// - `hMtime` 是已格式化好的本地时间字符串（形如 `2026-01-01 10:00:00, 3 天前`）。
struct DocFileEntry: Decodable, Identifiable, Hashable {
  let id: String
  let path: String
  let name: String?
  let subFileCount: Int?
  let mtime: TimeInterval?
  let hMtime: String?
  let titleEmpty: Bool?
  let icon: String?

  /// 展示用标题：优先 `ial["title"]`，为空时回退到文件名去 `.sy` 后缀。
  /// （思源允许新建空标题文档，此时 `name` 是空串，直接用会让整行空白。）
  var title: String {
    let fromIAL = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if !fromIAL.isEmpty { return fromIAL }
    let file = (path as NSString).lastPathComponent
    let stem = file.hasSuffix(".sy") ? String(file.dropLast(3)) : file
    return stem.isEmpty ? "未命名文档" : stem
  }

  var hasChildren: Bool { (subFileCount ?? 0) > 0 }
}

// MARK: - 目录树节点

/// 目录树节点。展开状态与子节点由 `DocTreeStore` 统一管理，
/// 所以这里是普通引用类型（方便在扁平化后仍能改原对象），不承担 UI 刷新。
final class DocNode: Identifiable {
  let id: String
  let path: String
  let title: String
  let notebookId: String
  let hasChildren: Bool
  let updatedLabel: String?

  var expanded = false
  var children: [DocNode] = []

  init(entry: DocFileEntry, notebookId: String) {
    self.id = entry.id
    self.path = entry.path
    self.title = entry.title
    self.notebookId = notebookId
    self.hasChildren = entry.hasChildren
    self.updatedLabel = entry.hMtime
  }
}

// MARK: - 搜索结果

struct SearchBlock: Decodable, Identifiable, Hashable {
  let id: String
  let rootID: String?
  let content: String?
  let hPath: String?

  /// 高亮片段：按 `<mark>` 切段，命中部分加粗着色。
  ///
  /// 两个坑：
  /// 1. 不用 `AttributedString(markdown:)`——它会把内容当 Markdown 解析，
  ///    思源块里的 `*`、`_`、`#` 会被吃掉。
  /// 2. 思源返回的 `content` 是 **HTML 片段**（`<span data-type="text">`、`<img src=...>`、
  ///    `<br>` 等），只处理 `<mark>` 会让其余标签原样出现在列表里。先把除 `<mark>` 之外
  ///    的标签全部剥掉，再按 `<mark>` 切片。
  var highlighted: AttributedString {
    guard let content else { return AttributedString("") }

    let cleaned = Self.stripNonMarkTags(content)
    var result = AttributedString()
    let parts = cleaned.components(separatedBy: "</mark>")

    for (index, part) in parts.enumerated() {
      if index < parts.count - 1, let openRange = part.range(of: "<mark>") {
        let before = String(part[part.startIndex..<openRange.lowerBound])
        let hit = String(part[openRange.upperBound...])
        result.append(AttributedString(unescaped(before)))
        var marked = AttributedString(unescaped(hit))
        marked.inlinePresentationIntent = .stronglyEmphasized
        marked.foregroundColor = .accentColor
        result.append(marked)
      } else {
        result.append(AttributedString(unescaped(part)))
      }
    }

    return result
  }

  /// 保留 `<mark>` / `</mark>`，剥掉其它 HTML 标签（含属性）。
  /// 思源导出里常见 `<span data-type="text" style="...">`、`<img src="assets/...">`、
  /// `<code>`、`<u>` 等，列表里不需要它们。
  private static func stripNonMarkTags(_ html: String) -> String {
    var text = html
    // 换行标签先转成真正的换行，避免剥标签后两行粘在一起
    text = text.replacingOccurrences(of: "<br />", with: "\n", options: .caseInsensitive)
    text = text.replacingOccurrences(of: "<br/>", with: "\n", options: .caseInsensitive)
    text = text.replacingOccurrences(of: "<br>", with: "\n", options: .caseInsensitive)
    // 保护 mark 标签，其余标签一律剥掉
    let markOpen = "\u{0}MARK_OPEN\u{0}"
    let markClose = "\u{0}MARK_CLOSE\u{0}"
    text = text.replacingOccurrences(of: "<mark>", with: markOpen, options: .caseInsensitive)
    text = text.replacingOccurrences(of: "</mark>", with: markClose, options: .caseInsensitive)
    text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
    text = text.replacingOccurrences(of: markOpen, with: "<mark>")
    text = text.replacingOccurrences(of: markClose, with: "</mark>")
    // 思源常把整段包在多个空行里，压掉连续空白行
    text = text.replacingOccurrences(of: "[ \\t]{2,}", with: " ", options: .regularExpression)
    return text.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private func unescaped(_ value: String) -> String {
    value
      .replacingOccurrences(of: "<br />", with: "\n")
      .replacingOccurrences(of: "<br>", with: "\n")
      .replacingOccurrences(of: "&lt;", with: "<")
      .replacingOccurrences(of: "&gt;", with: ">")
      .replacingOccurrences(of: "&amp;", with: "&")
      .replacingOccurrences(of: "&quot;", with: "\"")
      .replacingOccurrences(of: "&#39;", with: "'")
  }

  /// 跳转用的文档 id：块搜索命中时用 rootID，否则用自身 id
  var documentId: String { rootID ?? id }

  /// hPath 是完整路径（如 `/笔记本/子目录/标题`），标题栏只该显示最后一段
  var displayTitle: String {
    let path = (hPath ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !path.isEmpty else { return "文档" }
    let last = path.split(separator: "/").last.map(String.init) ?? path
    return last.isEmpty ? "文档" : last
  }
}

struct SearchPage {
  let blocks: [SearchBlock]
  let matchedBlockCount: Int
  let matchedRootCount: Int
  let pageCount: Int
}

// MARK: - 阅读器载荷

struct ReaderPayload: Equatable {
  let docId: String
  let title: String
  let markdown: String
  let hPath: String

  static func == (lhs: ReaderPayload, rhs: ReaderPayload) -> Bool {
    lhs.docId == rhs.docId && lhs.markdown == rhs.markdown
  }
}

// MARK: - 错误

enum APIError: LocalizedError {
  case badURL(String)
  case http(Int)
  case envelope(code: Int, message: String)
  case decoding(String)

  var errorDescription: String? {
    switch self {
    case .badURL(let value):
      return "地址无效：\(value)"
    case .http(let code):
      return code == 401 ? "鉴权失败（401）：请检查 API token" : "服务返回 HTTP \(code)"
    case .envelope(let code, let message):
      return message.isEmpty ? "思源接口错误（code \(code)）" : message
    case .decoding(let detail):
      return "响应解析失败：\(detail)"
    }
  }
}
