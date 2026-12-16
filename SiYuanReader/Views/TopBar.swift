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
/// ## 顶部留白：现在由我们自己负责（第四次修正，2026-12-16）
///
/// 历史上的三次尝试都在这条注释里留下了痕迹，一句话是：**不要相信页面自报的 top safe area**。
///
/// 1. `.ignoresSafeArea(.top)` + 硬补常量：那条忽略会顺着内容容器上传，
///    把整栈的导航栏顶进状态栏（§12.11）。
/// 2. 量页面根的全局 `minY` 再补差额：量错了对象（挂在 `ignoresSafeArea` 的
///    背景上，`minY` 恒为 0），于是每页顶部多空一行。
/// 3. 闭环探针（`TopAlignProbe` + `TopMinYPreferenceKey`）：技术上对，但
///    `onPreferenceChange` 里写 `@State` 在 iOS 15 会被静默丢弃，补差永远是 0。
///
/// 而真机（iOS 15.7）上真正的问题更靠底下：`MainView` 的 `ZStack` 里同时
/// 挂着两个 `NavigationView`（书架 / 我），iOS 15 的导航容器会把子页的
/// top safe area 报成 **0**，且随 tab 切换变化——冷启动对，点一次「我」
/// 再回书架就钻进状态栏。只要留白还依赖这个值，就必然时对时错。
///
/// 所以现在的契约是确定性的：
///
/// - 每一页的根内容都调 `.ignoresTopSafeAreaForTopBar()`，内容从 y = 0 开始布局；
/// - `TopBarArea` 自己补 `WindowSafeArea.topInset`（屏幕级真值，不受容器状态影响）；
/// - 只有状态栏高度真的变了（横幅 / 热点条 / 转屏）才重读一次。
///
/// 上面第 1 条那个副作用现在前提已变：每页都 `.navigationBarHidden(true)` + 自绘栏，
/// 系统导航栏根本不在布局里；而忽略加在页面根内容上，影响范围也只有这一页。
struct TopBar<Trailing: View>: View {
  let title: String
  var showsBack: Bool = true
  /// 栏底是否画一条发丝线。内容与栏同色时（「我」页）关掉，
  /// 否则会在顶部割出一条没有原因的线。
  var showsHairline: Bool = true
  /// 返回动作。
  ///
  /// 自绘导航栈之后 `@Environment(\.dismiss)` 不再有效——它只认 sheet / `NavigationView`
  /// 的展示上下文，而我们的页面是 `ZStack` 里的一层。所以返回必须显式给：
  /// 栈内的页传 `{ router.pop() }`，不传就退回 `dismiss`（sheet 里的用法仍然成立）。
  var onBack: (() -> Void)?
  let trailing: () -> Trailing

