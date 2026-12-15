import SwiftUI
import UIKit

/// 在 iOS 15 上隐藏底部 tab bar。
/// iOS 16 才有 `.toolbar(.hidden, for: .tabBar)`，iOS 15 没有等价声明式 API。
/// SwiftUI 的 `TabView` 也不提供「某个 push 目标隐藏 tab」的写法，所以只能下沉到 UIKit。
///
/// 实现上刻意**不用** `UIViewControllerRepresentable` 探针：
/// 探针的 appear/disappear 与 SwiftUI 的导航转场时序不严格配对，
/// 会在「push 进下一层」和「pop 回上层」时把 `isHidden` 设成错误的残留值。
/// 改为由视图自己在 `.onAppear` / `.onDisappear` 里显式调用，配一个深度计数：
/// 只有计数归零（真正离开所有需要隐藏 tab 的页面）时才恢复，
/// 这样「扉页 → 目录 → 阅读」任意层进出都不会闪烁。
///
/// **隐藏方式：用 `transform` 移出屏幕，不用 `isHidden`。**
/// 改 `isHidden` 会让 tab bar 从布局里消失，bottom safe area 随之变化，
/// `TabView` 必须重排整棵子树；iOS 15 的 `NavigationView` 在 push 转场中遇到这次
/// 重排，会把刚推入的页面当成“栈变了”而自动弹回（「扉页点开始阅读，闪一下又退回」）。
/// `transform` 不参与布局求解，safe area 保持不变，也就不会触发重排。
/// 各页面的背景都 `ignoresSafeArea` 到底，原位空出的区域露出的是页面自己的画布。
enum TabBarController {
  /// 有多少个"需要隐藏 tab"的页面当前可见
  private static var hiddenDepth = 0
  /// 待执行的「恢复显示」任务；在它跑之前又调用 `hide()` 就取消，
  /// 避免「详情 → 阅读」这种「旧页 onDisappear 先于新页 onAppear」的瞬间
  /// 把 tab bar 放回来又藏起来（闪一下）。
  private static var pendingShow: DispatchWorkItem?

  /// 转场时长：pop 转场期间先不把 tab bar 放回来，等转场结束再恢复。
  private static let restoreDelay: TimeInterval = 0.35

  static func hide() {
    hiddenDepth += 1
    pendingShow?.cancel()
    pendingShow = nil
    apply(hidden: true)
  }

  static func show() {
    hiddenDepth = max(hiddenDepth - 1, 0)
    guard hiddenDepth == 0 else { return }

    pendingShow?.cancel()
    let work = DispatchWorkItem {
      pendingShow = nil
      guard hiddenDepth == 0 else { return }
      apply(hidden: false)
    }
    pendingShow = work
    DispatchQueue.main.asyncAfter(deadline: .now() + restoreDelay, execute: work)
  }

  /// 强制恢复（例如 signOut 后重建根视图）
  static func reset() {
    hiddenDepth = 0
    pendingShow?.cancel()
    pendingShow = nil
    apply(hidden: false)
  }

  private static func apply(hidden: Bool) {
    // 推迟到下一帧，避开当前这一帧的转场起始。
    //
    // **不能把 `isUserInteractionEnabled` 当作「已经一致就不动」的判据。**
    // 曾经写成 `guard tabBar.isUserInteractionEnabled != hidden else { return }`，
    // 后果是：切 tab / `BarAppearance` 重建 / `TabView` 换实例之后，拿到的
    // 是一个全新的、transform 为 identity 但交互也是 true 的 tab bar，
    // 此时 `hidden == true` 与 `isUserInteractionEnabled == true` 一比就相等，
    // 直接 return——tab bar 再也不会被藏起来（「阅读页底部还顶着 tab」就是这个）。
    // 改为幂等写入：每次都照着目标状态写一遍，不依赖上一次的残留。
    DispatchQueue.main.async {
      guard let tabBar = findTabBar() else { return }
      UIView.performWithoutAnimation {
        let height = tabBar.bounds.height > 0 ? tabBar.bounds.height : tabBar.frame.height
        // 布局完成前高度可能是 0：给一个兜底值（标准 tab bar 高度 49pt）
        let offset = height > 0 ? height : 49
        tabBar.transform = hidden
          ? CGAffineTransform(translationX: 0, y: offset)
          : .identity
        tabBar.isUserInteractionEnabled = !hidden
      }
    }
  }

