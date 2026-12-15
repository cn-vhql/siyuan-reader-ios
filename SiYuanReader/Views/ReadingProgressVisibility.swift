import SwiftUI

/// 把「本页是否在看`ReadingProgress`」告诉它。
///
/// ## 为什么需要这个东西
///
/// iOS 15 的 `NavigationView` 有一条明确的退化行为：
/// **导航栈深 ≥ 3 时，栈里任意一层因 `@Published` 重绘一次，
/// 系统就会把上面几层一起弹掉。** 现象就是「点进去闪一下退回上一页」。
///
/// 本项目的唯一深栈路径是 4 层：书架 → 扉页 → 目录 → 正文。
/// 所以问题只出现在「书籍卡片进目录再点文档」这条路上：
/// 书架直接点文稿是 2 层，搜索进正文也是 2 层，一直是好的。
/// 而正文一打开就会写阅读进度（`ReaderView.onAppear` → `markOpened`），
/// 观察它的 `BookDetailView`（扉页）立刻重绘 → 栈被弹回扉页。
///
/// ## 解法
///
/// 按「可见性」控制发布：本页被盖住时，它对统计的刷新需求是零
/// （用户看不见），而重绘的风险是全部。所以：
///
/// - 观察者出现 → `observerAppeared()`
/// - 观察者被盖住/消失 → `observerDisappeared()`（关闸门）
/// - 阅读页出现/消失 → `readingAppeared()` / `readingDisappeared()`
///
/// 闸门关了只记账不发布，等用户真的回到这一页再补发一次
/// （细节见 `ReadingProgress.flushIfPossible`）。
/// 同一个现象在苹果开发者论坛的讨论：
/// https://developer.apple.com/forums/thread/665369
///
/// ## 为什么用 `@State` 挡重复调用
///
/// `onAppear` / `onDisappear` 在 TabView 切换、sheet 覆盖等场景下
/// 并非严格成对，直接 `+= 1` / `-= 1` 会让计数漂移。漂高了意味着
/// 「没人看也发布」，等于把 bug 放回来；漂低了意味着统计永不刷新。
/// 用 `@State` 记住本页当前是否已登记，就能把配对责任收在这一处。
private struct ProgressVisibilityModifier: ViewModifier {
  /// 所在的 tab 是否正被选中。见 `isTabActive` 的环境键。
  @Environment(\.isTabActive) private var isTabActive
  @State private var isOnScreen = false
  @State private var isRegistered = false

  func body(content: Content) -> some View {
    content
      .onAppear {
        isOnScreen = true
        sync()
      }
      .onDisappear {
        isOnScreen = false
        sync()
      }
      .onChange(of: isTabActive) { _ in
        sync()
      }
  }

  /// 单一真相：「在屏幕上 **且** 所在 tab 是当前 tab」才算观察者。
  ///
  /// 这里必须同时看两件事，因为底部栏换成了自绘，两个 tab 的内容都常驻
  /// （`opacity` 切换），隐藏的那个**不会**收到 `onDisappear`。
  /// 若只按 `onAppear`/`onDisappear` 记账，「我」这一页会永远挂在观察者名单上，
  /// `visibleObservers` 就再也不会归零——而它是 §12.7 那道发布闸门的一半，
  /// 失效后深栈上的重绘又会把页面弹掉。
  private func sync() {
    let shouldRegister = isOnScreen && isTabActive
    guard shouldRegister != isRegistered else { return }
    isRegistered = shouldRegister
    if shouldRegister {
      ReadingProgress.shared.observerAppeared()
    } else {
      ReadingProgress.shared.observerDisappeared()
    }
  }
}

// MARK: - 当前 tab 是否选中

/// 默认 `true`：不在 `MainView` 里的页面（被 push 出来的扉页/目录/正文）
/// 本来就只有一个实例，不需要这个维度。
private struct IsTabActiveKey: EnvironmentKey {
  static let defaultValue = true
}

extension EnvironmentValues {
  /// 本页所在的 tab 是否是当前选中的那个。
  ///
  /// 自绘的底部栏让两个 tab 的内容同时活着（这样切回来时滚动位置还在），
  /// 代价是「看不见的那一页」收不到 `onDisappear`。凡是以
  /// 「用户是否看得见」为前提的逻辑，都要多问一句这个值。
  var isTabActive: Bool {
    get { self[IsTabActiveKey.self] }
    set { self[IsTabActiveKey.self] = newValue }
  }
}

extension View {
  /// 声明本页正在看阅读统计（`ShelfView` / `BookDetailView` / `MeView`）。
  ///
  /// 只是登记可见性，不订阅任何东西——统计仍然通过各自持有的
  /// `@StateObject progress = ReadingProgress.shared` 正常驱动。
  func tracksReadingProgress() -> some View {
    modifier(ProgressVisibilityModifier())
  }
}
