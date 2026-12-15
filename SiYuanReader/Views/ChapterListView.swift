import SwiftUI

/// 完整目录。**与扉页的目录预览是同一份数据、同一个顺序**（`ShelfNode.toc()`），
/// 区别只是这一页没有封面和按钮，可以占满屏。
///
/// ## 为什么不再做成可展开的树
///
/// 之前是可展开的树：点容器展开、点文档进正文。它有两个说不通的地方：
///
/// 1. **书不是文件系统。** 思源的树是「文件夹 / 文件」两态，而读者面对一本书时
///    想的是「第几章」。树里点三下才到正文，而读者心里那本书是一条线。
/// 2. **「卷」和「章」在树里长得一样。** 有子目录的书，容器本身就是一层
///    没有正文的节点，展开它只是把下一层露出来——读者要多付出一次点击，
///    换来的只是「它是卷」这个信息，而这个信息用缩进就够表达了。
///
/// 所以这一页直接铺**阅读顺序**：编号连续，卷的子节点缩进一级。
/// 点任意一行都进正文，不需要展开。
///
/// ## 为什么不持 `ShelfStore`
///
/// 本页位于全 App 最深的一条导航栈上：书架 → 扉页 → 目录 → 正文（4 层）。
/// iOS 15 的 `NavigationView` 在栈深 ≥3 时，**任意一层因 `@Published` 重绘，
/// 就会把上面几层一起弹掉**。本页只需要一份 `root` 树快照（`toc()` 只读它），
/// 所以要了 `store` 也用不上：删掉它，等于拆掉一条不需要的重绘通道。
@MainActor
struct ChapterListView: View {
  let root: ShelfNode?
  let notebookName: String

  /// 恒定 push 链接（目录行在 List 里，理由同 `PushDestination` 的注释）
  @State private var route: ReaderEntry?
  /// 页面顶边在屏幕上的实际 y。`TopBar` 用它算要补多少状态栏高度。
  @State private var pageTop: CGFloat = WindowSafeArea.topInset

  private var entries: [ShelfNode.TocItem] { root?.toc() ?? [] }

  /// 只数可读章节，卷不计（理由同扉页目录）。
  private var readableCount: Int { entries.filter { !$0.isVolume }.count }

  var body: some View {
    // 背景用 `.background()`，不用 ZStack 兄弟节点——理由同 `ShelfView`。
    // 顶栏自绘（`TopBar`），系统 `UINavigationBar` 不参与布局，理由见 `TopBar` 的注释。
    VStack(spacing: 0) {
      TopBar(title: root?.title ?? notebookName, pageTop: pageTop)

      Group {
        if root == nil {
          Text("目录不可用")
            .font(Typo.body)
            .foregroundColor(Palette.textSecondary)
        } else if entries.isEmpty {
          Text("这本书还没有可读的章节")
            .font(Typo.body)
            .foregroundColor(Palette.textSecondary)
        } else {
          List {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
              // 卷行不可点：点进去只有一串书名链接。它只需要在目录里可见。
              let content = entry.isVolume
                ? AnyView(volumeRow(entry.node, depth: entry.depth))
                : AnyView(
                    Button {
                      route = ReaderEntry(docId: entry.node.id, title: entry.node.title)
                    } label: {
                      row(number: entry.number ?? 0, node: entry.node, depth: entry.depth)
                    }
                    .buttonStyle(.plain)
                  )

              content
                .listRowBackground(entry.isVolume ? Palette.canvas : Palette.surface)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                .listRowSeparatorTint(entry.isVolume ? Color.clear : Palette.hairline)
            }
          }
          .listStyle(.plain)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .measurePageTop { pageTop = $0 }
    .background(Palette.canvas.ignoresSafeArea())
    .pushDestination($route) { entry in
      ReaderView(entry: entry)
    }
    // 栈内每一层都不要系统导航栏，理由见 `TopBar` 的注释（§12.12）。
    .navigationBarHidden(true)
    .enablesSwipeBack()
    // 进到扉页起就收掉底部 tab：从这里往下全是「阅读」上下文，
    // 底部书架/我 两个 tab 在这条路径上没有任何意义，反而是误触源。
    .hidesTabBar()
  }

  // MARK: - 行

  /// 一行目录：编号 + 标题 + 缩进。
  ///
  /// 编号是**阅读顺序的序号**（容器不计入），与扉页「读至第 N 章」同一个来源，
  /// 所以两处永远对得上。
  private func row(number: Int, node: ShelfNode, depth: Int) -> some View {
    HStack(spacing: 12) {
      Text("\(number)")
        .font(.system(size: 13, weight: .medium))
        .foregroundColor(Palette.textTertiary)
        .monospacedDigit()
        .frame(width: 30, alignment: .trailing)
        // 缩进只吃编号左边的空间，编号仍然垂直对齐成一条线。
        .padding(.leading, CGFloat(min(depth, 3)) * 14)

      Text(node.title)
        .font(Typo.body)
        .foregroundColor(depth >= 2 ? Palette.textSecondary : Palette.textPrimary)
        .lineLimit(2)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)

      Image(systemName: "chevron.right")
        .font(.system(size: 11, weight: .semibold))
        .foregroundColor(Palette.textTertiary)
    }
    .padding(.trailing, 16)
    .padding(.vertical, 14)
    .contentShape(Rectangle())
  }

  /// 卷行：不编号、不可点，只让「这一块」在目录里可见。
  /// 视觉比章节弱一档（小字号、次要字色、左侧竖线）。
  private func volumeRow(_ node: ShelfNode, depth: Int) -> some View {
    HStack(spacing: 10) {
      Spacer()
        .frame(width: 30 + CGFloat(min(depth, 3)) * 14)

      Text(node.title)
        .font(.system(size: 13, weight: .semibold))
        .foregroundColor(Palette.textSecondary)
        .lineLimit(2)
        .multilineTextAlignment(.leading)

      Spacer(minLength: 6)

      if node.descendantCount > 0 {
        Text("\(node.descendantCount) 篇")
          .font(.system(size: 11))
          .foregroundColor(Palette.textTertiary)
      }
    }
    .padding(.trailing, 16)
    .padding(.top, 18)
    .padding(.bottom, 6)
  }
}
