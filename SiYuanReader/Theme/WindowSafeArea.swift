import UIKit

/// 屏幕级的底部安全区（= 家指示条高度：竖屏 34 / 横屏 21 / 无指示条机型 0）。
///
/// **为什么读 window 而不是本页的 `safeAreaInsets.bottom`：**
/// 后者是「屏幕上所有还活着的容器叠加之后」的值——以前底部挂着系统 tab bar 时它是 83
/// （49 + 34，`UITabBarController` 给子控制器加的）；而阅读页铺满屏（
/// `ignoresSafeArea(edges: .bottom)`）时，那里的 insets 又会被归零，两头都拿不到真值。
/// window 的安全区是**屏幕级**的，与谁压在底部无关，所以它永远等于「页面底部最少该让出多少」。
///
/// 也不硬编码 34：横屏 21、Home 键机型 0，写死会在转屏后立刻错位。
enum WindowSafeArea {
  static var bottomInset: CGFloat {
    window?.safeAreaInsets.bottom ?? 0
  }

  /// 屏幕顶部的安全区（状态栏 / 刘海）：竖屏 44～59，横屏 0。
  ///
  /// 在这里它扮演的是「真值」：`TopBarArea` 的 `TopAlignProbe` 拿它和栏顶边
  /// 的全局 `minY` 相减，把内容收敛到状态栏下沿（见 `TopBar.swift`、
  /// `docs/DESIGN.md` §12.12）。
  ///
  /// 为什么需要这个真值：iOS 15 的 `NavigationView` 在 `.navigationBarHidden(true)`
  /// 且被 `ZStack` 包着做 tab 切换之后，会把子视图的 top safe area 报成 0，
  /// 搜索栏于是被顶进状态栏（冷启动正常、切 tab 后必现）。
  /// window 的安全区是**屏幕级**的，不受任何容器状态影响。
  ///
  /// **不要**再拿它去「硬补一个常量」——那需要同时把顶层 `ignoresSafeArea` 掉，
  /// 而那条忽略会顺着 `NavigationView` 的内容容器上传，把整个导航栈的导航栏
  /// 都顶到状态栏底下（§12.11 的第二个症状）。闭环对位的差额永远 ≥ 0 且不动点，
  /// 不会出现「系统已让位还再补一遍」的双倍。
  static var topInset: CGFloat {
    window?.safeAreaInsets.top ?? 0
  }

  /// 所有前台 scene 的窗口。改 `overrideUserInterfaceStyle` 时要逐个设置。
  static var windows: [UIWindow] {
    let scenes = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }
    let all = scenes.flatMap { $0.windows }
    return all.isEmpty ? (window.map { [$0] } ?? []) : all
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
}
