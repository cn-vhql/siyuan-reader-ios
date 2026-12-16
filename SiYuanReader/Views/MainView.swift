import SwiftUI

/// 一级入口只有两个 tab：书架 / 我。
///
/// 搜索不占 tab——书架顶部就有搜索框（参考图也是这个结构）。
/// 少一个 tab 的价值：tab bar 上每格从 130pt 变成 195pt，图标和文字都更从容，
/// 而搜索这种「一天用一次」的功能不值得占掉常驻的六分之一屏宽。
///
/// ## 为什么底部栏是自绘的
///
/// 系统的 `TabView` 在这里有两个绕不过去的问题，而它们是**同一个根因**：
/// tab bar 归 `UITabBarController` 所有，是所有 tab 内容的**兄弟**节点。
///
/// 1. 滚动时它会变成半透明（iOS 16+）/ 玻璃（iOS 26），内容从底下穿过去。
///    `UITabBarAppearance` 与 `.toolbarBackground(…)` 各有各的不生效场景：
///    前者对新建实例无效，后者在 `TabView` 上偶发被忽略。
/// 2. push 之后它不会走。要么让栏真正退出布局（`hidesBottomBarWhenPushed` /
///    `.toolbar(.hidden, for: .tabBar)`）——但那会改变 bottom safe area，
///    iOS 15 的 `NavigationView` 在转场中遇到子树重排就会把刚推入的页面弹回；
///    要么用 `transform` 把它移出屏幕——但系统一旦重建 tab bar 实例，
///    写入的状态就丢了，「阅读页底部还顶着 tab」于是时有时无。
///
/// 结论：**不跟系统 tab bar 搏斗，自己画一条（`AppTabBar`）。**
/// 颜色由我们填，所以永远不会半透明；它是本视图里的一层，
/// 可见性只看导航栈深度（`router.isAtRoot`），所以 push 之后该走就走。
///
/// ## 自绘导航栈（2026-12-16 重建）
///
/// 以前 push 出来的页面各自包一层 `NavigationView`，而 iOS 15 的那套容器在
/// 栈深 ≥3 时会因为任意一层重绘而把上面几层弹掉。现在整个 App 只有
/// **一个** `NavRouter`，所有页面都是 `NavStackHost` 里的层（`Views/NavStack.swift`），
/// 两个 tab 只是这个栈的**根页**的内容。
///
/// 这也让底部栏的显隐变成一件平凡的事：栈空就是根页，根页就该显示栏。
/// 不再需要 `TabBarState` 那套「谁申请隐藏了」的身份集合，也不再需要
/// 「被 pop 的页面 onDisappear 会不会来得太晚」这类假设。
@MainActor
struct MainView: View {
  /// 当前 tab。两个 tab 的内容都常驻（`opacity` 切换而不是 `if`），
  /// 与系统 `TabView` 的行为对齐：切走再切回来，滚动位置和筛选状态都还在。
  @State private var selection: MainTab = .shelf
  /// 全 App 唯一的一个导航栈。
  @StateObject private var router = NavRouter()
  /// 目的地里要给每页注入 `AppState`（`SearchView` / `ReaderView` 读 `state`）。
  @EnvironmentObject private var state: AppState

  var body: some View {
    NavStackHost(router: router, allowsInteractivePop: Self.allowsInteractivePop) { route in
      destination(route)
    } root: {
      ZStack {
        ShelfView()
          .opacity(selection == .shelf ? 1 : 0)
          .allowsHitTesting(selection == .shelf)
          .accessibilityHidden(selection != .shelf)

        MeView()
          .opacity(selection == .me ? 1 : 0)
          .allowsHitTesting(selection == .me)
          .accessibilityHidden(selection != .me)
      }
      // 用 `overlay` 而不是 `safeAreaInset`：后者本意是让滚动的最后一行自动让出 49pt，
      // 但它靠的是「外层 inset 透传进内层滚动页」。而两个 tab 页面分别用
      // `Metric.tabBarHeight` 显式留出这一段（见 `ShelfView` / `MeView` 末尾的
      // `padding(.bottom)`），栏本身不参与任何一个页面的布局。
      //
      // 顺带一个收益：栏的显隐从此**永不改变 safe area**。
      .overlay(alignment: .bottom) {
        AppTabBar(selection: $selection)
          .opacity(router.isAtRoot ? 1 : 0)
          .allowsHitTesting(router.isAtRoot)
          .animation(.easeOut(duration: 0.2), value: router.isAtRoot)
      }
    }
    // 顶部不再在这里做任何事：留白是每页 `TopBarArea` 自己的责任
    // （每个页面根内容 `.ignoresTopSafeAreaForTopBar()` + 按屏幕真值补）。
  }

  // MARK: - 目的地

