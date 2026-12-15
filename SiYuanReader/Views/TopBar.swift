import Combine
import SwiftUI
import UIKit

/// 自绘的顶部栏。**所有 push 出来的页面都用它，不再用系统 `UINavigationBar`。**
///
/// ## 为什么连系统导航栏一起换掉
///
/// 之前的思路是「把系统栏摆正」：先 `.ignoresSafeArea(.top)` + 硬补常量
/// （那条忽略会顺着内容容器上传，把整栈的导航栏顶进状态栏，见 §12.11），
/// 再改成「量安全区只补差额」。两次都没治好，因为问题不在我们的内容上：
///
/// `NavigationView` 的根页 `.navigationBarHidden(true)`、push 目标
/// `.navigationBarHidden(false)`，这套组合在 iOS 15 上是**导航控制器自己的 bug**——
/// `UINavigationBar` 被它摆到了 y = 0，栏里的标题和返回箭头就直接压在状态栏上。
/// 我们改不动 `UINavigationBar` 的位置：它是 nav controller 的私有子视图，
/// 能调的只有 `additionalSafeAreaInsets` 这类侧面手段，而它们又会反过来
/// 影响布局（正是前面几次连环 bug 的来源）。
///
/// 书架页的头部从一开始就是自绘的，这一层从来没有出过问题。把同一套做法
/// 推到阅读路径上，`UINavigationBar` 就彻底退出布局：位置、背景、留白全归我们，
/// 也就不存在「系统把它摆在哪」这个变量了。
///
/// ## 为什么不补状态栏高度（这里曾经错过一次）
///
/// 上一版的做法是「量页面根视图的全局 `minY`，再补 `状态栏高 - minY`」，
/// 结果**每页顶部都空出一行**。实测（iPhone 17 模拟器，状态栏 62pt）
/// 量到的是 `minY = 0`、`safeAreaInsets.top = 0`，于是差额算成 62，
/// 在系统已经让出的那 62pt 上又补了一遍。
///
/// 两个错叠在一起：
///
/// 1. **量错了对象**。测量挂在 `.background(Palette.canvas.ignoresSafeArea())`
///    那个视图上，`ignoresSafeArea` 把它撑成了全屏，它的 `minY` 恒为 0，
///    根本读不到页面内容的位置。
/// 2. **前提本身不成立**。`SwiftUI` 早就把 `NavigationView` 里的内容
///    正确摆到状态栏下方了（把差额强制改成 0 后截图验证：搜索框老老实实
///    落在状态栏下面）。系统让位是默认行为，我们不需要、也不该再补。
///
/// 结论：**顶部留白由系统安全区负责，我们一个像素都不补**。
/// `TopBarArea` 只做「铺画布色 + 可选发丝线」两件事。
struct TopBar<Trailing: View>: View {
  let title: String
  var showsBack: Bool = true
  /// 栏底是否画一条发丝线。内容与栏同色时（「我」页）关掉，
  /// 否则会在顶部割出一条没有原因的线。
  var showsHairline: Bool = true
  let trailing: () -> Trailing

  /// 显式写 init 而不用 memberwise：`@ViewBuilder` 只对属性声明生效，
  /// memberwise init 不会把尾随闭包当视图构建器处理，
  /// 调用侧写 `{ Menu { … } }` 时就会报「不能把闭包转成 View」。
  init(
    title: String,
    showsBack: Bool = true,
    showsHairline: Bool = true,
    @ViewBuilder trailing: @escaping () -> Trailing
  ) {
    self.title = title
    self.showsBack = showsBack
    self.showsHairline = showsHairline
    self.trailing = trailing
  }

  @Environment(\.dismiss) private var dismiss

  /// 栏体高度。44pt 与系统导航栏一致，转场时视觉上不会跳。
  static var barHeight: CGFloat { 44 }

