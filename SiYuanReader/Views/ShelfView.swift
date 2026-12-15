import SwiftUI

/// 书架首页。
///
/// 结构照搬微信读书首页（实测 390×844pt）：
/// 搜索框 → 筛选 chip 行 → 横滑统计卡 → 区头 → 3 列封面网格 → 通栏按钮。
/// 差别只有两处：① chip 是**筛选器**而不是跳转入口，所以下面永远只有一块网格；
/// ② 「为你推荐」换成按笔记本分组的真实书架。
@MainActor
struct ShelfView: View {
  @EnvironmentObject private var state: AppState
  @StateObject private var store = ShelfStore()
  @StateObject private var progress = ReadingProgress.shared
  @State private var selectedNotebookId: String?
  @State private var showSearch = false
  @State private var showSettings = false

  private var columns: [GridItem] {
    [GridItem(.flexible(), spacing: Metric.gridSpacing),
     GridItem(.flexible(), spacing: Metric.gridSpacing),
     GridItem(.flexible(), spacing: Metric.gridSpacing)]
  }

  /// 当前筛选下要显示的笔记本分组
  private var visibleSections: [ShelfSection] {
    guard let selectedNotebookId else { return store.sections }
    return store.sections.filter { $0.id == selectedNotebookId }
  }

  var body: some View {
    NavigationView {
      ZStack {
        Palette.canvas.ignoresSafeArea()

        ScrollView {
          LazyVStack(alignment: .leading, spacing: 0, pinnedViews: []) {
            header
            chipRow
            statCards
            shelves
          }
          .padding(.bottom, 24)
        }
        .refreshable { await reload() }
      }
      .background(
        // 搜索用 push 而不是 sheet：点进搜索结果后返回，会回到「搜索页」，
        // 而不是把搜索结果一并丢掉——这是两种导航模式的实质差别。
        // 设置仍是 sheet：它是个明确的、做完就关的任务。
        // 放在 background 里是 iOS 15 的惯用法：label 是 EmptyView 不可见，
        // 也不会占布局；isActive 驱动跳转。
        NavigationLink(isActive: $showSearch) {
          SearchView().environmentObject(state)
        } label: { EmptyView() }
      )
      .navigationBarHidden(true)
      .navigationViewStyle(.stack)
      .sheet(isPresented: $showSettings) {
        SettingsView().environmentObject(state)
      }
      .task { await reload() }
    }
  }

  // MARK: - 头部

  private var header: some View {
    HStack(spacing: 10) {
      ShelfSearchField(placeholder: "搜索文档、标签…") { showSearch = true }
      Button { showSettings = true } label: {
        Image(systemName: "text.justify")
          .font(.system(size: 17, weight: .medium))
          .foregroundColor(Palette.textSecondary)
          .frame(width: 36, height: Metric.searchBarHeight)
          .background(Palette.surfaceMuted, in: Capsule())
      }
      .buttonStyle(.plain)
    }
    .padding(.horizontal, Metric.sideMargin)
    .padding(.top, 8)
  }

  // MARK: - 筛选 chip

