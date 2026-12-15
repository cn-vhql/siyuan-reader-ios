import SwiftUI
import UIKit

/// 在 iOS 15 上隐藏底部 tab bar。
///
/// iOS 16 才有 `.toolbar(.hidden, for: .tabBar)`，iOS 15 没有等价声明式 API。
/// SwiftUI 的 `TabView` 也不提供「某个 push 目标隐藏 tab」的写法，所以只能下沉到 UIKit。
///
/// 实现上刻意**不用** `UIViewControllerRepresentable` 探针：
/// 探针的 appear/disappear 与 SwiftUI 的导航转场时序不严格配对，
/// 会在「push 进下一层」和「pop 回上层」时把 `isHidden` 设成错误的残留值。
/// 改为由视图自己在 `.onAppear` / `.onDisappear` 里显式调用，配一个深度计数：
/// 只有计数归零（真正离开所有需要隐藏 tab 的页面）时才恢复，
/// 这样「扉页 → 目录 → 阅读」任意层进出都不会闪烁。
enum TabBarController {
  /// 有多少个"需要隐藏 tab"的页面当前可见
  private static var hiddenDepth = 0

  static func hide() {
    hiddenDepth += 1
    apply(hidden: true)
  }

  static func show() {
    hiddenDepth = max(hiddenDepth - 1, 0)
    guard hiddenDepth == 0 else { return }
    apply(hidden: false)
  }

  /// 强制恢复（例如 signOut 后重建根视图）
  static func reset() {
    hiddenDepth = 0
    apply(hidden: false)
  }

  private static func apply(hidden: Bool) {
    guard let tabBar = findTabBar() else { return }
    // 已经一致就不动，避免打断进行中的转场动画
    guard tabBar.isHidden != hidden else { return }

    // **推迟到下一帧，并且关掉隐式动画。**
    //
    // 改 `isHidden` 会改变 bottom safe area，`TabView` 据此重新布局整棵子树。
    // 若这件事发生在 push/pop 转场播放中的同一帧，iOS 15 的 `NavigationView`
    // 会把这次重布局当成“栈变了”，于是刚推入的页面自己弹回去。
    // 推到下一帧，导航动画已经起步、布局已定，就不会被当成栈变化。
    //
    // `performWithoutAnimation` 是因为 `isHidden` 有默认 0.25s 隐式动画，
    // 那段动画与转场叠加时会看到 tab 栏“滑”下去一半又回来。
    DispatchQueue.main.async {
      UIView.performWithoutAnimation {
        guard tabBar.isHidden != hidden else { return }
        tabBar.isHidden = hidden
      }
    }
  }

  /// 从活跃 window 的根控制器往下找 `UITabBarController`。
  ///
  /// `UIApplication.shared.keyWindow` 从 iOS 13 起废弃且在多 scene 下不可靠，
  /// 所以遍历 `connectedScenes` 找 `.foregroundActive` 的那个 window。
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
  /// 用 `.onAppear` / `.onDisappear` 而不是 representable 探针：这两个回调
  /// 由 SwiftUI 在转场前后成对调用，深度计数才能正确归零。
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
