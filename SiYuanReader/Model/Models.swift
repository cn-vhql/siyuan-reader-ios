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

/// 阅读页底部「相关内容」的一条。
///
/// 单独一个类型（不复用 `RecommendItem`）：这里只需要「id + 标题 + 一行理由」，
/// 而 `RecommendItem` 带着 `Book`（含封面配色、章节数等）——那些在正文末尾
/// 一个纯文字条目里都用不到，传过去只会让 WebView 层多背一层模型依赖。
struct RelatedDoc: Equatable, Identifiable {
  let id: String
  let title: String
  let reason: String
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
