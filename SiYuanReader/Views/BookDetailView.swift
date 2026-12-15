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

  /// 从第一章开始读（先序遍历的第二个节点，第一个是自己）
  private var firstChapter: ShelfNode? {
    node?.flatten().first { $0.id != book.id }
  }

  /// 上次读到的那一章
  private var lastChapter: ShelfNode? {
    guard let docId = progress.mostRecentDocId,
          let node,
          node.flatten().contains(where: { $0.id == docId })
    else { return nil }
    return store.node(for: docId)
  }

  private var chapterIndex: Int? {
    guard let lastChapter, let flat = node?.flatten() else { return nil }
    guard let index = flat.firstIndex(where: { $0.id == lastChapter.id }) else { return nil }
    return index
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
        ChapterListView(root: node, notebookName: book.notebookName, store: store)
      }
    }
    .navigationTitle(book.notebookName)
    .navigationBarTitleDisplayMode(.inline)
    .navigationBarHidden(false)  // 宿主书架隐藏了导航栏，push 目标要显式声明
    // 扉页就是一个阅读上下文。tab 栏在这一层没有用处，只会占掉底部的书名空间。
    .hidesTabBar()
    // 登记为 `ReadingProgress` 观察者。这是修「目录 → 正文闪退上一页」的关键一环：
    // 本页被目录盖住时关掉发布闸门，否则阅读进度一发布，iOS 15 会把
    // 书架→扉页→目录→正文 整条栈弹回到这一层（栈深 ≥3 时的系统行为）。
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
    if let node, !node.children.isEmpty {
      let preview = Array(node.children.prefix(4))
      VStack(alignment: .leading, spacing: 0) {
        HStack {
          Text("目录")
            .font(Typo.cardTitle)
            .foregroundColor(Palette.textPrimary)
          Spacer()
          Button {
            route = .chapters
          } label: {
            HStack(spacing: 2) {
              Text("全部 \(node.childCount) 章")
                .font(Typo.caption)
              Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
            }
            .foregroundColor(Palette.textTertiary)
          }
          .buttonStyle(.plain)
        }
        .padding(.horizontal, Metric.sideMargin)
        .padding(.bottom, 12)

        VStack(spacing: 0) {
          ForEach(Array(preview.enumerated()), id: \.element.id) { index, child in
            // 预览里的容器文档也直接跳目录，不进空白正文页
            Button {
              if child.isContainer {
                route = .chapters
              } else {
                route = .reader(docId: child.id, title: child.title)
              }
            } label: {
              ChapterRow(index: index + 1, node: child, showsArrow: true)
            }
            .buttonStyle(.plain)

            if index < preview.count - 1 {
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

  var body: some View {
    HStack(spacing: 12) {
      Text("\(index)")
        .font(.system(size: 12, weight: .medium))
        .foregroundColor(Palette.textTertiary)
        .monospacedDigit()
        .frame(width: 24, alignment: .trailing)

      VStack(alignment: .leading, spacing: 2) {
        Text(node.title)
          .font(Typo.body)
          .foregroundColor(Palette.textPrimary)
          .lineLimit(2)
          .multilineTextAlignment(.leading)
        if node.descendantCount > 0 {
          Text("\(node.descendantCount) 篇")
            .font(.system(size: 11))
            .foregroundColor(Palette.textTertiary)
        }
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