  var body: some View {
    TopBarArea(showsHairline: showsHairline) {
      HStack(spacing: 8) {
        if showsBack {
          Button {
            dismiss()
          } label: {
            Image(systemName: "chevron.backward")
              .font(.system(size: 17, weight: .semibold))
              .foregroundColor(Palette.textPrimary)
              .frame(width: 40, height: Self.barHeight)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("返回")
        }
        Spacer(minLength: 0)
        trailing()
      }
      .padding(.horizontal, 6)
      .frame(height: Self.barHeight)
      // 标题居中压在整条栏上：两侧按钮宽度不等时不至于把标题挤偏。
      // `allowsHitTesting(false)` 是必须的，否则文字会吃掉左右两侧按钮的点击。
      // 标题为空时（「我」页：大标题与主题按钮同一行，由页面自己排）
      // 整条栏仍保留 44pt：压成 0 会把右侧按钮一起挤掉。
      .overlay {
        Text(title)
          .font(.system(size: 17, weight: .semibold))
          .foregroundColor(Palette.textPrimary)
          .lineLimit(1)
          .truncationMode(.middle)
          .padding(.horizontal, 72)
          .opacity(title.isEmpty ? 0 : 1)
          .allowsHitTesting(false)
      }
    }
  }
}

/// 顶部区域容器：铺画布色，可选一条栏底发丝线。
///
/// 拆出这一层是为了书架页：它的顶行是搜索框而不是标题栏，
/// 但需要的「铺底色 + 发丝线」与 `TopBar` 完全一样。
///
/// **自己不预设任何顶部留白**（系统给多少就用多少），但会**量一次**：
/// 把栏的实际顶边与 `WindowSafeArea.topInset`（屏幕级的真值）对齐。
///
/// 为什么不再盲目相信系统给的安全区：iPhone 17 / iOS 27 模拟器上系统会把
/// 内容让到状态栏下面（62pt），什么都不用补；但真机上（怀疑 iOS 15 的
/// `NavigationView`）会把子页的 top safe area 报成 0，于是上一版把补差删掉之后
/// 标题栏又顶进了状态栏。两种行为都是真实存在的，所以改成「闭环对位」：
///
/// - 系统已让位 → 差额为 0 → 一像素都不补（和上一版等价）；
/// - 系统没让位 → 差额 = 状态栏高 → 补到正好压在状态栏下面。
///
/// 公式里减掉已经补上的 `topPad`，所以它是个不动点而不是正反馈：
/// 补完之后再量，`minY` 已经等于目标值，差额归零，不会越补越多。
/// 下限夹在 0（绝不把内容往回拉），上限夹在状态栏高。
struct TopBarArea<Content: View>: View {
  let showsHairline: Bool
  let content: () -> Content

  @State private var topPad: CGFloat = 0

  init(showsHairline: Bool = false, @ViewBuilder content: @escaping () -> Content) {
    self.showsHairline = showsHairline
    self.content = content
  }

  var body: some View {
    content()
      .background(Palette.canvas)
      .overlay(alignment: .bottom) {
        // 与系统栏同样的发丝线：阅读页的纸是纯白/纯黑，和 canvas 不同色，
        // 没有这条线会在顶部出现一条生硬色块。书架不需要——顶行是搜索框，
        // 本来就和内容同色，画线反而割出一条莫名的分割。
        if showsHairline {
          Rectangle()
            .fill(Palette.hairline)
            .frame(height: Metric.hairlineWidth)
        }
      }
      // 量的是「不带 padding 的那一层」，所以 `minY` 永远是「系统让出的位置 + topPad」。
      .background(TopAlignProbe(topPad: $topPad))
      .padding(.top, topPad)
  }
}

/// `TopBarArea` 的对位探针：读栏顶边的全局 `minY`，把 `topPad` 收敛到
/// 「内容顶边 = 屏幕顶部安全区下沿」。
private struct TopAlignProbe: View {
  @Binding var topPad: CGFloat
  @State private var lastMinY: CGFloat?

  var body: some View {
    GeometryReader { geo in
      Color.clear
        .onAppear { sync(geo.frame(in: .global).minY) }
        .onChange(of: geo.frame(in: .global).minY) { newMinY in sync(newMinY) }
    }
    // 状态栏高度会变（来电横幅、录屏指示条、转屏）。
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.didChangeStatusBarFrameNotification)) { _ in
      if let minY = lastMinY { sync(minY) }
    }
    .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
      // 转屏后布局还没落定，晚一拍再量。
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
        if let minY = lastMinY { sync(minY) }
      }
    }
  }

  private func sync(_ minY: CGFloat) {
    lastMinY = minY
    let target = WindowSafeArea.topInset
    guard target > 0 else { return }
    let needed = topPad + (target - minY)
    let clamped = Swift.min(Swift.max(needed, 0), target)
    if abs(clamped - topPad) > 0.5 { topPad = clamped }
  }
}

