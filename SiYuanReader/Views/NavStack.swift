import SwiftUI

// MARK: - 路由表

/// 全 App 的导航目标。
///
/// ## 为什么只有一个栈、一张表
///
/// 之前的每一页各持一个 `route: XxxRoute?` + 一个隐藏的 `NavigationLink`，
/// 于是「书架 → 扉页 → 目录 → 正文」是四个**各自独立**的小导航容器首尾相接。
/// 系统能忍，是因为每个 `NavigationView` 都自带一个导航控制器；
/// 但 iOS 15 的这套容器在深层有几个稳定的退化（栈深 ≥3 的发布弹回、
/// 子页 top safe area 报 0、懒容器里的链接身份漂移），我们为它们付了约 550 行。
///
/// 换成一个栈之后，这些退化的前提**全部消失**：栈是我们自己的一条数组，
/// 「谁在顶层」「深度几层」都是可读可推的状态，系统导航容器彻底退出布局。
enum AppRoute: Hashable {
  /// 搜索页。走 push 不走 sheet：点进结果后返回，应该回到「搜索结果」。
  case search
  /// 书籍扉页。
  case detail(Book)
  /// 完整目录。
  ///
  /// 只存 `bookId` 而不是 `ShelfNode`：`ShelfNode` 是引用类型的树节点，
  /// 既不是 `Hashable` 也不该被一个路由值持有（持有就等于订阅了它的生命周期）。
  /// 目录页按 id 从 `ShelfStore` 取一次快照——它本来就不该观察 store
  /// （理由见 `ChapterListView` 的注释）。
  case chapters(bookId: String, notebookName: String)
  /// 阅读页。
  case reader(ReaderEntry)
}

// MARK: - 栈

/// 栈里的一页。
///
/// 带一个独立 `UUID` 而不是直接用 `route` 做身份：同一篇文档可以被 push 两次
/// （A → B → 又点回 A），按 `route` 去重会把后面那页并进前面那页、
/// 于是「返回」跳两层。`UUID` 保证每次 push 都是一个新页、新实例、新 WKWebView。
struct NavPage: Identifiable {
  let id: UUID
  let route: AppRoute

  init(_ route: AppRoute) {
    self.id = UUID()
    self.route = route
  }
}

/// 自绘导航栈的全部状态。
///
/// 只有三件事：push / pop / 读 `pages`。没有「转场中」「是否可返回」之类的
/// 标志位——那些都是从 `pages` 推得出来的，多存一份就多一处会不一致的地方。
///
/// 不标 `@MainActor`：`NavActions` 把它封成三个普通闭包放进 environment，
/// 而 `View.body` 在 Swift 5 语言模式下不是 `@MainActor` 隔离的，标上会得到
/// 一串「丢失全局 actor」的转换警告。它只在主线程被调用（`MainView` /
/// `NavStackHost` / 手势回调全在主线程），标不标都不改变事实。
final class NavRouter: ObservableObject {
  @Published private(set) var pages: [NavPage] = []

  /// 栈深上限。超过就把**最老的**一页丢掉（根页永远保留）。
  ///
  /// 为什么需要：每一次 push 阅读页都是一个独立的 `WKWebView`。
  /// 而「相关内容 → 相关内容 → …」是天然无界的，一路点下去就是一路开新 WebView。
  /// 老设备（本项目的真机是 iOS 15.7 的机器）上十几个 WebView 是实打实的风险，
  /// 而第 7 层往前的内容用户几乎不可能再返回去看。
  ///
  /// 丢的是最老的一页，不是栈顶：丢弃只发生在「看不见的地方」，
  /// 当前这一屏、以及上面几层都完好无损。
  let maxDepth: Int

  init(maxDepth: Int = 6) {
    self.maxDepth = maxDepth
  }

  var isAtRoot: Bool { pages.isEmpty }
  var depth: Int { pages.count }
  var top: AppRoute? { pages.last?.route }

  func push(_ route: AppRoute) {
    withAnimation(NavMotion.push) {
      if pages.count >= maxDepth {
        pages.removeFirst()
      }
      pages.append(NavPage(route))
    }
  }

  /// 弹出栈顶，带动效。
  func pop() {
    guard !pages.isEmpty else { return }
    withAnimation(NavMotion.pop) {
      pages.removeLast()
    }
  }

  /// 弹出栈顶，**不动效**。
  ///
  /// 只给「交互动效已经把这个页面滑出屏幕了」这一种情况用（见 `NavStackHost`
  /// 的 `completePop`）：那时候再播一次转场，等于让它从屏幕右边缘再滑一次。
  func popWithoutAnimation() {
    guard !pages.isEmpty else { return }
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      pages.removeLast()
    }
  }

  func popToRoot() {
    guard !pages.isEmpty else { return }
    withAnimation(NavMotion.pop) {
      pages.removeAll()
    }
  }
}

