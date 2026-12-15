import SwiftUI

/// 章节目录。本地树，展开/收起零请求、瞬时响应。
///
/// 缩进策略：**只对前 2 层缩进，第 3 层起不再缩进**。
/// 你的库最深 5 层，若按每层 16pt 缩进，375pt 屏宽会被吃掉 80pt，
/// 标题只剩不到 100pt——手机上根本读不出区别。
/// 第 3 层起改用「左侧 2pt 竖线 + 更淡的字色」表达层级，宽度只花 8pt。
@MainActor
struct ChapterListView: View {
  let root: ShelfNode?
  let notebookName: String
  @ObservedObject var store: ShelfStore

  @State private var expanded: Set<String> = []

  var body: some View {
    ZStack {
      Palette.canvas.ignoresSafeArea()

      if let root {
        List {
          ForEach(flattened(root), id: \.node.id) { item in
            row(item)
              .listRowBackground(Palette.surface)
              .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
              .listRowSeparatorTint(Palette.hairline)
          }
        }
        .listStyle(.plain)
        .background(Palette.canvas)
      } else {
        Text("目录不可用")
          .font(Typo.body)
          .foregroundColor(Palette.textSecondary)
      }
    }
    .navigationTitle(root?.title ?? notebookName)
    .navigationBarTitleDisplayMode(.inline)
    .navigationBarHidden(false)  // 宿主书架隐藏了导航栏，push 目标要显式声明
    .onAppear(perform: expandFirstLevel)
  }

  /// 顶层用 semibold 做层次，子层用 regular，字号同为 15。
  ///
  /// 从行内三元表达式里提出来，有两个原因：
  /// 1. 嵌套三元 + `Font.system` 的重载解析会让 Swift 类型检查器超时
  ///    （CI 实测过一次，见 `ShelfModels.buildTree` 的注释）。
  /// 2. 原写法本来就是错的：`depth == 0 ? Typo.body : Font.system(size: 15, weight: depth == 0 ? .semibold : .regular)`
  ///    里内层三元只在外层假分支求值，所以永远命中 `.regular`，顶层标题从未加粗过。
  private static func titleFont(depth: Int) -> Font {
    if depth == 0 {
      return Font.system(size: 15, weight: .semibold)
    }
    return Font.system(size: 15, weight: .regular)
  }

  // MARK: - 行

  @ViewBuilder
  private func row(_ item: FlatItem) -> some View {
    let node = item.node
    let depth = item.depth

    HStack(spacing: 0) {
      // 展开箭头：只给有子节点的行
      Button {
        toggle(node)
      } label: {
        ZStack {
          if node.hasChildren {
            Image(systemName: "chevron.right")
              .font(.system(size: 11, weight: .semibold))
              .foregroundColor(Palette.textTertiary)
              .rotationEffect(.degrees(expanded.contains(node.id) ? 90 : 0))
          }
        }
        .frame(width: 30, height: 44)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(!node.hasChildren)

      NavigationLink {
        ReaderView(entry: ReaderEntry(docId: node.id, title: node.title))
      } label: {
        HStack(spacing: 8) {
          VStack(alignment: .leading, spacing: 2) {
            Text(node.title)
              .font(Self.titleFont(depth: depth))
              .foregroundColor(depth >= 3 ? Palette.textSecondary : Palette.textPrimary)
              .lineLimit(2)
              .multilineTextAlignment(.leading)
            if node.hasChildren {
              Text("\(node.descendantCount) 篇")
                .font(.system(size: 11))
                .foregroundColor(Palette.textTertiary)
            }
          }
          Spacer(minLength: 4)
        }
        .padding(.vertical, 11)
      }
    }
    .padding(.leading, indent(for: depth))
    // 第 3 层起用左侧细线表达层级，替代无限缩进
    .overlay(alignment: .leading) {
      if depth >= 2 {
        Rectangle()
          .fill(Palette.hairline)
          .frame(width: 2)
          .padding(.vertical, 6)
          .padding(.leading, 30 + CGFloat(min(depth, 2)) * 16)
      }
    }
  }

  private func indent(for depth: Int) -> CGFloat {
    // 0 → 4，1 → 20，2 → 36，3+ → 44（封顶）
    switch depth {
    case 0: return 4
    case 1: return 20
    case 2: return 36
    default: return 44
    }
  }

  private func toggle(_ node: ShelfNode) {
    if expanded.contains(node.id) {
      expanded.remove(node.id)
    } else {
      expanded.insert(node.id)
    }
  }

  private func expandFirstLevel() {
    // 根节点的直接子级默认展开，用户不用点两下才看到第一章
    guard let root else { return }
    expanded.insert(root.id)
  }

  // MARK: - 拉平

  struct FlatItem {
    let node: ShelfNode
    let depth: Int
  }

  private func flattened(_ root: ShelfNode) -> [FlatItem] {
    var out: [FlatItem] = []

    func walk(_ nodes: [ShelfNode], depth: Int) {
      for node in nodes {
        out.append(FlatItem(node: node, depth: depth))
        if expanded.contains(node.id) {
          walk(node.children, depth: depth + 1)
        }
      }
    }

    // 根节点的子级从 depth 0 开始（根自己不出现在目录里）
    walk(root.children, depth: 0)
    return out
  }
}

// MARK: - 散篇列表

/// 没有子文档的顶层文档。「实践」笔记本的顶层几乎全是这种。
@MainActor
struct LooseDocsView: View {
  let section: ShelfSection
  @ObservedObject var store: ShelfStore

  private var docs: [ShelfNode] {
    store.looseDocs(notebookId: section.id)
  }

  var body: some View {
    ZStack {
      Palette.canvas.ignoresSafeArea()
      List(docs, id: \.id) { node in
        NavigationLink {
          ReaderView(entry: ReaderEntry(docId: node.id, title: node.title))
        } label: {
          HStack(spacing: 10) {
            if let emoji = node.emoji {
              Text(emoji).font(.system(size: 17))
            }
            VStack(alignment: .leading, spacing: 2) {
              Text(node.title)
                .font(Typo.body)
                .foregroundColor(Palette.textPrimary)
                .lineLimit(2)
              if let updated = node.updated, updated.count >= 8 {
                Text(DocDateFormat.short(updated))
                  .font(.system(size: 11))
                  .foregroundColor(Palette.textTertiary)
              }
            }
            Spacer(minLength: 0)
          }
          .padding(.vertical, 4)
        }
      }
      .listStyle(.plain)
      .background(Palette.canvas)
    }
    .navigationTitle("\(section.notebook.name) · 散篇")
    .navigationBarTitleDisplayMode(.inline)
    .navigationBarHidden(false)  // 宿主书架隐藏了导航栏，push 目标要显式声明
  }
}
