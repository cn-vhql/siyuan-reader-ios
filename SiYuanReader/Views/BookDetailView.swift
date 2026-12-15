import SwiftUI

/// 扉页。点封面先进这里，不直接进正文。
///
/// 三个理由：① 给「继续阅读 / 从头读 / 看目录」留位置；
/// ② 是加载正文的缓冲（导出接口有 100~300ms）；
/// ③ 让"书"这个比喻成立——真书也不是翻开就是第 47 页。
@MainActor
struct BookDetailView: View {
  let book: Book
  @ObservedObject var store: ShelfStore
  @StateObject private var progress = ReadingProgress.shared
  /// 扉页上到处都是 push（继续阅读 / 从第一章 / 目录 / 预览行），
  /// 全部走一个恒定链接——扉页也观察 `progress`，重绘同样会弹掉临时链接。
  @State private var route: DetailRoute?

  enum DetailRoute: Hashable {
    case reader(docId: String, title: String)
    case chapters
  }

  private var node: ShelfNode? { store.node(for: book.id) }

  /// 本书的阅读顺序（容器不占位，见 `ShelfNode.toc()`）。
  /// 扉页的三处逻辑都从这里取，否则「开始阅读」会打开容器空白页、
  /// 「读至第 N 章」的 N 会把容器也数进去。
  private var toc: [(node: ShelfNode, depth: Int)] { node?.toc() ?? [] }

  /// 第一个可读的节点。以前是 `flatten().first { $0.id != book.id }`，
  /// 第一个子级若是容器就会打开一个空白页。
  private var firstChapter: ShelfNode? { toc.first?.node }

  /// 上次读到的那一章
  private var lastChapter: ShelfNode? {
    guard let docId = progress.mostRecentDocId,
          let hit = toc.first(where: { $0.node.id == docId })
    else { return nil }
    return hit.node
  }

  /// 在阅读顺序里的位置（1-based，容器不计入）。
  private var chapterIndex: Int? {
    guard let lastChapter,
          let index = toc.firstIndex(where: { $0.node.id == lastChapter.id })
    else { return nil }
    return index + 1
  }

  var body: some View {
    ZStack {
      Palette.canvas.ignoresSafeArea()

      ScrollView {
        VStack(spacing: 0) {
          coverBlock

          Text(book.title)
            .font(.system(size: 26, weight: .bold, design: .serif))
            .foregroundColor(Palette.textPrimary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 40)
            .padding(.top, 22)

          metaRow
            .padding(.top, 10)

          primaryAction
            .padding(.horizontal, Metric.sideMargin)
            .padding(.top, 28)

          secondaryActions
            .padding(.horizontal, Metric.sideMargin)
            .padding(.top, 12)

          chapterPreview
            .padding(.top, 32)
        }
        .padding(.bottom, 40)
      }
    }
    .pushDestination($route) { route in
      switch route {
      case let .reader(docId, title):
        ReaderView(entry: ReaderEntry(docId: docId, title: title))
      case .chapters:
        ChapterListView(root: node, notebookName: book.notebookName)
      }
    }
    .navigationTitle(book.notebookName)
    .navigationBarTitleDisplayMode(.inline)
    .navigationBarHidden(false)  // 宿主书架隐藏了导航栏，push 目标要显式声明
    // 扉页就是一个阅读上下文。tab 栏在这一层没有用处，只会占掉底部的书名空间。
    .hidesTabBar()
    // 登记为 `ReadingProgress` 观察者。本页被目录盖住时关掉发布闸门，
    // 否则阅读进度一发布，iOS 15 就会把上层页面弹掉。
    .tracksReadingProgress()
  }

  // MARK: - 封面

  private var coverBlock: some View {
    // 扉页封面比书架格子大：屏宽 390 - 2×86 = 218pt，高度按 2:3
    BookCover(book: book)
      .frame(width: 190)
      .shadow(color: Color.black.opacity(0.22), radius: 22, x: 0, y: 12)
      .shadow(color: Color.black.opacity(0.10), radius: 3, x: 0, y: 1)
      .padding(.top, 24)
  }

  // MARK: - 元信息

  private var metaRow: some View {
    HStack(spacing: 8) {
      if let subtitle = book.subtitle {
        Text(subtitle)
      }
      if let chapterIndex, chapterIndex > 1 {
        Text("·").foregroundColor(Palette.textTertiary)
        Text("读至第 \(chapterIndex) 章")
      }
      if let updated = book.updated, updated.count >= 8 {
        Text("·").foregroundColor(Palette.textTertiary)
        Text(DocDateFormat.short(updated))
      }
    }
    .font(Typo.caption)
    .foregroundColor(Palette.textTertiary)
  }

  // MARK: - 主按钮

