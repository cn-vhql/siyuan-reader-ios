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
/// 可见性只是一个标志位（`TabBarState`），所以 push 之后该走就走，
/// 而且不改任何布局——不会触发那个弹回。
@MainActor
struct MainView: View {
  /// 当前 tab。两个 tab 的内容都常驻（`opacity` 切换而不是 `if`），
  /// 与系统 `TabView` 的行为对齐：切走再切回来，滚动位置和筛选状态都还在。
  @State private var selection: MainTab = .shelf

  var body: some View {
    ZStack {
      ShelfView()
        .opacity(selection == .shelf ? 1 : 0)
        .allowsHitTesting(selection == .shelf)
        .accessibilityHidden(selection != .shelf)
        // 看不见的那一页收不到 `onDisappear`，靠这个值补上「我不在台上」的事实。
        .environment(\.isTabActive, selection == .shelf)

      MeView()
        .opacity(selection == .me ? 1 : 0)
        .allowsHitTesting(selection == .me)
        .accessibilityHidden(selection != .me)
        .environment(\.isTabActive, selection == .me)
    }
    // 用 `safeAreaInset` 而不是 `overlay`：滚动的最后一行必须自动让出这 49pt，
    // 否则它会压在栏上——那正是「底部 tab 持续显示」之外的另一个原始症状。
    //
    // 栏被隐藏时**只降不透明度，不撤销这一段 inset**。撤销会让 safe area 变化、
    // 子树重排，而 iOS 15 的 `NavigationView` 在转场中重排就会弹回（见上面第 2 条）。
    // 代价是被 push 的页面底部多留 49pt 空白，而它们都是画布色的滚动页，
    // 看不出来；阅读页则整页 `ignoresSafeArea(.bottom)`，完全不受影响。
    .safeAreaInset(edge: .bottom, spacing: 0) {
      TabBarHost(selection: $selection)
    }
  }
}

/// 只管「显示/隐藏底部栏」的那一小块。
///
/// 独立成一个视图，是为了把 `TabBarState` 的订阅关在这里：
/// `hide()` 是在 push 转场的 `onAppear` 里调用的，如果 `MainView` 自己订阅它，
/// 每次开关栏都会重算 `MainView.body`；虽然现在没有任何布局变化，
/// 但让「转场中不要去动根视图」变成结构上的保证，比靠推理更可靠。
private struct TabBarHost: View {
  @Binding var selection: MainTab
  @ObservedObject private var state = TabBarState.shared

  var body: some View {
    AppTabBar(selection: $selection)
      .opacity(state.isHidden ? 0 : 1)
      .allowsHitTesting(!state.isHidden)
      .animation(.easeOut(duration: 0.2), value: state.isHidden)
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

  var body: some View {
    NavigationView {
      // 背景走 `.background()` 而不是 ZStack 兄弟节点，理由同 `ShelfView`：
      // 一个 `.ignoresSafeArea()` 的兄弟节点会把 ZStack 撑成全屏框，
      // 其余内容的安全区随之失效（大标题会被状态栏压住）。
      ScrollView {
        VStack(spacing: 0) {
          statsBlock
          libraryBlock
          aboutBlock
        }
        .padding(.bottom, 30)
      }
      .background(Palette.canvas.ignoresSafeArea())
      .navigationTitle("我")
      .navigationBarTitleDisplayMode(.large)
      .sheet(isPresented: $showSettings) {
        SettingsView().environmentObject(state)
      }
      // 同 `ShelfView`：自己也在盯统计，被 push 盖住时要把闸门关上。
      .tracksReadingProgress()
    }
    .navigationViewStyle(.stack)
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