  /// 显式写 init 而不用 memberwise：`@ViewBuilder` 只对属性声明生效，
  /// memberwise init 不会把尾随闭包当视图构建器处理，
  /// 调用侧写 `{ Menu { … } }` 时就会报「不能把闭包转成 View」。
  init(
    title: String,
    showsBack: Bool = true,
    showsHairline: Bool = true,
    onBack: (() -> Void)? = nil,
    @ViewBuilder trailing: @escaping () -> Trailing
  ) {
    self.title = title
    self.showsBack = showsBack
    self.showsHairline = showsHairline
    self.onBack = onBack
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
            // 栈内页给的是 `router.pop()`；sheet 里不传，退回 `dismiss`。
            if let onBack {
              onBack()
            } else {
              dismiss()
            }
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

/// 顶部区域容器：铺画布色 + 可选一条发丝线 + **自己补状态栏高度**。
///
/// 拆出这一层是为了书架页：它的顶行是搜索框而不是标题栏，
/// 但需要的「铺底色 + 发丝线 + 顶部让位」与 `TopBar` 完全一样。
///
/// ## 留白改由自己负责（第四次修正，2026-12-16）
///
/// 前三版的思路都是「相信系统，只补它算错的那部分」。真机（iOS 15.7）上
/// 反复失败，而失败点已定位清楚：`MainView` 的 `ZStack` 里同时候着两个
/// `NavigationView`（书架 / 我），iOS 15 的导航容器在这时会**把子页的
/// top safe area 报成 0**，而且这个值会随 tab 切换变化——冷启动对、切回来错。
///
/// 于是不再读页面自报的安全区，也不再靠「量 minY → 回写 @State」的闭环探针：
/// 那个探针的写回发生在 `onPreferenceChange`（视图更新期间），iOS 15 会
/// 静默丢弃这次状态更新，所以补差永远是 0——这正是「切 tab 后钻进状态栏」
/// 一直治不好的原因。
///
/// 现在的契约是**确定性**的：
///
/// - 每一个用它的页面根内容都有 `.ignoresTopSafeAreaForTopBar()`，
///   所以内容一律从 y = 0 开始布局（不问系统给了多少）；
/// - `TopBarArea` 自己补 `WindowSafeArea.topInset`
///   （屏幕级真值，不受任何容器状态影响）；
/// - 只有状态栏高度**真的变了**（来电横幅、热点条、转屏）才重新读一次。
///
/// 于是不存在「系统让了我们又补一遍」的双倍空白，也不存在「系统没让、我们也没补」。
struct TopBarArea<Content: View>: View {
  let showsHairline: Bool
  let content: () -> Content

  /// 初值直接取屏幕真值：冷启动第一帧就是对的，不会先闪一下再补。
  @State private var topPad: CGFloat = WindowSafeArea.topInset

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
      .padding(.top, topPad)
      // 状态栏高度会变（来电横幅、录屏/热点指示条、转屏）。只在**真的变了**时写，
      // 避免无意义的 body 重算（写 `@State` 本身会触发一轮）。
      .onReceive(NotificationCenter.default.publisher(for: UIApplication.didChangeStatusBarFrameNotification)) { _ in
        refreshTopPad()
      }
      .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
        // 转屏时安全区要等布局落定才有新值，晚一拍再读。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { refreshTopPad() }
      }
      .onAppear { refreshTopPad() }
  }

  private func refreshTopPad() {
    let target = WindowSafeArea.topInset
    if abs(target - topPad) > 0.5 { topPad = target }
  }
}

extension TopBar where Trailing == EmptyView {
  init(
    title: String,
    showsBack: Bool = true,
    showsHairline: Bool = true,
    onBack: (() -> Void)? = nil
  ) {
    self.init(
      title: title,
      showsBack: showsBack,
      showsHairline: showsHairline,
      onBack: onBack
    ) { EmptyView() }
  }
}

// MARK: - 侧滑返回

/// 隐藏系统导航栏之后，把「左侧边缘侧滑返回」重新接上。
///
/// ## 这条现在只管「顶层页内部没有 `WKWebView`」的那些页
///
/// 自绘导航栈（`NavStackHost`）自己有一个**跟手**的侧滑手势，负责真正的转场。
/// 那个手势挂在每一页的根内容上（`simultaneousGesture`），所以页面内部的
/// 普通控件不会吞掉它——只有 `WKWebView` 例外，它的 scrollView 会把触摸全部吃掉。
/// 所以阅读页不用这个修饰符：它的侧滑在 JS 里判（`reader.js`），判到之后
/// 回调 `router.pop()`，行为与手势完全一致。
///
/// ## 为什么不用 UIKit 的手势（第五次修正，2026-12-16）
///
/// 前四版都在跟 UIKit 的手势系统打交道：替换 `interactivePopGestureRecognizer`
/// 的 delegate → 自己往 `nav.view` 上挂 `UIScreenEdgePanGestureRecognizer`
/// → 手势触发时沿响应链找探针取 `dismiss`。真机（iOS 15.7）上**一次都没成功**，
/// 而顶栏返回按钮（同一个 `dismiss`）一直正常。结论很直接：问题出在
/// 「能不能识别到那个手势」，不在「识别到之后做什么」。
///
/// 边缘手势要和页面里 `UIScrollView` 的 pan 竞争，还要和 iOS 15 的
/// `NavigationView`（UIKit 背书的、内部结构不公开）共存。这些竞争规则没有文档、
/// 随版本变化，**在我们的代码里既无法验证也无法保证**——用它就是在赌。
/// 现在连 `NavigationView` 都不在了，这套竞争关系从前提上就不存在。
private struct SwipeBackModifier: ViewModifier {
  let action: () -> Void

