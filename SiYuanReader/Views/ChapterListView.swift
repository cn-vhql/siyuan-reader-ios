import SwiftUI

/// 章节目录。本地树，展开/收起零请求、瞬时响应。
///
/// ## 为什么不持 `ShelfStore`
///
/// 目录页位于全 App 最深的一条导航栈上：书架 → 扉页 → 目录 → 正文（4 层）。
/// iOS 15 的 `NavigationView` 在栈深 ≥3 时，**任意一层因 `@Published` 重绘，
/// 就会把上面几层一起弹掉**。`ShelfStore` 持有 4 个 `@Published`
/// （`sections` / `isLoading` / `errorText` / `recommendation`），只要被观察，
/// 后台刷新或推荐重算就会重绘本页 → 把状态、把刚推入的正文页弹掉。
///
/// 本页实际只需要一份 `root` 树快照（`flattened` 只读它），
/// 所以要了 `store` 也用不上：删掉它，等于拆掉一条不需要的重绘通道。
/// 散篇列表 `LooseDocsView` 必须观察 `store`（它按 `notebookId` 现取数据），
/// 但它不在深栈上（书架 → 散篇 → 正文，3 层，且它自己就是被推的那层）。
///
/// 缩进策略：**只对前 2 层缩进，第 3 层起不再缩进**。
/// 你的库最深 5 层，若按每层 16pt 缩进，375pt 屏宽会被吃掉 80pt，
/// 标题只剩不到 100pt——手机上根本读不出区别。
/// 第 3 层起改用「左侧 2pt 竖线 + 更淡的字色」表达层级，宽度只花 8pt。
@MainActor
struct ChapterListView: View {
  let root: ShelfNode?
  let notebookName: String

  @State private var expanded: Set<String> = []
  /// 恒定 push 链接（目录行在 List 里，理由同 `PushDestination` 的注释）
  @State private var route: ReaderEntry?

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
    .pushDestination($route) { entry in
      ReaderView(entry: entry)
    }
    .navigationTitle(root?.title ?? notebookName)
    .navigationBarTitleDisplayMode(.inline)
    .navigationBarHidden(false)  // 宿主书架隐藏了导航栏，push 目标要显式声明
    // 进到扉页起就收掉底部 tab：从这里往下全是「阅读」上下文，
    // 底部书架/我 两个 tab 在这条路径上没有任何意义，反而是误触源。
    .hidesTabBar()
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

  /// 一行目录。
  ///
  /// **容器文档**（有子文档、自己没有正文，全库 36/617 篇）不进阅读页：
  /// 点它只能看到一串书名链接甚至空白，而列表里写着「N 篇」，
  /// 用户的理解就是「显示 n 篇，点进去没有」（问题 #6）。
  /// 所以这类行整行都是展开器，箭头方向直接反映展开状态。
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

      if node.isContainer {
        // 容器：整行只负责展开/收起
        Button {
          toggle(node)
        } label: {
          rowLabel(node, depth: depth, showsDisclosure: true)
        }
        .buttonStyle(.plain)
      } else {
        Button {
          route = ReaderEntry(docId: node.id, title: node.title)
        } label: {
          rowLabel(node, depth: depth, showsDisclosure: false)
        }
        .buttonStyle(.plain)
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

  private func rowLabel(_ node: ShelfNode, depth: Int, showsDisclosure: Bool) -> some View {
    HStack(spacing: 8) {
      // 目录行也给类型图标：书架格子上用书脊/稿纸区分，
      // 到这里只剩一行文字（没有封面），需要另一个信号接上。
      Image(systemName: rowIcon(node))
        .font(.system(size: 12, weight: .medium))
        .foregroundColor(depth >= 3 ? Palette.textTertiary : Palette.textSecondary)
        .frame(width: 16)

      VStack(alignment: .leading, spacing: 2) {
        Text(node.title)
          .font(Self.titleFont(depth: depth))
          .foregroundColor(depth >= 3 ? Palette.textSecondary : Palette.textPrimary)
          .lineLimit(2)
          .multilineTextAlignment(.leading)
          .frame(maxWidth: .infinity, alignment: .leading)
        if showsDisclosure {
          Text("分类 · \(node.descendantCount) 篇")
            .font(.system(size: 11))
            .foregroundColor(Palette.textTertiary)
        } else if node.hasChildren {
          // 有正文又有子文档：进去是正文，章节在里面，标清楚
          Text("\(node.descendantCount) 篇子文档")
            .font(.system(size: 11))
            .foregroundColor(Palette.textTertiary)
        }
      }
      Spacer(minLength: 4)
    }
    .padding(.vertical, 11)
    .padding(.trailing, 14)
    .contentShape(Rectangle())
  }

  /// 三种形态，一句话能读出来：能展开的文件夹 / 有正文也有章节的书 / 单篇。
  private func rowIcon(_ node: ShelfNode) -> String {
    if node.isContainer { return "folder" }
    if node.hasChildren { return "book.closed" }
    return "doc.text"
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
///
/// 按 `notebookId` 取数而不是持有一个 `ShelfSection` 快照：
/// 书架重算后 section 会被换成新实例，旧快照里的 `looseCount`/docs 就不一致了。
@MainActor
struct LooseDocsView: View {
  let notebookId: String
  let notebookName: String
  @ObservedObject var store: ShelfStore

  @State private var route: ReaderEntry?

  private var docs: [ShelfNode] {
    store.looseDocs(notebookId: notebookId)
  }

  var body: some View {
    ZStack {
      Palette.canvas.ignoresSafeArea()
      List(docs, id: \.id) { node in
        Button {
          route = ReaderEntry(docId: node.id, title: node.title)
        } label: {
          HStack(spacing: 10) {
            if let emoji = node.emoji {
              Text(emoji).font(.system(size: 17))
            } else {
              // 无 emoji 时给个文稿图标占位，否则这行比相邻行左移 7pt，
              // 整列标题会参差不齐。
              Image(systemName: "doc.text")
                .font(.system(size: 14))
                .foregroundColor(Palette.textTertiary)
                .frame(width: 19)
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
          .contentShape(Rectangle())
          .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
      }
      .listStyle(.plain)
      .background(Palette.canvas)
    }
    .pushDestination($route) { entry in
      ReaderView(entry: entry)
    }
    .navigationTitle("\(notebookName) · 散篇")
    .navigationBarTitleDisplayMode(.inline)
    .navigationBarHidden(false)  // 宿主书架隐藏了导航栏，push 目标要显式声明
    .hidesTabBar()
  }
}
