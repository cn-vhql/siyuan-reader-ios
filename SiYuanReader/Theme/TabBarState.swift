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
/// 隐藏它**不改任何布局**：栏是 `safeAreaInset` 的内容，`inset` 本身不动，
/// 只降不透明度，所以不会引起 safe area 变化、不会重排子树——iOS 15
/// `NavigationView` 在转场中重排就会把刚推入的页面弹回（见 `ReadingProgress`）。
///
/// ## 为什么用「一组身份」而不是「一个计数器」
///
/// 上一版是 `depth += 1 / -= 1` 加 0.35s 延迟恢复，用户报的现象是
/// **「返回书架后 tab 要过几秒才出来」**。根因就是计数漂了：
/// `onAppear` / `onDisappear` 在 iOS 15 的 `NavigationView` 上并非严格成对
/// （快速连点返回、转场被打断、页面被 `sheet` 盖住都会多一次/少一次）。
/// 只要漂高一次，集合就永远非空，栏再也不回来——用户看到的「延迟几秒」
/// 其实是「直到某次 pop 恰好把计数补回 0」。
///
/// 换成身份集合后，漂移在原理上不可能发生：同一页登记两次、注销两次都无害。
///
/// ## 为什么还留一个延迟
///
/// 因为「被盖住」和「真的离开」在 SwiftUI 里长得一样。push 扉页 → 目录时，
/// 扉页会先收到 `onDisappear`（注销），目录的 `onAppear`（登记）紧随其后。
/// 中间那一瞬集合是空的，栏会闪一下。给「恢复显示」加一个短延迟，
/// 让覆盖方的登记赶在它之前落地。
///
/// 这个延迟是**可自我取消**的：任何 `hide()` 都会取消它，而且它触发时会
/// 重新检查集合是否仍为空。所以它只会影响「真的回到了没有待隐藏页面的状态」，
/// 不会像计数器那样把状态一路带歪。
@MainActor
final class TabBarState: ObservableObject {
  static let shared = TabBarState()

  @Published private(set) var isHidden = false

  /// 当前要求隐藏栏的页面身份。
  ///
  /// 用身份而不是计数：同一页登记两次、注销两次都是无害的，
  /// 于是「onAppear/onDisappear 不成对」这个已知问题不再能污染状态。
  private var owners: Set<ObjectIdentifier> = []

  private var pendingShow: DispatchWorkItem?

  /// 略短于 push/pop 的 0.35s 转场：盖住「旧页注销 → 新页登记」的空窗，
  /// 又不至于让用户在转场结束后还要等栏。
  private static let restoreDelay: TimeInterval = 0.15

  private init() {}

  func hide(from owner: ObjectIdentifier) {
    pendingShow?.cancel()
    pendingShow = nil

    guard owners.insert(owner).inserted else { return }
    guard !isHidden else { return }
    isHidden = true
  }

  func show(from owner: ObjectIdentifier) {
    guard owners.remove(owner) != nil else { return }
    scheduleShowIfEmpty()
  }

  private func scheduleShowIfEmpty() {
    guard owners.isEmpty else { return }

    pendingShow?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.pendingShow = nil
      // 触发时再确认一次：延迟期内可能有新页面登记。
      guard self.owners.isEmpty, self.isHidden else { return }
      self.isHidden = false
    }
    pendingShow = work
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.restoreDelay, execute: work)
  }

  /// 强制恢复（例如退出登录后重建根视图）。
  func reset() {
    pendingShow?.cancel()
    pendingShow = nil
    owners.removeAll()
    if isHidden { isHidden = false }
  }

  /// 「已经回到没有待隐藏页面的位置」的确定性信号，立即恢复，不等延迟。
  ///
  /// ## 为什么需要这个
  ///
  /// 上面那套「登记/注销 + 短延迟」是靠 `onAppear` / `onDisappear` 推断出来的，
  /// 而 iOS 15 的 `NavigationView` 在被 pop 的页面上会把这些回调**推到转场之后**，
  /// 再加上延迟就叠成了用户看到的「返回书架后 tab 要过几秒才出来」。
  ///
  /// 但有一件事是**不需要推断**的：`ShelfView.route` 变回 `nil` 就意味着
  /// 导航栈已经回到根。那是 `PushDestination` 里 `NavigationLink(isActive:)` 的
  /// `set` 闭包写入的，与转场动画无关，也不依赖回调配对。
  /// 所以书架在回到根的那一刻直接调这个，把状态拍平。
  func showAllImmediately() {
    pendingShow?.cancel()
    pendingShow = nil
    owners.removeAll()
    if isHidden { isHidden = false }
  }
}

/// 给 `HidesTabBarModifier` 一个**稳定且唯一**的身份。
///
/// 不能直接用视图的 `id` 或标题：它们可能重复，也可能随内容变化。
/// 这个空 class 的实例由 `@State` 持有，生命周期与视图实例一致，
/// 取 `ObjectIdentifier` 就得到一个「跟着这个页面走」的键。
final class TabBarOwnerToken {}

extension View {
  /// 本页可见期间隐藏底部 tab bar。
  ///
  /// 用在**被 push 的页面**上：书架/我 是一级入口，不需要隐藏；
  /// 扉页、目录、正文、搜索结果都是「进去了就该专心」的页面。
  func hidesTabBar() -> some View {
    modifier(HidesTabBarModifier())
  }
}

/// 按「本页是否在屏幕上」登记/注销。
///
/// `isRegistered` 不是用来防计数漂移的（集合本身幂等），而是为了少发两次调用，
/// 并让「本页当前已登记」这件事在代码里可读。
private struct HidesTabBarModifier: ViewModifier {
  @State private var token = TabBarOwnerToken()
  @State private var isRegistered = false

  func body(content: Content) -> some View {
    content
      .onAppear { register() }
      .onDisappear { unregister() }
  }

  private func register() {
    guard !isRegistered else { return }
    isRegistered = true
    TabBarState.shared.hide(from: ObjectIdentifier(token))
  }

  private func unregister() {
    guard isRegistered else { return }
    isRegistered = false
    TabBarState.shared.show(from: ObjectIdentifier(token))
  }
}
