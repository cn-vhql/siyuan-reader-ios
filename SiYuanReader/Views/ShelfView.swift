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
  /// 顶部 chip 的筛选状态。
  ///
  /// 从「只是一个 notebookId」升级成两级，是因为加了「今日」这个**跨笔记本**的筛法：
  /// 今日更新既是「哪个本子」的问题，也是「什么时候」的问题，两者可以叠加
  /// （看「AI与技术里今天动过的」）。用 `.today + notebookId` 表达比再开一个
  /// 布尔量清楚：chip 只是一组互斥的入口，底层条件只有一个。
  @State private var filter: ShelfFilter = .all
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

  /// 未筛选时每个笔记本分区的排布。三种轮换使用。
  enum SectionLayout {
    /// 横滑一排。首屏最省纵向，适合内容多的笔记本。
    case strip
    /// 三列网格。一次看全，适合十几本以内。
    case grid
    /// 一张大卡 + 四张小卡（左右分栏）。视觉重心最强，适合当间隔。
    case feature

    /// 按分区序号轮换。用 `%` 而不是随机：随机会让每次进页面排布都变，
    /// 用户会觉得「刚才那块怎么没了」；固定轮换则形成稳定的节奏。
    static func at(_ index: Int) -> SectionLayout {
      switch index % 3 {
      case 0: return .strip
      case 1: return .grid
      default: return .feature
      }
    }
  }

  /// 内容区实测宽度，供大小混排反算封面尺寸用。
  ///
  /// 为什么要在页面级别量、而不是让 `FeatureShelfLayout` 自己用
  /// `GeometryReader`：后者是贪心的，会占满父级的**全部垂直空间**而非内容高度，
  /// 放进 `ScrollView` 里就变成一整屏空白。用 `.background(...)` + `PreferenceKey`
  /// 量宽度则不参与布局，宽度一路传到需要的那个子视图。
  @State private var contentWidth: CGFloat = 0

  /// 内容区宽度（含左右边距）。
  private struct WidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
      value = max(value, nextValue())
    }
  }

  private var columns: [GridItem] {
    [GridItem(.flexible(), spacing: Metric.gridSpacing),
     GridItem(.flexible(), spacing: Metric.gridSpacing),
     GridItem(.flexible(), spacing: Metric.gridSpacing)]
  }

  /// 当前筛选下要显示的笔记本分组（「今日」会就地换成只含今日文档的分组）
  private var visibleSections: [ShelfSection] {
    let base = filter.notebookId.map { id in
      store.sections.filter { $0.id == id }
    } ?? store.sections
    guard filter.isToday else { return base }
    return todaySections(from: base)
  }

  /// 「今日」筛选：把每个笔记本里**今天创建或更新**的文档挑出来。
  ///
  /// 与 `shelfStripItem` 同一套卡片，只是数据源换了——不另做一种列表，
  /// 否则「今日」会变成一个和书架长得不同的页面，用户得重新学一遍怎么读它。
  ///
  /// 挑出来的都是**可读文档**（`todayRows` 已排掉目录页与空文档），
  /// 所以统一包成 `.single`：点进去直接是正文。这些文档里有些其实有子文档
  /// （它们是「书」的根），但「今日」问的是「今天读了哪些内容」，
  /// 把用户丢回一本书的扉页反而是多一次点击。
  private func todaySections(from base: [ShelfSection]) -> [ShelfSection] {
    let today = DocDateFormat.dayStamp()   // yyyyMMdd
    return base.compactMap { section in
      let rows = store.todayRows(in: section.id, dayStamp: today)
      guard !rows.isEmpty else { return nil }
      let books = rows.map { row in
        Book(
          id: row.id,
          title: row.title,
          notebookId: row.box,
          notebookName: section.notebook.name,
          chapterCount: 0,
          descendantCount: 0,
          emoji: row.emoji,
          coverColors: row.coverColors,
          created: row.created,
          updated: row.updated
        )
      }
      return ShelfSection(notebook: section.notebook, books: books, looseDocs: [])
    }
  }

  var body: some View {
    NavigationView {
      // **不要把这层背景写成 ZStack 的兄弟节点。**
      //
      // 之前是 `ZStack { Palette.canvas.ignoresSafeArea(); ScrollView { … } }`，
      // 结果顶部搜索栏被顶进状态栏。原因是 SwiftUI 的安全区传播规则：
      // ZStack 的尺寸取所有子视图的并集，一个子视图 `.ignoresSafeArea()`
      // 之后自身撑满全屏，ZStack 跟着变成全屏框，于是兄弟节点 ScrollView
      // 被提议到「不含安全区余量」的框里——挂在它上面的 `safeAreaInset`
      // 自然就贴到屏幕最上沿，钻进状态栏底下。
      //
      // 官方 Field Guide 的说法是「For more complicated hierarchies, it matters
      // a lot where you apply the ignoresSafeArea modifier」：加在容器上，整层
      // 撑出去；加在单个视图上，那个视图自己撑出去。但「加在 ZStack 的子视图上」
      // 属于两者之间——它撑出去的同时把容器也带大了，兄弟节点跟着吃亏。
      //
      // 改法：背景**不进布局**。`.background()` 是修饰符，只画在背后、不参与
      // 兄弟布局，安全区原样传给内容。
      //
      // ## 为什么顶部栏最终是「自己量安全区、只补差额」而不是 `safeAreaInset`
      //
      // `MainView` 把两个 `NavigationView` 叠在 `ZStack` 里用 `opacity` 切换
      // （切走再切回要保住滚动位置，所以两页都常驻）。iOS 15 的
      // `NavigationView` 在 `.navigationBarHidden(true)` 且被这样切换之后，
      // 会把子视图的 top safe area 报成 **0**——于是挂在 `safeAreaInset(edge: .top)`
      // 上的搜索栏贴到屏幕最上沿，钻进状态栏。表现就是「切到『我』再切回来」必现，
      // 而冷启动时正常。
      //
      // 第一版解法是在根内容上 `.ignoresSafeArea(.container, edges: .top)`、再用
      // `WindowSafeArea.topInset` 硬补一个常量。**那是个代价很大的错**：
      // `.ignoresSafeArea` 加在 NavigationView 的根内容上，那条「忽略」会顺着
      // 内容容器往上走，整个导航栈都按 top = 0 摆放——于是这一栈里 push 出来的
      // 扉页 / 目录 / 正文，**导航栏全被压在状态栏下**（它们共用这一个
      // `NavigationView`，根内容的行为就是整栈的行为）。
      //
      // 现在改成**不动安全区，只补差额**：
      // - 正常情况：`geo.safeAreaInsets.top` = 44/59/0，差额为 0，什么都不加；
      // - 报 0 的情况：差额 = `WindowSafeArea.topInset`，补回状态栏高度。
      // 两种情况的结果一模一样，而导航栈不受任何影响。
      GeometryReader { geo in
        // 只在「实际报的比真实值小」时补，永不叠加——所以修好了也不会变成双倍留白。
        let topDeficit = max(0, WindowSafeArea.topInset - geo.safeAreaInsets.top)
        // 底部不需要量：栏是 `MainView` 的 `overlay`，不参与本页布局，
        // 所以内容区恒结束在安全区边界，缺的正好是栏体 49pt（家指示条那段
        // 安全区本身已经让出来了）。这里写常量没有任何「猜」的成分。
        let bottomDeficit = Metric.tabBarHeight

        VStack(spacing: 0) {
          header
            .padding(.top, topDeficit + 8)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
            .background(Palette.canvas)

          ScrollView {
            // 外层**不能**用 LazyVStack：iOS 15 的 LazyVStack 嵌套 LazyVGrid（懒容器套懒容器、
            // 子视图又高）时内容高度/视口会算错，整屏内容消失变白，必须继续滚动很久才恢复
            // （系统 bug，见 rdar://FB9747151「LazyVStack + ScrollView blank issue」）。
            // 外层只有几个固定的块，用非懒 VStack 没有性能问题；
            // 懒加载交给每个分区内部的 LazyVGrid。
            VStack(alignment: .leading, spacing: 0) {
              chipRow
              statCards
              // 选了任何筛选（笔记本 / 今日）就把推荐位收起来。
              //
              // 推荐是「给你随便看看」的入口，而 chip 是「我要找某一类」的意图。
              // 两者同时在场时，筛选后的第一屏还被一张无关的推荐卡占着，
              // 用户得先划过去才看到他刚点的那个本子——筛选一旦发生，
              // 推荐就是在抢位置。
              if filter == .all {
                recommendation
              }
              shelves
            }
            // 末尾这一段是真让位，不是审美：最后一个分区的「查看全部」就在
            // 内容底部，不让出来就被底部栏压住（§12.11）。
            .padding(.bottom, 24 + bottomDeficit)
            // 量内容宽度给混排用。挂在 background 上不参与布局，
            // 也不会影响 ScrollView 的滚动行为。
            .background(
              GeometryReader { geo in
                Color.clear.preference(key: WidthKey.self, value: geo.size.width)
              }
            )
          }
          // 搜索/设置那一行在 VStack 里、滚动区外面，所以永远钉在顶部不动。
          // 之前它在 ScrollView 里面，滚动时整行跟着走，最后滑到状态栏下面。
          // `refreshable` 仍然挂在 ScrollView 上，下拉手势不受影响。
          .refreshable { await pullToRefresh() }
          .onPreferenceChange(WidthKey.self) { width in
            // 只在真正变化时写，避免滚动过程中反复触发状态更新。
            if abs(width - contentWidth) > 0.5 { contentWidth = width }
          }
        }
      }
      // 画布色铺满全屏（含状态栏与家指示条区域），但不参与布局。
      .background(Palette.canvas.ignoresSafeArea())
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
        FilterChip(title: "全部", isSelected: filter == .all) {
          filter = .all
        }
        // 「今日」排在笔记本前面：它是「时间」这一类入口，与下面「笔记本」这一类
        // 性质不同，放最前面才符合「先时间、再分类」的扫读顺序。
        FilterChip(title: "今日", isSelected: filter.isToday) {
          filter = filter.isToday ? .all : .today
        }
        ForEach(store.sections) { section in
          FilterChip(
            title: section.notebook.name,
            isSelected: filter.notebookId == section.id
          ) {
            // 点已选中的本子 = 取消（回到全部）；「今日」状态下点本子
            // = 今日 + 该本子（两个条件叠加，见 `ShelfFilter`）。
            let next: ShelfFilter = filter.notebookId == section.id
              ? (filter.isToday ? .today : .all)
              : (filter.isToday ? .todayIn(section.id) : .notebook(section.id))
            filter = next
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

  /// 「为你推荐」：三列两行，六个格子。
  ///
  /// 回到 3×2 网格（而不是横滑）是**信息密度**决定的：推荐位的职责是
  /// 「这几篇可能适合你」，用户希望一眼看全六个、再决定点哪个；横滑一次只
  /// 能看两张半，等于把「比较」变成了「翻页」。而推荐位本来就在首屏顶部，
  /// 不需要靠横滑来省垂直空间——省空间是下面「按笔记本分区」那几块的事。
  ///
  /// `recommendBatchSize` 正好是 6（`ShelfStore`），三列两行刚好一屏，
  /// 换一批就整块换掉，不会出现「最后一行只有一个」的破格。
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

        LazyVGrid(
          columns: [GridItem(.flexible(), spacing: Metric.gridSpacing),
                    GridItem(.flexible(), spacing: Metric.gridSpacing),
                    GridItem(.flexible(), spacing: Metric.gridSpacing)],
          alignment: .leading,
          spacing: Metric.gridRowSpacing
        ) {
          ForEach(rec.items) { item in
            Button {
              route = .book(item.book)
            } label: {
              // 推荐理由作为 `note` 传给 `BookCell`：与书架格子同一个组件，
              // 只是把底下的「更新 11月16日」换成一句推荐理由。
              // 不另做一个「推荐专用卡」——同一个格子、同一个封面，
              // 用户才能把它和书架里的书对上号。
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
    } else if filter.isToday && visibleSections.isEmpty {
      // 「今日」是个**可能为空**的筛选：没有今天动过的文档时，
      // 页面如果不说话，看起来就像加载失败（一片空白 + 一堆 chip）。
      // 明确说明「今天还没有」，并给出最可能的下一步。
      VStack(spacing: 12) {
        Image(systemName: "sun.max")
          .font(.system(size: 30, weight: .light))
          .foregroundColor(Palette.textTertiary)
        Text("今天还没有改动过的文档")
          .font(Typo.body)
          .foregroundColor(Palette.textSecondary)
        Text("在思源里新建或编辑一篇，就会出现在这里")
          .font(Typo.caption)
          .foregroundColor(Palette.textTertiary)
      }
      .frame(maxWidth: .infinity)
      .padding(.vertical, 70)
    } else {
      ForEach(Array(visibleSections.enumerated()), id: \.element.id) { sectionIndex, section in
        if !section.books.isEmpty || !section.looseDocs.isEmpty {
          SectionHeader(title: section.notebook.name, caption: sectionCaption(section))
            .padding(.horizontal, Metric.sideMargin)
            .padding(.top, 32)
            .padding(.bottom, 14)

          // 未筛选时按**分区轮换三种排布**：横滑 / 三列网格 / 大小混排。
          //
          // 为什么要轮换而不是统一一种：5 个笔记本连着往下滚时，如果每块都
          // 长得一模一样，页面会变成一条看不出边界的传送带——上一块的下沿
          // 和下一块的上沿接在一起，区头就被淹没了。换排布等于给每块一个
          // 形状上的「句号」，滚动时靠轮廓就能认出「进入新的一块」。
          //
          // 三种排布的信息效率其实不同（网格最省纵向、横滑最省首屏、
          // 混排最有视觉重心），轮换起来正好让不同大小的笔记本各得其所：
          // 182 篇的「输出」用横滑不至于铺 60 行，5 篇的「工作」用网格一屏看完。
          //
          // 筛选后统一回到网格：那时用户在「看全这一批」，任何滚动/裁切都是障碍。
          if filter.isFiltered || filter.isToday {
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
            let items = section.books + section.looseDocs
            switch SectionLayout.at(sectionIndex) {
            case .strip:
              ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Metric.gridSpacing) {
                  ForEach(items) { book in
                    shelfStripItem(book)
                  }
                }
                .padding(.horizontal, Metric.gridMargin)
              }
            case .grid:
              LazyVGrid(columns: columns, alignment: .leading, spacing: Metric.gridRowSpacing) {
                ForEach(items) { book in
                  gridItem(book)
                }
              }
              .padding(.horizontal, Metric.gridMargin)
            case .feature:
              // 少于一屏的区块不值得混排：一张大卡 + 一张小卡看着像排版失误。
              // 三个以上才有「主次」可言。
              if items.count >= 3, contentWidth > 0 {
                // 宽度实测后传进去：混排的封面尺寸必须从可用宽度反算，
                // 见 `FeatureShelfLayout` 的注释。`contentWidth` 为 0 时
                // （首帧还没量到）先走下面的网格回落，避免用 0 宽算出一堆负 frame。
                FeatureShelfLayout(
                  books: Array(items.prefix(5)),
                  availableWidth: contentWidth - Metric.gridMargin * 2
                ) { book in
                  route = .book(book)
                }
                .padding(.horizontal, Metric.gridMargin)
              } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: Metric.gridRowSpacing) {
                  ForEach(items) { book in
                    gridItem(book)
                  }
                }
                .padding(.horizontal, Metric.gridMargin)
              }
            }
          }

          if !filter.isFiltered && !filter.isToday {
            WideButton("查看全部 \(section.notebook.name)", centered: true) {
              filter = .notebook(section.id)
            }
            .padding(.horizontal, Metric.sideMargin)
            .padding(.top, 14)
          }
        }
      }
    }
  }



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
      VStack(alignment: .leading, spacing: 6) {
        BookCover(book: book)
          .frame(width: Metric.shelfStripCoverWidth)
        // 与 `BookCell` 同一套两行书名 + 固定行高：横滑区和网格是同一个书架的
        // 两种排布，书名断行位置不同会让人以为是两批不同的书。
        // 横滑卡比网格宽（108 vs 103），两行就是 13 个字，足够绝大多数标题。
        Text(book.title)
          .font(.system(size: 13))
          .foregroundColor(Palette.textPrimary)
          .lineLimit(2)
          .lineSpacing(1)
          .truncationMode(.tail)
          .frame(
            width: Metric.shelfStripCoverWidth,
            height: Metric.cellTitleHeight(fontSize: 13),
            alignment: .topLeading
          )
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

// MARK: - 筛选状态

/// 顶部 chip 的筛选条件。
///
/// 两个维度：**时间**（今日 / 不限）与**笔记本**（某一个 / 全部）。
/// 之所以做成一个 `enum` 而不是两个独立变量，是因为 chip 行是**互斥**的一组：
/// 「全部」「今日」「Agent_MCP」… 任意时刻只有一个是被选中的高亮态。
/// 两个独立布尔量能表达出「今日 + 全部 + 某个本子同时高亮」这类不存在的高亮组合，
/// 而枚举在类型层面就排除了它。
enum ShelfFilter: Equatable {
  case all
  case today
  case notebook(String)
  case todayIn(String)

  var isToday: Bool {
    switch self {
    case .today, .todayIn: return true
    case .all, .notebook: return false
    }
  }

  var notebookId: String? {
    switch self {
    case .notebook(let id), .todayIn(let id): return id
    case .all, .today: return nil
    }
  }

  /// 是否已进入某种筛选（决定横滑条要不要改成网格）
  var isFiltered: Bool { self != .all }
}