/// 转场参数。
///
/// 用 `easeOut` 而不是 `spring`：iOS 15 的弹簧在被打断时（快速连点、转场中再 push）
/// 会留下一个没有收敛的尾部偏移，表现为「页面停歪了一点」。固定时长的曲线
/// 被打断只是从头再来，不会有残余状态。
enum NavMotion {
  /// push 转场时长。
  ///
  /// 单独开一个常量而不是写在 `push` 里：`ReaderView` 也要读它——
  /// 正文渲染要等这段动画播完（见 `revealAfterTransition`）。
  /// 两边必须同源，否则「等动画结束」会等错。
  static let pushSeconds: Double = 0.30
  static let push = Animation.easeOut(duration: pushSeconds)
  static let pop = Animation.easeOut(duration: 0.28)
  /// 侧滑取消时的回弹，比 pop 略快：手指抬起后不该等太久。
  static let dragSettle = Animation.easeOut(duration: 0.22)
  /// 侧滑完成到出栈之间的等待，必须与 `pop` 时长一致（见 `completePop`）。
  static let popSeconds: Double = 0.28
}

// MARK: - 导航动作

/// 页面拿得到的导航动作。
///
/// 用 `EnvironmentValues` 而不是把 `NavRouter` 一路作为参数传下去：
/// 页面之间隔了好几层（扉页的目录预览行、正文文末的「相关内容」），
/// 逐层透传会让每一层的初始化签名都多一个参数，而那只是噪音。
///
/// 只暴露三个动词，不暴露 `pages`：页面**读不到**栈的形状，也就不可能
/// 写出「根据深度做布局」这种让人头皮发麻的逻辑。知道自己是不是顶层
/// 已经由 `isTopPage` 单独给出了。
struct NavActions {
  var push: (AppRoute) -> Void
  var pop: () -> Void
  var popToRoot: () -> Void

  /// 不在栈里时的默认值：什么都不做。
  ///
  /// 这样 `#Preview` 和单独的页面测试不需要先搭一个栈——按钮点了没反应
  /// 总比崩掉好，而且「没接栈」这件事只有开发期才存在。
  static let inert = NavActions(push: { _ in }, pop: {}, popToRoot: {})
}

private struct NavActionsKey: EnvironmentKey {
  static let defaultValue = NavActions.inert
}

extension EnvironmentValues {
  var nav: NavActions {
    get { self[NavActionsKey.self] }
    set { self[NavActionsKey.self] = newValue }
  }
}

// MARK: - 「我是不是顶层」

/// 本页是否是当前栈顶。
///
/// 自绘栈的代价：被 push 覆盖的页面**不会**收到 `onDisappear`（它还在视图树里，
/// 只是被盖住了），所以 `onAppear`/`onDisappear` 不再等于「用户看得见/看不见」。
/// 凡是以「用户是否真的在看」为前提的逻辑（阅读计时、统计刷新），
/// 都必须多问一句这个值。
private struct IsTopPageKey: EnvironmentKey {
  static let defaultValue = true
}

extension EnvironmentValues {
  var isTopPage: Bool {
    get { self[IsTopPageKey.self] }
    set { self[IsTopPageKey.self] = newValue }
  }
}

// MARK: - 宿主

/// 把「根页 + 一串 push 出来的页」画成一个带转场的栈。
///
/// ## 布局
///
/// 根页就是根页。push 出来的页全部挂在根页的 **`overlay`** 里——这一点很关键：
/// `overlay` 的子视图不参与根页的尺寸计算，所以被盖住的页面即使
/// `.ignoresSafeArea()` 铺到屏幕四边，也不会把根页（书架 / 我 两个 tab）
/// 撑成一个全屏框、进而破坏它们的底部留白（那个连环坑见 `ShelfView` 的注释）。
///
/// 层内的水平位置靠 `offset` 表达：
///
/// - 顶层：`x = 0`（侧滑时跟着手指走）；
/// - 下面第一层：`x = -0.22 × 宽`，并压一层淡黑；
/// - 再往下：`x = -0.44 × 宽`（不再继续叠，再多也看不见）。
///
/// 页面**不销毁**是关键：返回时上一页的 `WKWebView` 还在原地，
/// 滚动位置、Mermaid 已渲染的 SVG、KaTeX 的字体度量全都留着。
/// 之前「就地换正文」的做法换一次就 `window.scrollTo(0, 0)`，
/// 于是从「相关内容」返回时只能回到顶部——那不是 bug，是建模错误的必然结果。
///
/// ## 转场
///
/// 插入/移除用 `.transition(.offset(x: 宽))`：新页从右边缘滑入，出栈时滑回右边缘。
/// 下面那几层的位移则由 `.animation(_:value: pages.count)` 带动——它们的位置
/// 是**算出来的**，页数一变就自然要动，不需要另写一套转场。
@MainActor
struct NavStackHost<Destination: View, Root: View>: View {
  @ObservedObject var router: NavRouter