  /// 当前 window 的底部安全区 = **家指示条高度**（iPhone 竖屏 34 / 横屏 21 / 无指示条机型 0）。
  ///
  /// 注意它与「本页 `safeAreaInsets.bottom`」的区别：后者包含 tab bar（竖屏 83pt），
  /// 因为 tab bar 是 `UITabBarController` 给子控制器加的 inset。而 **window 的安全区是屏幕级的**，
  /// 与 tab bar 无关——所以这个值正是「隐藏了 tab 之后，页面底部还该让出多少」。
  ///
  /// 不用 `GeometryReader` 的 `safeAreaInsets`：阅读页的容器是 `ignoresSafeArea(.bottom)` 的，
  /// 那里的 insets 会被归零，拿不到真实值。
  static var windowBottomInset: CGFloat {
    window?.safeAreaInsets.bottom ?? 0
  }

  /// 当前 key window（多 scene 下不用已废弃的 `keyWindow`）。
  private static var window: UIWindow? {
    let scenes = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }

    for scene in scenes {
      for candidate in scene.windows where candidate.isKeyWindow {
        return candidate
      }
    }
    // 兜底：没有 key window 时取第一个
    for scene in scenes {
      if let first = scene.windows.first { return first }
    }
    return nil
  }

  /// 从活跃 window 的根控制器往下找 `UITabBarController`。
  ///
  /// `UIApplication.shared.keyWindow` 从 iOS 13 起废弃且在多 scene 下不可靠，
  /// 所以遍历 `connectedScenes` 找前台的那个 window。
  private static func findTabBar() -> UITabBar? {
    let scenes = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }

    for scene in scenes {
      for window in scene.windows where window.isKeyWindow {
        if let tab = search(window.rootViewController) { return tab }
      }
    }
    // 兜底：没有 key window 时扫所有 window
    for scene in scenes {
      for window in scene.windows {
        if let tab = search(window.rootViewController) { return tab }
      }
    }
    return nil
  }

  private static func search(_ controller: UIViewController?) -> UITabBar? {
    guard let controller else { return nil }
    if let tab = controller as? UITabBarController { return tab.tabBar }
    for child in controller.children {
      if let hit = search(child) { return hit }
    }
    if let presented = controller.presentedViewController {
      return search(presented)
    }
    return nil
  }
}

extension View {
  /// 本页可见期间隐藏底部 tab bar。
  ///
  /// **为什么不用 iOS 16 的 `.toolbar(.hidden, for: .tabBar)`：**
  /// 它会让 tab bar 真正从布局里退场，bottom safe area 随之变化，
  /// `TabView` 必须重排整棵子树。iOS 15 的 `NavigationView` 在 push 转场中
  /// 遇到这次重排，会把刚推入的页面当成“栈变了”而自动弹回
  /// （这就是提交 `2885730` 正在修的那个 bug）。本项目用的是 `NavigationView + .stack`，
  /// 不是 `NavigationStack`，那个修饰符在这种宿主上本来也不保证生效。
  /// 所以统一走 UIKit 的 `transform` 方案：它不参与布局求解，
  /// safe area 不变，也就不会再触发一次弹回。
  func hidesTabBar() -> some View {
    modifier(HidesTabBarModifier())
  }
}

private struct HidesTabBarModifier: ViewModifier {
  @State private var isActive = false

  func body(content: Content) -> some View {
    content
      .onAppear {
        guard !isActive else { return }
        isActive = true
        TabBarController.hide()
      }
      .onDisappear {
        guard isActive else { return }
        isActive = false
        TabBarController.show()
      }
  }
}