  func body(content: Content) -> some View {
    content.simultaneousGesture(
      DragGesture(minimumDistance: 20, coordinateSpace: .global)
        .onEnded { value in
          // 起点必须在左边缘：从正文中间右拖（比如选区拖动）不返回。
          guard value.startLocation.x <= Self.edgeWidth else { return }
          let dx = value.translation.width
          let dy = abs(value.translation.height)
          // 横向必须压过纵向：否则斜着上下滚动也会被当成返回。
          guard dx > 0, dx > dy else { return }
          // 位移够远，或者甩得够快：快速轻扫常常只有二三十 pt 的位移，
          // 但 `predictedEnd` 会把它外推出去。
          guard dx >= Self.threshold || value.predictedEndTranslation.width >= Self.threshold * 2 else {
            return
          }
          action()
        }
    )
  }

  private static let edgeWidth: CGFloat = 28
  private static let threshold: CGFloat = 60
}

extension View {
  /// 让这一页的根内容**忽略顶部安全区**，顶部留白改由 `TopBarArea` 自己补。
  ///
  /// ## 为什么要忽略（第四次修正，2026-12-16）
  ///
  /// 真机 iOS 15.7 上反复失败的症状已经定位清楚：`MainView` 的 `ZStack` 里
  /// 同时候着两个 `NavigationView`（书架 / 我，靠 `opacity` 切换），iOS 15 的
  /// 导航容器（UIKit 背书的）在这种叠放里会把子页的 top safe area 算成 0，
  /// 而且会随 tab 切换变化：冷启动对，点一次「我」再回书架就错。
  ///
  /// 只要留白还依赖这个值，就必然时对时错。前三版都在「相信系统 + 补差额」上
  /// 打转（量 `safeAreaInsets`、量 `minY` 闭环回写 `@State`），而
  /// `onPreferenceChange` 里写 `@State` 在 iOS 15 会被静默丢弃，所以补差
  /// 永远是 0——这就是「切 tab 后钻进状态栏」一直治不好的原因。
  ///
  /// 现在改成**自己接管**：这一层把 top 压到 0，`TopBarArea` 按屏幕真值
  /// （`WindowSafeArea.topInset`，屏幕级、不受任何容器状态影响）补回状态栏高度。
  /// 上下限都由同一个常量决定，不存在正反馈，也不会双倍留白。
  ///
  /// `ignoresSafeArea` 加在**页面根内容**上而不是 `NavigationView` 上：加在
  /// 导航容器上会把整个栈的布局都改成全屏（§12.11 那个副作用的来源），
  /// 而每一页本来就已经 `.navigationBarHidden(true)` + 自绘栏，只在这个页面上生效。
  func ignoresTopSafeAreaForTopBar() -> some View {
    ignoresSafeArea(.container, edges: .top)
  }
}

extension View {
  /// 让这一页在隐藏系统栏后仍能侧滑返回。
  ///
  /// 只有「顶层页内部没有 `WKWebView`」的页面需要它。自绘栈本身已经有一个
  /// 跟手的侧滑转场（`NavStackHost`），两者共用同一套判据，行为一致。
  func enablesSwipeBack(_ action: @escaping () -> Void) -> some View {
    modifier(SwipeBackModifier(action: action))
  }

  /// 只在 `active` 时接原生侧滑。
  ///
  /// 给阅读页的加载中 / 错误页用：正文渲染出来之后侧滑走 JS
  /// （`reader.js` 的「侧滑返回」），此时不能再挂原生手势——否则一次右拖退两层。
  func enablesSwipeBack(when active: Bool, _ action: @escaping () -> Void) -> some View {
    modifier(ConditionalSwipeBack(active: active, action: action))
  }
}

private struct ConditionalSwipeBack: ViewModifier {
  let active: Bool
  let action: () -> Void

  func body(content: Content) -> some View {
    if active {
      content.enablesSwipeBack(action)
    } else {
      content
    }
  }
}
