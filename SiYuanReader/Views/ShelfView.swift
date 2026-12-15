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
          // 外层只有几个固定的块，用非懒 VStack 没有性能问题；
          // 懒加载交给每个分区内部的 LazyVGrid。
          VStack(alignment: .leading, spacing: 0) {
            chipRow
            statCards
            recommendation
            shelves
          }
          .padding(.bottom, 24)
        }
        // 搜索/设置那一行**留在滚动区外面**，于是它永远钉在顶部不动。
        //
        // 之前它在 ScrollView 里面，滚动时整行跟着走，最后滑到状态栏下面——
        // 就是用户看到的「顶部栏位置异常」：搜索框被状态栏压住一半。
        // `safeAreaInset(edge: .top)` 让它占住顶部安全区、内容在它下面滚动，
        // 同时保留 `refreshable`（下拉手势仍然作用在 ScrollView 上）。
        .safeAreaInset(edge: .top, spacing: 0) {
          header
            .padding(.bottom, 8)
            .background(Palette.canvas)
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

  /// 「为你推荐」：一张卡片，**横向滚动**的一排文档。
  ///
  /// 三个决定，每个都对应之前的一处问题：
  ///
  /// 1. **横滑而不是 3 列网格。** 网格会和下面的真实书架长得一模一样，
  ///    用户会以为推荐的内容已经加进书架了。横滑一排只在推荐区出现，
  ///    「一屏露两张半」的裁切本身就在说「这里可以滑、而且不止这些」。
  ///
  /// 2. **推文档而不是书。** 推荐的对象是「接下来读这一篇」，
  ///    所以点进去要直接是正文（`bookForDocument` 把 `chapterCount` 置 0，
  ///    路由因此走 `ReaderView` 而不是扉页）。
  ///
  /// 3. **卡片上不画封面。** 封面在这套 UI 里等于「一本书」，
  ///    等于「点进去还要再选一章」。改成纸片式：标题 + 出处 + 理由。
  @ViewBuilder
  private var recommendation: some View {
    if let rec = store.recommendation, !rec.items.isEmpty {
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .firstTextBaseline) {
          Text("为你推荐")
            .font(Typo.cardTitle)
            .foregroundColor(Palette.textPrimary)
          Spacer()
          refreshButton
        }
        .padding(.horizontal, 14)

        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: Metric.recommendCardSpacing) {
            ForEach(rec.items) { item in
              Button {
                route = .book(item.book)
              } label: {
                RecommendedDocCell(
                  book: item.book,
                  reason: item.reason,
                  source: sourcePath(for: item.doc)
                )
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, 14)
        }
      }
      .padding(.vertical, 14)
      .background(
        Palette.surface,
        in: RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous)
      )
      .padding(.horizontal, Metric.sideMargin)
      .padding(.top, 26)
    }
  }

  private var refreshButton: some View {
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

  /// 推荐卡上的出处：`笔记本名 / 上级目录`。
  ///
  /// 只写笔记本名太粗（「AI与技术」下有 91 篇），只写目录又不知道在哪个本子里，
  /// 所以两段都写、从头部截断（`truncationMode(.head)`）——
  /// 越靠后的目录越能说明这篇是什么。
  private func sourcePath(for doc: RecommendationEngine.Doc) -> String {
    guard let node = store.node(for: doc.id) else {
      return doc.notebookName
    }
    // breadcrumb 含自己，去掉最后一层留父目录
    let parents = node.breadcrumb.dropLast()
    guard !parents.isEmpty else { return doc.notebookName }
    let tail = parents.suffix(2).joined(separator: " / ")
    return doc.notebookName.isEmpty ? tail : "\(doc.notebookName) / \(tail)"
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

          // 横向滚动条（参考用户给的书城截图：神作榜 / 12月新书速览都是横滑一排）。
          //
          // 为什么从 3 列网格改成横滑：
          // - 网格是「一次看全」，横滑是「一眼看出还有更多」。书架页有 5 个笔记本，
          //   每个都铺成网格会让首屏变成一面墙，用户永远滚不到第三个笔记本；
          // - 横滑按笔记本分组时，每组贡献一行（~150pt），而不是 2~20 行，
          //   页面长度从「不可预测」变成「每组固定高度」，滚动位置也就稳定了。
          //
          // 散篇与书仍然同级、同排：`PaperCover` vs `VolumeCover` 的视觉差异
          // 比任何标签都清楚，不需要分成两个区。
          if isFiltered {
            // 选中某个笔记本 = 用户想「看全这个本子」，这时横滑反而碍事：
            // 铺成网格，一屏能扫完、也能直接数出有多少本。
            LazyVGrid(columns: columns, alignment: .leading, spacing: Metric.gridRowSpacing) {
              ForEach(section.books) { book in
                gridItem(book)
              }
              ForEach(section.looseDocs) { doc in
                gridItem(doc)
              }
            }
            .padding(.horizontal, Metric.gridMargin)
          } else {
            ScrollView(.horizontal, showsIndicators: false) {
              HStack(spacing: Metric.gridSpacing) {
                ForEach(section.books) { book in
                  shelfStripItem(book)
                }
                ForEach(section.looseDocs) { doc in
                  shelfStripItem(doc)
                }
              }
              .padding(.horizontal, Metric.gridMargin)
            }
          }

          // 「查看全部」通栏按钮：横滑区只能露出几张，
          // 必须给一个明确的出口，否则用户会以为这个笔记本里只有这几本。
          //
          // 点它 = 筛选到这一个笔记本（chipRow 里对应 chip 高亮，可再点取消），
          // 此时该笔记本改铺**完整网格**——见下面的 `filteredOut` 分支。
          if selectedNotebookId == nil {
            WideButton("查看全部 \(section.notebook.name)", centered: true) {
              selectedNotebookId = section.id
            }
            .padding(.horizontal, Metric.sideMargin)
            .padding(.top, 14)
          }
        }
      }
    }
  }

  private var isFiltered: Bool { selectedNotebookId != nil }

  /// 网格模式下的一个格子（筛选到单个笔记本时用）。
  private func gridItem(_ book: Book) -> some View {
    Button {
      route = .book(book)
    } label: {
      BookCell(book: book)
    }
    .buttonStyle(.plain)
  }

  /// 横滑区里的一个格子：固定封面宽度 + 下方书名。
  ///
  /// 必须显式给宽度：`BookCover` 用的是 `frame(maxWidth: .infinity)`，
  /// 在横滑的 HStack 里没有父级定宽，会退化成「内容宽度」导致整排宽度乱跳。
  private func shelfStripItem(_ book: Book) -> some View {
    Button {
      route = .book(book)
    } label: {
      VStack(alignment: .leading, spacing: 7) {
        BookCover(book: book)
          .frame(width: Metric.shelfStripCoverWidth)
        Text(book.title)
          .font(.system(size: 13))
          .foregroundColor(Palette.textPrimary)
          .lineLimit(1)
          .truncationMode(.tail)
          .frame(width: Metric.shelfStripCoverWidth, alignment: .leading)
      }
    }
    .buttonStyle(.plain)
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