  @ViewBuilder
  private var primaryAction: some View {
    if let lastChapter, let index = chapterIndex, index > 1 {
      VStack(spacing: 10) {
        Button {
          route = .reader(docId: lastChapter.id, title: lastChapter.title)
        } label: {
          PrimaryButtonLabel(title: "继续阅读 · 第 \(index) 章")
        }
        .buttonStyle(.plain)

        if let firstChapter {
          Button {
            route = .reader(docId: firstChapter.id, title: firstChapter.title)
          } label: {
            Text("从第一章开始")
              .font(Typo.caption)
              .foregroundColor(Palette.textSecondary)
          }
          .buttonStyle(.plain)
        }
      }
    } else if let firstChapter {
      Button {
        route = .reader(docId: firstChapter.id, title: firstChapter.title)
      } label: {
        PrimaryButtonLabel(title: book.chapterCount > 0 ? "开始阅读" : "打开")
      }
      .buttonStyle(.plain)
    } else {
      // 没有子文档的书（散篇被误当书的情况）：直接读自己
      Button {
        route = .reader(docId: book.id, title: book.title)
      } label: {
        PrimaryButtonLabel(title: "打开")
      }
      .buttonStyle(.plain)
    }
  }

  private var secondaryActions: some View {
    Button {
      route = .chapters
    } label: {
      WideButton("目录", trailingText: book.subtitle) {}
        .allowsHitTesting(false)
    }
    .buttonStyle(.plain)
  }

  // MARK: - 章节预览

  @ViewBuilder
  private var chapterPreview: some View {
    let entries = toc
    // 不写 `return`：`@ViewBuilder` 遇到显式 return 会被禁用，
    // 那样 `if` 分支就得自己保证类型，Group 反而成了多余的一层。
    if !entries.isEmpty {
      VStack(alignment: .leading, spacing: 0) {
        HStack {
          Text("目录")
            .font(Typo.cardTitle)
            .foregroundColor(Palette.textPrimary)
          Spacer()
          // 计数用「篇」而不是「章」：有卷的书，卷不是一章，
          // 写「N 章」会和下面的编号对不上。
          Text("\(entries.count) 篇")
            .font(Typo.caption)
            .foregroundColor(Palette.textTertiary)
        }
        .padding(.horizontal, Metric.sideMargin)
        .padding(.bottom, 12)

        VStack(spacing: 0) {
          ForEach(Array(entries.enumerated()), id: \.element.node.id) { index, entry in
            Button {
              route = .reader(docId: entry.node.id, title: entry.node.title)
            } label: {
              // 编号 = 阅读顺序的下标，与「读至第 N 章」同一个来源，
              // 所以点第 3 行进去，扉页上写的就一定是「第 3 章」。
              ChapterRow(
                index: index + 1,
                node: entry.node,
                showsArrow: true,
                depth: entry.depth
              )
            }
            .buttonStyle(.plain)

            if index < entries.count - 1 {
              Rectangle()
                .fill(Palette.hairline)
                .frame(height: Metric.hairlineWidth)
                .padding(.leading, 48)
            }
          }
        }
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous))
        .padding(.horizontal, Metric.sideMargin)
      }
    }
  }
}

// MARK: - 时间格式

// `DocDateFormat` 已提到 `Model/DateFormat.swift`（推荐排序里要拿它算 epoch，
// 模型层不能反过来依赖 Views）。这里原来有一份同名 enum 的旧副本，已删。

// MARK: - 主按钮样式

struct PrimaryButtonLabel: View {
  let title: String

  var body: some View {
    Text(title)
      .font(.system(size: 16, weight: .semibold))
      .foregroundColor(.white)
      .frame(maxWidth: .infinity)
      .frame(height: 46)
      .background(Palette.accent, in: RoundedRectangle(cornerRadius: Metric.buttonRadius, style: .continuous))
  }
}

// MARK: - 章节行

/// 目录里的一行。序号用灰阶等宽，不用颜色——彩色序号会把页面变成"成绩单"。
struct ChapterRow: View {
  let index: Int
  let node: ShelfNode
  var showsArrow = false
  /// 嵌套层级。卷的子节点缩进一级——编号仍然是连续的阅读顺序，
  /// 缩进只表达「这一节属于哪个卷」，不影响「第 N 章」的 N。
  var depth = 0

  var body: some View {
    HStack(spacing: 12) {
      // 缩进只吃掉编号左边的空间，编号本身保持右对齐成一条线，
      // 于是「1 2 3 …」始终垂直对齐，缩进只体现层级。
      Text("\(index)")
        .font(.system(size: 12, weight: .medium))
        .foregroundColor(Palette.textTertiary)
        .monospacedDigit()
        .frame(width: 24, alignment: .trailing)
        .padding(.leading, CGFloat(min(depth, 2)) * 14)

      VStack(alignment: .leading, spacing: 2) {
        Text(node.title)
          .font(Typo.body)
          .foregroundColor(depth >= 2 ? Palette.textSecondary : Palette.textPrimary)
          .lineLimit(2)
          .multilineTextAlignment(.leading)
        // 这里不再写「N 篇」：扉页目录已经是全量扁平列表，
        // 子文档就在下面几行，再标一次数量是同一信息占两行。
      }

      Spacer(minLength: 6)

      if showsArrow {
        Image(systemName: "chevron.right")
          .font(.system(size: 11, weight: .semibold))
          .foregroundColor(Palette.textTertiary)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 13)
    .contentShape(Rectangle())
  }
}