  /// 路由表 → 页面。
  ///
  /// 每个页面自己都不再持有路由：push 走 `@Environment(\.nav).push(...)`。
  private func destination(_ route: AppRoute) -> some View {
    Group {
      switch route {
      case .search:
        SearchView()
      case let .detail(book):
        BookDetailView(book: book, store: ShelfStore.shared)
      case let .chapters(bookId, notebookName):
        // 只取一次快照：目录页不该观察 `ShelfStore`（见 `ChapterListView` 的注释）。
        ChapterListView(root: ShelfStore.shared.node(for: bookId), notebookName: notebookName)
      case let .reader(entry):
        ReaderView(entry: entry)
      }
    }
    .environmentObject(state)
  }

  /// 哪一页不接原生侧滑。
  ///
  /// 只有阅读页：它整页是 `WKWebView`，原生手势收不到触摸；那一页的侧滑在
  /// JS 里判（`reader.js`），判到后回调 `nav.pop()`。两边都接 = 一次右拖退两层。
  ///
  /// `nonisolated`：这是个纯函数，且要作为 `(AppRoute) -> Bool` 函数值
  /// 传给 `NavStackHost`——带 `@MainActor` 的函数值转不过去。
  nonisolated private static func allowsInteractivePop(_ route: AppRoute) -> Bool {
    if case .reader = route { return false }
    return true
  }
}

// MARK: - 我

/// 「我」页：把统计、服务器信息、设置合成一页。
///
/// 数据全部来自 `ReadingProgress`（纯本地），不发请求——
/// 打开这个页面永远是瞬时的，这也是它唯一值得存在的理由。
@MainActor
struct MeView: View {
  @EnvironmentObject private var state: AppState
  @StateObject private var progress = ReadingProgress.shared
  @State private var showSettings = false
  @ObservedObject private var appearance = AppearanceStore.shared

  var body: some View {
    // 这里原来包着一层 `NavigationView`（为了让 sheet / 设置页有导航栏）。
    // 现在没有系统导航栈了：本页是 `NavStackHost` 的根页内容的一层，
    // 所有 push 走 `NavRouter`，设置页仍是 sheet（`SettingsView` 自己带
    // `NavigationView`，那是 sheet 的展示上下文，可以留）。
    VStack(spacing: 0) {
      // 大标题与主题按钮**同一行**，自己排。
      //
      // 之前是「`TopBar` 只放主题按钮（标题参数传空）+ 大标题作为内容
      // 随 ScrollView 滚」，两者归两层布局管，于是基线不在一条线上：
      // 大标题是 34pt 粗体，按钮是 17pt 图标装在 44pt 方框里，
      // 两边的「行高中心」差了好几像素，看上去就是一个偏高一个偏低。
      //
      // 现在只留一层 `HStack(alignment: .center)`：`frame(height: 44)`
      // 与其它页的 `TopBar` 同高（切 tab 时内容不会跳），两个元素
      // 因 `.center` 对齐而天然共用一条中轴。
      TopBarArea {
        HStack(alignment: .center, spacing: 8) {
          Text("我")
            .font(.system(size: 34, weight: .bold))
            .foregroundColor(Palette.textPrimary)
          Spacer(minLength: 0)
          themeMenu
        }
        // 右侧少让 10pt：文字按字形对齐左边距，40pt 的图标框有内白，
        // 同用 20pt 会让图标看上去往里缩。
        .padding(.leading, Metric.sideMargin)
        .padding(.trailing, Metric.sideMargin - 10)
        .frame(height: 44)
      }

      ScrollView {
        VStack(spacing: 0) {
          statsBlock
          libraryBlock
          aboutBlock
        }
        // 显式让出底部栏（栏是 `MainView` 的 overlay，不参与本页布局）。
        // 用常量而不是 `safeAreaInset`：栏的显隐不该改变任何一个页面的布局。
        .padding(.bottom, 30 + Metric.tabBarHeight)
      }
    }
    .background(Palette.canvas.ignoresSafeArea())
    // 同 `ShelfView`：自己忽略 top，`TopBarArea` 按屏幕真值补回。
    // 这一页尤其必须写：它就是「切 tab 后书架顶部错位」的触发方。
    .ignoresTopSafeAreaForTopBar()
    .sheet(isPresented: $showSettings) {
      SettingsView().environmentObject(state)
    }
  }

  // MARK: - 主题切换

