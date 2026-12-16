import SwiftUI

/// 一级入口只有两个：书架 / 我。
///
/// 搜索不占 tab——书架顶部就有搜索框（参考图也是这个结构）。
/// 少一个 tab 的价值：每格从 130pt 变成 195pt，图标和文字都更从容，
/// 而搜索这种「一天用一次」的功能不值得占掉常驻的六分之一屏宽。
enum MainTab: Hashable {
  case shelf
  case me
}

/// 自绘的底部 tab bar。
///
/// ## 为什么不用系统 `TabView`
///
/// 系统 tab bar 在两件事上都不受控，而这个 App 两件都要：
///
/// 1. **滚动时变成半透明**。iOS 16+ 默认玻璃/半透明，内容从底下穿过去；
///    `UITabBarAppearance` + `.toolbarBackground(…)` 两套 API 各有各的不生效场景
///    （外观代理管不到新建实例，`toolbarBackground` 在 `TabView` 上偶发被忽略）。
/// 2. **push 之后不消失**。系统 tab bar 挂在 `UITabBarController` 上，
///    是所有 tab 内容的**兄弟**而不是子节点，push 只换掉子节点，栏还在原地。
///    要么靠 `hidesBottomBarWhenPushed` / `.toolbar(.hidden, for: .tabBar)`
///    （两者都要让栏真正退出布局 → safe area 变化 → iOS 15 的 `NavigationView`
///    在转场中重排子树就会弹回，见 `ReadingProgress` 的注释），
///    要么靠 `transform` 移出屏幕（绕开重排，但一旦 tab bar 被系统重建，
///    写入就丢失——这正是上一版反复失效的原因）。
///
/// 自绘之后这两个问题一起消失：栏是这个视图里的一层，**颜色我们自己填**，
/// 而它挂在 `NavStackHost` 的根页上（`MainView` 的 `overlay`），
/// 可见性只看 `router.isAtRoot`——栈一变深它就该退场。
///
/// ## 布局契约
///
/// 只画到安全区上沿，**家指示条那一段由背景色铺满**（`.ignoresSafeArea(edges: .bottom)`）。
/// 调用方（`MainView`）用 `.overlay(alignment: .bottom)` 挂它——栏**不参与布局**
/// （理由见 `MainView` 里那段注释与 §12.11），所以让位要由两个一级页各自补
/// `Metric.tabBarHeight`；被 push 的页面不需要留白。
struct AppTabBar: View {
  @Binding var selection: MainTab

  var body: some View {
    HStack(spacing: 0) {
      item(.shelf, title: "书架", systemImage: "books.vertical.fill")
      item(.me, title: "我", systemImage: "person.crop.circle")
    }
    .frame(height: Metric.tabBarHeight)
    .background(
      // 关键：背景自己忽略底部安全区，否则家指示条那 34pt 会露出下面的内容，
      // 看起来就是「栏下面还有一条缝」。
      Palette.tabBar.ignoresSafeArea(edges: .bottom)
    )
    .overlay(alignment: .top) {
      // 系统 tab bar 的那根发丝线是自己画的；自绘就自己补一根。
      // 没有它，浅色下 #FAFAFA 的栏和 #F3F4F6 的画布几乎糊成一片。
      Rectangle()
        .fill(Palette.hairline)
        .frame(height: Metric.hairlineWidth)
    }
  }

  /// 单格。
  ///
  /// 用 `Button` 而不是 `onTapGesture`：按钮自带按下态与无障碍角色
  /// （读屏会念「按钮」并可双击），而手势什么都没有。
  private func item(_ tab: MainTab, title: String, systemImage: String) -> some View {
    let isSelected = selection == tab
    return Button {
      guard selection != tab else { return }
      selection = tab
    } label: {
      VStack(spacing: 3) {
        Image(systemName: systemImage)
          .font(.system(size: 21, weight: .regular))
        Text(title)
          .font(Typo.tabLabel)
      }
      // 只有「蓝给激活项」这一处彩色，其余全灰阶——沿用 Palette 的第三条规则。
      .foregroundColor(isSelected ? Palette.accent : Palette.textSecondary)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
  }
}