  private var chipRow: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: Metric.chipSpacing) {
        FilterChip(title: "全部", isSelected: selectedNotebookId == nil) {
          selectedNotebookId = nil
        }
        ForEach(store.sections) { section in
          FilterChip(
            title: section.notebook.name,
            isSelected: selectedNotebookId == section.id
          ) {
            selectedNotebookId = selectedNotebookId == section.id ? nil : section.id
          }
        }
      }
      .padding(.horizontal, Metric.sideMargin)
      .padding(.vertical, 4)
    }
    .padding(.top, 12)
  }

  // MARK: - 统计卡（横滑，第三张露一半暗示可滑）

  private var statCards: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 15) {
        StatCard(
          label: "\(monthLabel)阅读",
          value: "\(progress.monthlyDocCount)",
          unit: "篇"
        ) {
          MiniBars(values: progress.monthDailySeconds)
        }

        StatCard(
          label: "本周阅读",
          value: "\(max(progress.weekSeconds / 60, 0))",
          unit: "分钟"
        ) {
          WeekDots(active: progress.weekActiveDays)
        }

        if let book = continueBook {
          NavigationLink {
            BookDetailView(book: book, store: store)
          } label: {
            ContinueCard(book: book)
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, Metric.sideMargin)
    }
    .padding(.top, 16)
  }

  private var monthLabel: String {
    let formatter = DateFormatter()
    formatter.dateFormat = "M月"
    return formatter.string(from: Date())
  }

  /// 「继续阅读」指向的那本书：最近打开的文档 → 它的顶层祖先 → 对应的书。
  ///
  /// 不能用标题比对：`book.title` 来自 `content`（文档标题），
  /// 而 `breadcrumb` 来自 `path`（文件名），两者在思源里可以不同。
  /// 所以用顶层节点的 `key` 先定位节点，再用 id 找回 `Book`。
  private var continueBook: Book? {
    guard let docId = progress.mostRecentDocId,
          let node = store.node(for: docId),
          let rootKey = node.breadcrumb.first
    else { return nil }

    for section in store.sections {
      guard let top = store.tree(for: section.id).first(where: { $0.key == rootKey }),
            let book = section.books.first(where: { $0.id == top.id })
      else { continue }
      return book
    }
    return nil
  }

  // MARK: - 书架

  @ViewBuilder
  private var shelves: some View {
    if store.isLoading && store.sections.isEmpty {
      HStack(spacing: 10) {
        ProgressView()
        Text("读取书架…").font(Typo.caption).foregroundColor(Palette.textSecondary)
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 60)
    } else if let errorText = store.errorText, store.sections.isEmpty {
      VStack(spacing: 10) {
        Image(systemName: "exclamationmark.triangle")
          .font(.system(size: 30))
          .foregroundColor(.orange)
        Text("书架加载失败").font(Typo.cardTitle).foregroundColor(Palette.textPrimary)
        Text(errorText)
          .font(Typo.caption)
          .foregroundColor(Palette.textSecondary)
          .multilineTextAlignment(.center)
          .padding(.horizontal, 40)
        Button("重试") { Task { await reload(force: true) } }
          .font(Typo.body)
          .foregroundColor(Palette.accent)
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 60)
    } else {
      ForEach(visibleSections) { section in
        if !section.books.isEmpty {
          SectionHeader(title: section.notebook.name, caption: "\(section.books.count) 本")
            .padding(.horizontal, Metric.sideMargin)
            .padding(.top, 32)
            .padding(.bottom, 14)

          LazyVGrid(columns: columns, alignment: .leading, spacing: Metric.gridRowSpacing) {
            ForEach(section.books) { book in
              NavigationLink {
                BookDetailView(book: book, store: store)
              } label: {
                BookCell(book: book)
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, Metric.gridMargin)

          if section.looseCount > 0 {
            NavigationLink {
              LooseDocsView(section: section, store: store)
            } label: {
              WideButton("散篇", trailingText: "\(section.looseCount) 篇") {}
                .allowsHitTesting(false)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Metric.sideMargin)
            .padding(.top, 20)
          }
        }
      }
    }
  }

  // MARK: - 数据

  private func reload(force: Bool = false) async {
    if state.notebooks.isEmpty { await state.loadNotebooks() }
    guard let api = state.api else { return }
    await store.loadIfNeeded(api: api, notebooks: state.notebooks, force: force)
  }
}

// MARK: - 继续阅读卡

/// 第三张统计卡右移成「继续阅读」，故意露出半个宽度暗示可横滑。
struct ContinueCard: View {
  let book: Book

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("继续阅读")
        .font(.system(size: 12))
        .foregroundColor(Palette.textSecondary)
      Spacer(minLength: 4)
      Text(book.title)
        .font(.system(size: 22, weight: .semibold, design: .serif))
        .foregroundColor(Palette.textPrimary)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
      Spacer(minLength: 8)
      HStack(spacing: 4) {
        Text(book.subtitle ?? "打开")
          .font(.system(size: 11))
          .foregroundColor(Palette.textTertiary)
          .lineLimit(1)
        Spacer(minLength: 0)
        Image(systemName: "chevron.right")
          .font(.system(size: 10, weight: .semibold))
          .foregroundColor(Palette.textTertiary)
      }
    }
    .padding(14)
    .frame(width: 142, height: Metric.statCardHeight, alignment: .leading)
    .background(Palette.surface, in: RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous))
  }
}
