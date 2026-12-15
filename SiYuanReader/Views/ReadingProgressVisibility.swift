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
  @State private var isRegistered = false

  func body(content: Content) -> some View {
    content
      .onAppear {
        guard !isRegistered else { return }
        isRegistered = true
        ReadingProgress.shared.observerAppeared()
      }
      .onDisappear {
        guard isRegistered else { return }
        isRegistered = false
        ReadingProgress.shared.observerDisappeared()
      }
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