  /// 右上角主题切换。三选一直接选，不再进设置页。
  ///
  /// 用 `Menu` 而不是点一下循环：循环切换无法表达「当前是哪个」，
  /// 而这是个持久偏好，用户需要知道自己在哪一档。
  private var themeMenu: some View {
    Menu {
      ForEach(AppearanceStore.Mode.allCases) { mode in
        Button {
          // 直接赋值：`didSet` 负责落盘，`@Published` 负责重绘。
          // 不加动画——`overrideUserInterfaceStyle` 的切换本身就是整窗换色，
          // 再叠一层 `withAnimation` 只会让中间帧变成两套配色混在一起。
          appearance.mode = mode
        } label: {
          Label(
            mode.label,
            systemImage: appearance.mode == mode ? "checkmark" : mode.symbol
          )
        }
      }
    } label: {
      Image(systemName: appearance.mode.symbol)
        .font(.system(size: 17))
        .foregroundColor(Palette.textPrimary)
        .frame(width: 40, height: 44)
        .contentShape(Rectangle())
    }
    .accessibilityLabel("主题：\(appearance.mode.label)")
  }

  // MARK: - 统计

  private var statsBlock: some View {
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        statColumn(label: "本月阅读", value: "\(progress.monthlyDocCount)", unit: "篇")
        divider
        statColumn(label: "本周时长", value: "\(max(progress.weekSeconds / 60, 0))", unit: "分钟")
        divider
        statColumn(label: "连续天数", value: "\(progress.streakDays)", unit: "天")
      }
      .padding(.vertical, 22)

      // 30 天柱图放在同一张卡里，而不是浮在灰底上——
      // 它是这组数字的注脚，不是独立一块内容。
      MiniBars(values: progress.monthDailySeconds)
        .padding(.horizontal, 18)
        .padding(.bottom, 18)
    }
    .background(Palette.surface, in: RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous))
    .padding(.horizontal, Metric.sideMargin)
    .padding(.top, 8)
  }

  private func statColumn(label: String, value: String, unit: String) -> some View {
    VStack(spacing: 4) {
      Text(label)
        .font(.system(size: 12))
        .foregroundColor(Palette.textSecondary)
      HStack(alignment: .lastTextBaseline, spacing: 3) {
        Text(value)
          .font(.system(size: 26, weight: .semibold, design: .serif))
          .foregroundColor(Palette.textPrimary)
          .monospacedDigit()
        Text(unit)
          .font(.system(size: 12))
          .foregroundColor(Palette.textTertiary)
      }
    }
    .frame(maxWidth: .infinity)
  }

  private var divider: some View {
    Rectangle()
      .fill(Palette.hairline)
      .frame(width: Metric.hairlineWidth, height: 34)
  }

  // MARK: - 资料库

  private var libraryBlock: some View {
    VStack(spacing: 0) {
      SectionHeader(title: "资料库", caption: nil)
        .padding(.horizontal, Metric.sideMargin)
        .padding(.top, 28)
        .padding(.bottom, 12)

      VStack(spacing: 0) {
        if let server = state.server {
          infoRow(icon: "server.rack", title: "服务器", value: server.hostLabel)
          rowDivider
        }
        infoRow(icon: "books.vertical", title: "笔记本", value: "\(state.notebooks.count) 个")
        rowDivider
        Button { showSettings = true } label: {
          infoRow(icon: "gearshape", title: "设置", value: nil, showsChevron: true)
        }
        .buttonStyle(.plain)
      }
      .background(Palette.surface, in: RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous))
      .padding(.horizontal, Metric.sideMargin)
    }
  }

  // MARK: - 关于

  private var aboutBlock: some View {
    VStack(spacing: 6) {
      Text("思源阅读 · 只读客户端")
        .font(.system(size: 12))
        .foregroundColor(Palette.textTertiary)
      Text("所有内容来自你自己的思源服务器")
        .font(.system(size: 11))
        .foregroundColor(Palette.textTertiary)
    }
    .frame(maxWidth: .infinity)
    .padding(.top, 34)
  }

  // MARK: - 行

  private func infoRow(
    icon: String,
    title: String,
    value: String?,
    showsChevron: Bool = false
  ) -> some View {
    HStack(spacing: 12) {
      Image(systemName: icon)
        .font(.system(size: 14))
        .foregroundColor(Palette.textSecondary)
        .frame(width: 20)
      Text(title)
        .font(Typo.body)
        .foregroundColor(Palette.textPrimary)
      Spacer(minLength: 8)
      if let value {
        Text(value)
          .font(Typo.caption)
          .foregroundColor(Palette.textTertiary)
          .lineLimit(1)
          .truncationMode(.middle)
      }
      if showsChevron {
        Image(systemName: "chevron.right")
          .font(.system(size: 11, weight: .semibold))
          .foregroundColor(Palette.textTertiary)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 14)
    .contentShape(Rectangle())
  }

  private var rowDivider: some View {
    Rectangle()
      .fill(Palette.hairline)
      .frame(height: Metric.hairlineWidth)
      .padding(.leading, 46)
  }
}
