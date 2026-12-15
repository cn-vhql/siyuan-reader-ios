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
  /// 与 `ShelfStore.shared` 是同一个实例：阅读页要靠它算「同目录下一篇」。
  ///
  /// 用 `@ObservedObject` 而非 `@StateObject`：这是**全局单例**，书架不拥有它。
  /// （两个属性包装器在这里功能上等价，但 `@StateObject` 会给人“这里创建了一份”的错觉，
  /// 而这个错觉正是把树做成两份的起点。）
  @ObservedObject private var store = ShelfStore.shared
  @StateObject private var progress = ReadingProgress.shared
  @State private var selectedNotebookId: String?
  /// 统一的 push 目标。
  ///
  /// 不用「每个格子一个 NavigationLink」：那样链接会跟着 LazyVGrid 一起被回收，
  /// 书架一重绘就有部分书闪退（iOS 15 的已知行为，详见 `PushDestination` 的注释）。
  /// 改成「格子只发按钮事件 → 根视图一个恒定链接」，路径就稳了。
  @State private var route: ShelfRoute?
  @State private var showSettings = false

  /// 一次 push 能去的地方。
  enum ShelfRoute: Hashable {
    case book(Book)
    case search
  }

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
          // 外层**不能**用 LazyVStack：iOS 15 的 LazyVStack 嵌套 LazyVGrid（懒容器套懒容器、
          // 子视图又高）时内容高度/视口会算错，整屏内容消失变白，必须继续滚动很久才恢复
          // （系统 bug，见 rdar://FB9747151「LazyVStack + ScrollView blank issue」）。
          // 外层只有 5 个固定的块（header/chip/statCards/recommendation/shelves），
          // 用非懒 VStack 没有性能问题；懒加载交给每个分区内部的 LazyVGrid。
          VStack(alignment: .leading, spacing: 0) {
            header
            chipRow
            statCards
            recommendation
            shelves
          }
          .padding(.bottom, 24)
        }
        .refreshable { await pullToRefresh() }
      }
      // 所有 push 都走这一个恒定链接，挂在 background 上不参与懒回收。
      // 搜索也走 push 而不是 sheet：点进结果后返回，应该回到「搜索结果」，
      // 而不是把结果一并丢掉。设置仍是 sheet——那是个做完就关的任务。
      .pushDestination($route) { route in
        switch route {
        case .search:
          SearchView().environmentObject(state)
        case let .book(book):
          if book.kind == .book {
            BookDetailView(book: book, store: store)
          } else {
            ReaderView(entry: ReaderEntry(docId: book.id, title: book.title))
          }
        }
      }
      .navigationBarHidden(true)
      .navigationViewStyle(.stack)
      .sheet(isPresented: $showSettings) {
        SettingsView().environmentObject(state)
      }
      // 登记为 `ReadingProgress` 观察者：本页被 push 盖住时关掉发布闸门。
      // 不登记的话，扉页/目录压在下面重绘会把上面两层导航一起弹掉（见
      // `tracksReadingProgress` 的注释）。
      .tracksReadingProgress()
      // 回到根（计数器变 nil）就立刻把底部栏拍回可见。
      //
      // 不再依赖「被 pop 的页面会在转场前收到 onDisappear」那个假设——
      // iOS 15 的 `NavigationView` 会把它推到转场之后，而底部栏的恢复
      // 又等一个延迟，两层叠起来就是用户看到的「返回书架后 tab 过几秒才出来」。
      // `route` 由 `PushDestination` 的 `isActive` set 闭包写入，与转场无关。
      .onChange(of: route) { newValue in
        if newValue == nil { TabBarState.shared.showAllImmediately() }
      }
      .task { await reload() }
    }
  }

  // MARK: - 头部

  private var header: some View {
    HStack(spacing: 10) {
      ShelfSearchField(placeholder: "搜索文档、标签…") { route = .search }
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
          Button {
            route = .book(book)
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

  // MARK: - 为你推荐

  /// 「为你推荐」：一张横向卡片，里面是 6 个缩小版格子。
  ///
  /// 为什么不用 3 列网格：它会和下面的真实书架长得完全一样，
  /// 用户会以为推荐的书已经加进书架了。所以整块包在一张浅色卡里，
  /// 加上「换一批」——「可以刷新的一个推荐位」比「第二份书架」表意准确。
  @ViewBuilder
  private var recommendation: some View {
    if let rec = store.recommendation, !rec.items.isEmpty {
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Text("为你推荐")
            .font(Typo.cardTitle)
            .foregroundColor(Palette.textPrimary)
          Spacer()
          Button {
            withAnimation(.easeInOut(duration: 0.18)) {
              store.shuffleRecommendation()
            }
          } label: {
            HStack(spacing: 3) {
              Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 11, weight: .semibold))
              Text("换一批")
                .font(Typo.caption)
            }
            .foregroundColor(Palette.textSecondary)
          }
          .buttonStyle(.plain)
        }

        LazyVGrid(
          columns: [GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14)],
          alignment: .leading,
          spacing: 14
        ) {
          ForEach(rec.items) { item in
            Button {
              route = .book(item.book)
            } label: {
              BookCell(book: item.book, note: item.reason)
            }
            .buttonStyle(.plain)
          }
        }
      }
      .padding(14)
      .background(
        Palette.surface,
        in: RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous)
      )
      .padding(.horizontal, Metric.sideMargin)
      .padding(.top, 26)
    }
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
        if !section.books.isEmpty || !section.looseDocs.isEmpty {
          SectionHeader(title: section.notebook.name, caption: sectionCaption(section))
            .padding(.horizontal, Metric.sideMargin)
            .padding(.top, 32)
            .padding(.bottom, 14)

          // 散篇不再单独一张「散篇 N 篇」入口卡，而是和书一样铺进同一张封面网格。
          //
          // 理由：散篇和书是同级内容，之前做成通栏卡等于把它们降格成「入口」；
          // 而且用户点进去还得在纯文字列表里再找一次。直接铺成格子，
          // 一篇文稿和一本薄书在书架上是同一层级的对象，一屏就能选中。
          // 区分仍然清楚：`PaperCover`（白纸 + 稿纸横线 + 装订线）vs `VolumeCover`（渐变 + 书脊）。
          LazyVGrid(columns: columns, alignment: .leading, spacing: Metric.gridRowSpacing) {
            ForEach(section.books) { book in
              Button {
                route = .book(book)
              } label: {
                BookCell(book: book)
              }
              .buttonStyle(.plain)
            }
            ForEach(section.looseDocs) { doc in
              Button {
                route = .book(doc)
              } label: {
                BookCell(book: doc)
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, Metric.gridMargin)
        }
      }
    }
  }

  /// 区头右侧的计数。
  ///
  /// 有散篇时必须把两者分开写：「N 本」里把文稿也算进去会让计数对不上
  /// 用户数得出来的封面数（封面本来就长得不一样）。
  private func sectionCaption(_ section: ShelfSection) -> String {
    if section.looseDocs.isEmpty {
      return "\(section.books.count) 本"
    }
    if section.books.isEmpty {
      return "\(section.looseDocs.count) 篇"
    }
    return "\(section.books.count) 本 · \(section.looseDocs.count) 篇散篇"
  }

  // MARK: - 数据

  /// 下拉刷新。
  ///
  /// 两个修正（问题 #1「下拉回弹生硬卡顿」的真正来源）：
  ///
  /// 1. **以前下拉根本不刷新。** `reload()` 走 `loadIfNeeded(force: false)`，
  ///    而 `loaded == true` 时它立即 return：手势下拉、spinner 一闪、内容反而没动，
  ///    手感就是「卡了一下」。用户下拉是要拿新数据，所以这里必须 `force: true`。
  ///
  /// 2. **spinner 至少要在位 0.4 秒。** 单个笔记本的树只要 0.08s，
  ///    接口本地化了以后往往 30ms 就返回，spinner 在同一个 runloop 里展开又收起，
  ///    看起来就是“顿一下”。给一个最短展示时长，回弹才是连续动画而不是抽动。
  private func pullToRefresh() async {
    let started = Date()
    await reload(force: true)
    let elapsed = Date().timeIntervalSince(started)
    if elapsed < 0.4 {
      try? await Task.sleep(nanoseconds: UInt64((0.4 - elapsed) * 1_000_000_000))
    }
  }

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