  /// 这一页能不能用原生手势侧滑返回。
  ///
  /// 阅读页必须返回 `false`：它整页是 `WKWebView`，触摸全被它的 scrollView 吃掉，
  /// SwiftUI 这边根本收不到手势；而那一页的侧滑是在 JS 里判的（`reader.js`），
  /// 判到就回调 `pop()`。两边都接 = 一次右拖退出两层。
  let allowsInteractivePop: (AppRoute) -> Bool

  let destination: (AppRoute) -> Destination
  let root: () -> Root

  /// 屏幕宽度。转场的位移量全按它算。
  @State private var width: CGFloat = 0
  /// 侧滑进度，0 = 没动，1 = 已经完全滑出屏幕。
  @State private var dragProgress: CGFloat = 0

  /// 显式写 init：`width` / `dragProgress` 是 `private`，Swift 默认的
  /// memberwise init 会跟着变成 private，`MainView`（另一个文件）就调不到。
  init(
    router: NavRouter,
    allowsInteractivePop: @escaping (AppRoute) -> Bool,
    @ViewBuilder destination: @escaping (AppRoute) -> Destination,
    @ViewBuilder root: @escaping () -> Root
  ) {
    self.router = router
    self.allowsInteractivePop = allowsInteractivePop
    self.destination = destination
    self.root = root
  }

  /// 压在下层的页面左移的比例（相对屏宽）。
  private static var parallax: CGFloat { 0.22 }
  /// 侧滑的起手宽度：28pt 与系统边缘手势一致，再宽会抢正文的点击。
  private static var edgeWidth: CGFloat { 28 }

  private var topIndex: Int { router.pages.count - 1 }

  var body: some View {
    rootLayer
      // push 出来的页放在 overlay 里：不参与根页尺寸计算。
      .overlay(alignment: .topLeading) { pagesLayer }
      // 量宽度挂在 `background` 上：不参与布局，也就不会像 `GeometryReader` 那样
      // 把整棵树塞进一个贪心容器里。里面再 `.ignoresSafeArea()`：横屏时左右
      // 安全区会让根页变窄，而页面是铺满全屏的，位移量必须按屏幕宽算。
      .background(
        GeometryReader { geo in
          Color.clear.preference(key: NavWidthKey.self, value: geo.size.width)
        }
        .ignoresSafeArea()
      )
      .onPreferenceChange(NavWidthKey.self) { value in
        if abs(value - width) > 0.5 { width = value }
      }
      // 动作注入一次就够：栈的生命周期长于所有页面，闭包里只 `router` 一个捕获。
      .environment(
        \.nav,
        NavActions(
          push: { router.push($0) },
          pop: { router.pop() },
          popToRoot: { router.popToRoot() }
        )
      )
  }

  // MARK: 层

  private var rootLayer: some View {
    // 根页在栈里的「层位」= 栈深。栈空时它就是顶层。
    let below = router.pages.count
    return root()
      .offset(x: rootOffset(below: below))
      .overlay(dimmer(below: min(below, 1)))
      .allowsHitTesting(below == 0)
      .environment(\.isTopPage, below == 0)
      .animation(NavMotion.push, value: router.pages.count)
  }

  /// 根页的位移。
  ///
  /// 和下面第一层用同一个公式：上完第一页之后根页左移 `parallax`，
  /// 侧滑时跟着手指回来。不这样写的话，push 时只有新页在动、
  /// 底下的书架停在原地，看起来像「盖了一层膜」而不是「往前走了一步」。
  private func rootOffset(below: Int) -> CGFloat {
    guard below > 0 else { return 0 }
    return -Self.parallax * width + dragProgress * Self.parallax * width
  }

  private var pagesLayer: some View {
    ZStack(alignment: .topLeading) {
      ForEach(Array(router.pages.enumerated()), id: \.element.id) { index, page in
        pageLayer(page, index: index)
      }
    }
  }

