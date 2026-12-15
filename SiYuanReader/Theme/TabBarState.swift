import SwiftUI

/// 底部 tab bar 的可见性。
///
/// ## 为什么是「一个标志位」而不是「改系统 tab bar」
///
/// 之前两版都试图让**系统的** tab bar 让步：
/// 先设 `UITabBarAppearance`，再用 `transform` 把它移出屏幕。
/// 两条路都有同一个致命弱点——tab bar 归 `UITabBarController` 所有，
/// 是 tab 内容的**兄弟**，只要系统重建了那个实例（切 tab、`TabView` 换实例、
/// 外观代理刷新），我们写进去的状态就丢了，于是「阅读页底部还顶着 tab」时有时无。
///
/// 现在栏是自己画的（见 `AppTabBar`），可见性也就只是一个 `@Published`。
/// 隐藏它**不改任何布局**：栏是 `overlay`，不在 `NavigationView` 的布局里，
/// 所以不会引起 safe area 变化、不会重排子树——iOS 15 `NavigationView`
/// 在转场中重排就会把刚推入的页面弹回（见 `ReadingProgress` 的注释）。
/// 唯一变化的是那一层的不透明度。
///
/// ## 计数而不是布尔
///
/// 路径可以是「扉页 → 目录 → 正文」多层嵌套，每层都要求隐藏。
/// 只用 `isHidden = true/false` 会在 pop 中间层时被错误的层提前放出来。
@MainActor
final class TabBarState: ObservableObject {
  static let shared = TabBarState()

  @Published private(set) var isHidden = false

  /// 当前有几个「需要隐藏 tab bar」的页面在屏幕上
  private var depth = 0

  /// 待执行的「恢复显示」任务。pop 转场期间先不把栏放回来，
  /// 等转场结束再恢复；这期间如果又 `hide()`，就取消它。
  ///
  /// 没有这个延迟，「详情 → 阅读」这种「旧页 onDisappear 先于新页 onAppear」
  /// 的瞬间会把栏放回来又藏起来（闪一下）。
  private var pendingShow: DispatchWorkItem?

  /// 与 push/pop 转场时长对齐（约 0.35s）。
  private static let restoreDelay: TimeInterval = 0.35

  private init() {}

  func hide() {
    depth += 1
    pendingShow?.cancel()
    pendingShow = nil
    if !isHidden { isHidden = true }
  }

  func show() {
    depth = max(depth - 1, 0)
    guard depth == 0 else { return }

    pendingShow?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.pendingShow = nil
      guard self.depth == 0 else { return }
      self.isHidden = false
    }
    pendingShow = work
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.restoreDelay, execute: work)
  }

  /// 强制恢复（例如退出登录后重建根视图）。
  func reset() {
    depth = 0
    pendingShow?.cancel()
    pendingShow = nil
    isHidden = false
  }
}

extension View {
  /// 本页可见期间隐藏底部 tab bar。
  ///
  /// 用在**被 push 的页面**上：书架/我 是一级入口，不需要隐藏；
  /// 扉页、目录、正文、搜索结果都是「进去了就该专心」的页面。
  func hidesTabBar() -> some View {
    modifier(HidesTabBarModifier())
  }
}

/// 按「本页是否在屏幕上」增减计数。
///
/// 用 `@State` 记住本页当前是否已登记：`onAppear` / `onDisappear` 在转场、
/// sheet 覆盖等场景下并非严格成对，直接 `+= 1` / `-= 1` 会让计数漂移——
/// 漂高了栏永远不回来，漂低了栏永远藏不住。
private struct HidesTabBarModifier: ViewModifier {
  @State private var isActive = false

  func body(content: Content) -> some View {
    content
      .onAppear {
        guard !isActive else { return }
        isActive = true
        TabBarState.shared.hide()
      }
      .onDisappear {
        guard isActive else { return }
        isActive = false
        TabBarState.shared.show()
      }
  }
}