extension TopBar where Trailing == EmptyView {
  init(title: String, showsBack: Bool = true, showsHairline: Bool = true) {
    self.init(
      title: title,
      showsBack: showsBack,
      showsHairline: showsHairline
    ) { EmptyView() }
  }
}

// MARK: - 侧滑返回

/// 隐藏系统导航栏之后，把「左侧边缘侧滑返回」重新接上。
///
/// 不走 `interactivePopGestureRecognizer` 的 delegate 替换：iOS 26/27 的
/// SwiftUI `NavigationView`（`StyleContextSplitViewNavigationController`）上，
/// 实测 delegate 换成自己、`isEnabled` 保持 `true`，手势照样不会触发。
///
/// 所以：关掉系统那个手势（避免它和我们的手势双弹），自己在导航控制器视图上
/// 挂一个 `UIScreenEdgePanGestureRecognizer`，识别成功后 `popViewController(animated:)`。
/// 每个导航控制器只挂一个（协调器用 associated object 挂在 nav 上）。
struct SwipeBackEnabler: UIViewRepresentable {
  func makeUIView(context: Context) -> UIView {
    GestureHost()
  }

  func updateUIView(_ uiView: UIView, context: Context) {}

  /// 一个零尺寸的探针视图。它唯一的作用是**在挂上窗口后**沿着响应链
  /// 找到自己所在的 `UINavigationController`，把侧滑手势接上。
  private final class GestureHost: UIView {
    override func didMoveToWindow() {
      super.didMoveToWindow()
      guard window != nil else { return }
      // 延迟一拍：`didMoveToWindow` 里 responder 链可能还没接上
      // （`UIViewRepresentable` 的视图还没走到最终父级）。
      DispatchQueue.main.async { [weak self] in self?.install() }
    }

    private func install() {
      guard let nav = findNavigationController() else { return }
      swipeBackCoordinator(for: nav).install(on: nav)
    }

    private func findNavigationController() -> UINavigationController? {
      var responder: UIResponder? = self
      while let current = responder {
        if let nav = current as? UINavigationController { return nav }
        // SwiftUI 把内容包在别的控制器里时，继续沿 `next` 往上找。
        if let controller = current as? UIViewController {
          if let nav = controller.navigationController { return nav }
        }
        responder = current.next
      }
      return nil
    }
  }
}

/// 每个 `UINavigationController` 一个：持有侧滑手势并执行 pop。
private var swipeBackCoordinatorKey: UInt8 = 0

private func swipeBackCoordinator(for nav: UINavigationController) -> SwipeBackCoordinator {
  if let existing = objc_getAssociatedObject(nav, &swipeBackCoordinatorKey) as? SwipeBackCoordinator {
    return existing
  }
  let coordinator = SwipeBackCoordinator()
  objc_setAssociatedObject(nav, &swipeBackCoordinatorKey, coordinator, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
  return coordinator
}

private final class SwipeBackCoordinator: NSObject, UIGestureRecognizerDelegate {
  private weak var nav: UINavigationController?
  private weak var edgePan: UIScreenEdgePanGestureRecognizer?

  func install(on nav: UINavigationController) {
    self.nav = nav
    // 系统手势在隐藏导航栏的 SwiftUI 导航栈里不可靠，关掉以免双弹。
    nav.interactivePopGestureRecognizer?.isEnabled = false
    guard edgePan == nil else { return }

    let pan = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
    pan.edges = .left
    pan.maximumNumberOfTouches = 1
    pan.delegate = self
    nav.view.addGestureRecognizer(pan)
    edgePan = pan
  }

  @objc private func handlePan(_ gesture: UIScreenEdgePanGestureRecognizer) {
    guard let nav else { return }
    guard gesture.state == .ended else { return }
    guard nav.viewControllers.count > 1 else { return }
    let translation = gesture.translation(in: nav.view).x
    let velocity = gesture.velocity(in: nav.view).x
    // 拖动足够远或有足够的左滑速度就返回。失败（几乎没动）就忽略。
    guard translation > 60 || velocity > 500 else { return }
    nav.popViewController(animated: true)
  }

  func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    (nav?.viewControllers.count ?? 0) > 1
  }
}

extension View {
  /// 让这一页（以及它所在的导航栈）在隐藏系统栏后仍能侧滑返回。
  func enablesSwipeBack() -> some View {
    background(SwipeBackEnabler().frame(width: 0, height: 0))
  }
}
