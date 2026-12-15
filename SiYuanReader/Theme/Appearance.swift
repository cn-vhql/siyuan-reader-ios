import SwiftUI
// `UIUserInterfaceStyle` 在 UIKit 里，SwiftUI 不 re-export 它。
import UIKit

/// 外观模式：跟随系统 / 白天 / 黑夜。
///
/// 为什么是一个独立的 `ObservableObject` 而不是 `@AppStorage`：
/// 1. `.preferredColorScheme` 必须挂在**根部**（`RootView`），而设置页是它的
///    深层子视图。`@AppStorage` 是每个视图各自读一份 UserDefaults，根部要读
///    就得把 key 常量散落两处；单例里存值、根部订阅，只有一处真相。
/// 2. 设置页要能立刻看到效果——切完不用关掉 sheet。`@Published` 直接驱动根部重绘。
///
/// 只写 `UserDefaults`，**不碰思源任何数据**（与 `ReadingProgress` 同一约定）。
@MainActor
final class AppearanceStore: ObservableObject {
  static let shared = AppearanceStore()

  /// 主题选择。`rawValue` 直接落盘，顺序不要改（改了会读错旧值）。
  enum Mode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
      switch self {
      case .system: return "跟随系统"
      case .light: return "白天"
      case .dark: return "黑夜"
      }
    }

    var symbol: String {
      switch self {
      case .system: return "circle.lefthalf.filled"
      case .light: return "sun.max"
      case .dark: return "moon"
      }
    }

    /// 交给 `.preferredColorScheme(_:)`。
    ///
    /// `system` 返回 nil 是**关键**：`preferredColorScheme` 的 nil 含义是
    /// 「不覆盖，听系统的」。若返回 `.light` 当作「跟随」，那么选了跟随之后
    /// 系统切到暗色时 App 不会跟着变——这正是最容易写错的一处。
    var colorScheme: ColorScheme? {
      switch self {
      case .system: return nil
      case .light: return .light
      case .dark: return .dark
      }
    }

    /// 交给 `UIWindow.overrideUserInterfaceStyle`。
    ///
    /// **为什么还要一份 UIKit 的表示：** `.preferredColorScheme` 只作用于
    /// SwiftUI 的视图树，而 sheet、`confirmationDialog`、系统 alert 都是独立的
    /// `UIViewController`——它们的 trait 不由那棵树的偏好决定（官方文档对这种
    /// 「modal 不跟随」行为没有承诺，实测 iOS 15/16 稳定不生效）：
    /// 设置页自己就是 sheet，于是「切了主题但设置页不变」变成了必现 bug。
    ///
    /// `overrideUserInterfaceStyle` 设在 **window** 上则连 modal 一起盖住，
    /// 因为 modal 是 window 的 rootViewController 的子级，trait 从这里继承。
    /// 这是唯一能「全局生效」的位置。
    var userInterfaceStyle: UIUserInterfaceStyle {
      switch self {
      case .system: return .unspecified
      case .light: return .light
      case .dark: return .dark
      }
    }
  }

  private let key = "appearance.themeMode"
  private let defaults: UserDefaults

  @Published var mode: Mode {
    didSet {
      guard mode != oldValue else { return }
      defaults.set(mode.rawValue, forKey: key)
      // 立刻推到窗口上，见 `Mode.userInterfaceStyle` 的注释。
      apply()
    }
  }

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    // 首次启动没有键：`string(forKey:)` 返回 nil，落到 `system`——
    // 新用户默认跟随系统，这是 iOS 上的默认预期。
    let stored = defaults.string(forKey: key) ?? ""
    self.mode = Mode(rawValue: stored) ?? .system
  }

  /// 把当前模式写到所有前台窗口上。
  ///
  /// 在 `didSet` 里调一次、在 `RootView.onAppear` 里再调一次：后者是因为
  /// 窗口要等 SwiftUI 建好场景才存在，单例的 `init` 早于那一刻（那时
  /// `connectedScenes` 还是空的）。
  func apply() {
    let style = mode.userInterfaceStyle
    for window in WindowSafeArea.windows {
      guard window.overrideUserInterfaceStyle != style else { continue }
      window.overrideUserInterfaceStyle = style
    }
  }
}