  private func pageLayer(_ page: NavPage, index: Int) -> some View {
    let below = topIndex - index

    return layerContent(page)
      // push 出来的页是**全屏**的（旧 `NavigationView` 的页面也是）。
      // 它在这里忽略安全区，铺满四边；根页不受影响（overlay 不参与尺寸）。
      .ignoresSafeArea()
      .offset(x: xOffset(below: below))
      .overlay(dimmer(below: below))
      .allowsHitTesting(below == 0)
      .environment(\.isTopPage, below == 0)
      // 只让「页数变化」带动画的位移；侧滑进度变化必须是实时的，
      // 否则页面会追着手指慢半拍。
      .animation(NavMotion.push, value: router.pages.count)
      // 新页从右边缘滑入、出栈时滑回右边缘。`offset` 的转场位移是**叠加**在
      // 上面那个 `xOffset` 之上的，所以压在下面的页也能正确播放转场。
      .transition(.offset(x: width))
  }

  @ViewBuilder
  private func layerContent(_ page: NavPage) -> some View {
    // 不用 `AnyView` 包一层：`AnyView` 会关掉 SwiftUI 的结构化 diff，
    // 每次重算都重建整棵子树（阅读页的 WKWebView 会因此丢掉滚动位置）。
    if canPopInteractively(page.route) {
      destination(page.route).simultaneousGesture(popDrag)
    } else {
      destination(page.route)
    }
  }

  private func canPopInteractively(_ route: AppRoute) -> Bool {
    guard !router.pages.isEmpty else { return false }
    return allowsInteractivePop(route)
  }

  private func xOffset(below: Int) -> CGFloat {
    switch below {
    case ..<1:
      // 顶层：跟着侧滑走
      return dragProgress * width
    case 1:
      // 下面第一层：被顶层推着往左让，同时随侧滑回到 0
      return -Self.parallax * width + dragProgress * Self.parallax * width
    default:
      return -Self.parallax * 2 * width
    }
  }

  private func dimmer(below: Int) -> some View {
    // 只压在非顶层之上：给「还有一页在后面」一点纵深。
    // 顶层不压，否则正文会整体变灰——那是真的"看起来不对"。
    Color.black
      .opacity(below > 0 ? 0.12 : 0)
      .allowsHitTesting(false)
  }

  // MARK: 侧滑

  /// 从左边缘右拖返回。
  ///
  /// 判据和 `SwipeBackModifier` 一致（起点在左边缘 28pt 内、横向压过纵向），
  /// 区别只在于：位移是**实时**跟手的，而不是抬手后才放一段固定动画。
  /// 松手时按「拖过 1/3 屏宽」或「甩得快」两种条件决定是完成还是回弹。
  private var popDrag: some Gesture {
    DragGesture(minimumDistance: 8, coordinateSpace: .global)
      .onChanged { value in
        guard width > 0 else { return }
        guard value.startLocation.x <= Self.edgeWidth else { return }
        let dx = value.translation.width
        guard dx > 0, dx > abs(value.translation.height) else { return }
        dragProgress = min(dx / width, 1)
      }
      .onEnded { value in
        guard width > 0 else { return }
        let dx = value.translation.width
        let atEdge = value.startLocation.x <= Self.edgeWidth
        let horizontal = dx > abs(value.translation.height)
        // 位移够远，或者甩得够快：快速轻扫常常只有二三十 pt，
        // 但 `predictedEnd` 会把它外推出去。
        let farEnough = dx >= width * 0.33
          || value.predictedEndTranslation.width >= width * 0.6
        if atEdge, horizontal, dx > 0, farEnough {
          completePop()
        } else {
          withAnimation(NavMotion.dragSettle) { dragProgress = 0 }
        }
      }
  }

  /// 侧滑到底 → 真的出栈。
  ///
  /// 先把页面用动效滑到 1（完全出屏），再**无动效**出栈并把进度归零：
  /// 那一刻页面上没有任何可见内容，归零和移除同时发生，看不出跳变。
  private func completePop() {
    withAnimation(NavMotion.pop) { dragProgress = 1 }
    // 用固定等待而不是动画完成回调：iOS 15 的 `withAnimation` 没有 completion，
    // 而这里的时长是我们自己定的常量，等待是确定的。
    DispatchQueue.main.asyncAfter(deadline: .now() + NavMotion.popSeconds) {
      self.router.popWithoutAnimation()
      var transaction = Transaction()
      transaction.disablesAnimations = true
      withTransaction(transaction) { self.dragProgress = 0 }
    }
  }
}

private struct NavWidthKey: PreferenceKey {
  static var defaultValue: CGFloat = 0
  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
    value = max(value, nextValue())
  }
}
