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
/// ## `pageTop`：为什么不是读 `safeAreaInsets`
///
/// `TopBar` 需要知道「页面顶边实际落在屏幕的哪个 y」才能补出状态栏那一段。
/// 不用 `geo.safeAreaInsets.top`：那个值有「已经扣掉多少」的语义，
/// 页面被容器内缩时它是 0、没被内缩时是 44，而两种情况内容都**已经在正确位置**，
/// 相减会把正常情况也补一遍（双倍留白）。
///
/// 改用几何不变量：根视图的 `frame(in: .global).minY`。
/// - 页面被摆在状态栏下面 → minY = 44 → 差额 0；
/// - 页面被摆在 y = 0（iOS 15 那个 bug）→ minY = 0 → 差额 = 状态栏高度。
///
/// 这个量稳定：给 `TopBar` 加 padding 只移动子视图，不会移动根视图的 frame，
/// 所以不存在「补了之后又欠」的来回震荡。
struct TopBar<Trailing: View>: View {
  let title: String
  /// 页面根视图的实际顶边位置（全局坐标）。见类型注释。
  let pageTop: CGFloat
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
    pageTop: CGFloat,
    showsBack: Bool = true,
    showsHairline: Bool = true,
    @ViewBuilder trailing: @escaping () -> Trailing
  ) {
    self.title = title
    self.pageTop = pageTop
    self.showsBack = showsBack
    self.showsHairline = showsHairline
    self.trailing = trailing
  }

  @Environment(\.dismiss) private var dismiss

  /// 栏体高度。44pt 与系统导航栏一致，转场时视觉上不会跳。
  private static var barHeight: CGFloat { 44 }

  var body: some View {
    TopBarArea(pageTop: pageTop, showsHairline: showsHairline) {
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
      // 标题为空时（「我」页：大标题在内容里随滚动走，顶栏只放主题按钮）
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

/// 顶部安全区容器：**把页面内容摆到状态栏下面**，并铺上画布色。
///
/// 拆出这一层是为了书架页：它的顶行是搜索框而不是标题栏，
/// 但需要的「补顶边 + 铺底色」与 `TopBar` 完全一样。
/// 两处共用同一个 `topDeficit` 算法，就不可能出现「这页对了那页错」。
struct TopBarArea<Content: View>: View {
  let pageTop: CGFloat
  let showsHairline: Bool
  let content: () -> Content

  init(pageTop: CGFloat, showsHairline: Bool = false, @ViewBuilder content: @escaping () -> Content) {
    self.pageTop = pageTop
    self.showsHairline = showsHairline
    self.content = content
  }

  /// 需要补出来的状态栏高度。`max(0, …)` 保证只补不叠；
  /// `max(pageTop, 0)` 把转场中可能出现的负值（页面还在屏幕外）当 0 处理，
  /// 否则推动画期间栏高会抖动一下。
  private var topDeficit: CGFloat {
    let settled = max(pageTop, 0)
    return max(0, WindowSafeArea.topInset - settled)
  }

  var body: some View {
    content()
      .padding(.top, topDeficit)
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
  }
}

extension TopBar where Trailing == EmptyView {
  init(title: String, pageTop: CGFloat, showsBack: Bool = true, showsHairline: Bool = true) {
    self.init(
      title: title,
      pageTop: pageTop,
      showsBack: showsBack,
      showsHairline: showsHairline
    ) { EmptyView() }
  }
}
// MARK: - 顶边测量

private struct PageTopKey: PreferenceKey {
  static var defaultValue: CGFloat = 0
  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
    value = nextValue()
  }
}

extension View {
  /// 报告本视图顶边的全局 y。给 `TopBar` 的 `pageTop` 用。
  ///
  /// 挂在 `background` 上：不参与布局，也不会改变被测量视图的 frame
  /// （否则就是「测量影响被测量对象」的自指）。
  func measurePageTop(_ onChange: @escaping (CGFloat) -> Void) -> some View {
    background(
      GeometryReader { geo in
        Color.clear.preference(key: PageTopKey.self, value: geo.frame(in: .global).minY)
      }
    )
    .onPreferenceChange(PageTopKey.self) { value in
      onChange(value)
    }
  }
}

// MARK: - 侧滑返回

/// 隐藏系统导航栏之后，把「侧滑返回」重新接上。
///
/// `UINavigationController` 的 `interactivePopGestureRecognizer` 在导航栏隐藏时
/// 行为不可靠（iOS 15 实测两种都有：有时被关掉，有时留着 enabled 但在根页也会 begin，
/// 把导航栈拖成半开、界面卡死）。两者都不能接受：前者丢掉唯一的返回手势，
/// 后者是一个真 bug。
///
/// 所以这里**总是**接管：替换 delegate 并给一个 `count > 1` 的守卫。
/// 这是隐藏导航栏场景下被反复使用的标准做法。
struct SwipeBackEnabler: UIViewRepresentable {
  func makeUIView(context: Context) -> UIView {
    GestureHost()
  }

  func updateUIView(_ uiView: UIView, context: Context) {}

  /// 一个零尺寸的探针视图。它唯一的作用是**在挂上窗口后**沿着响应链
  /// 找到自己所在的 `UINavigationController`。
  ///
  /// 不用 `UIViewControllerRepresentable` + `viewDidAppear`：`UIView` 的
  /// `didMoveToWindow` 时机一样晚（那时导航栈已经建好），但少一层控制器包装——
  /// 多塞一个 `UIViewController` 进不归我们管的层级，在 iOS 15 的
  /// `NavigationView` 里是不必要且不可控的（它也会被参与导航栈查询）。
  private final class GestureHost: UIView {
    private let proxy = PopGestureProxy()

    override func didMoveToWindow() {
      super.didMoveToWindow()
      guard window != nil else { return }
      // 延迟一拍：`didMoveToWindow` 里 responder 链可能还没接上
      // （`UIViewRepresentable` 的视图还没走到最终父级）。
      DispatchQueue.main.async { [weak self] in self?.install() }
    }

    private func install() {
      guard let nav = findNavigationController() else { return }
      guard let gesture = nav.interactivePopGestureRecognizer else { return }
      // **总是接管**，且只装上一次（`gesture.delegate === proxy` 就说明已经装过）。
      //
      // 为什么不写成「只在 `!gesture.isEnabled` 时才接管」：iOS 15 在导航栏被隐藏时
      // 有时把手势留着 enabled、但系统那个 delegate 在不该 begin 的时候 begin
      // （在根页侧滑把导航栈拖成半开、界面卡死）。判断条件不能只看 enabled——
      // 必须自己接管并给一个 `count > 1` 的守卫。
      if gesture.delegate === proxy { return }
      proxy.nav = nav
      gesture.delegate = proxy
      gesture.isEnabled = true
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

private final class PopGestureProxy: NSObject, UIGestureRecognizerDelegate {
  weak var nav: UINavigationController?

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
