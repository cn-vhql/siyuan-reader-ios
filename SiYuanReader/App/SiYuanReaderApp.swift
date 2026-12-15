import SwiftUI

@main
@MainActor
struct SiYuanReaderApp: App {
  @StateObject private var state: AppState

  init() {
    // AppState 是 @MainActor 类型，放在属性初始化器里会在 Swift 6 模式下报隔离错误；
    // 显式 init 中构造可确保调用点也在主 actor 上。
    _state = StateObject(wrappedValue: AppState())

    // 这套画布是纯色（#F3F4F6 / #1B1C1E），不吃系统默认的半透明毛玻璃底。
    BarAppearance.apply()
  }

  var body: some Scene {
    WindowGroup {
      RootView()
        .environmentObject(state)
        .onAppear { state.bootstrap() }
    }
  }
}

@MainActor
struct RootView: View {
  @EnvironmentObject private var state: AppState
  /// 主题必须挂在**根部**才有效。
  ///
  /// `.preferredColorScheme` 是「对整棵子树生效」的偏好，挂在深层视图上只会
  /// 影响那一支；而且设置页是 sheet，它自己的偏好出不了 sheet。
  ///
  /// 但只靠它还**不够**：`.preferredColorScheme` 只喂 SwiftUI 的视图树，
  /// sheet / `confirmationDialog` / 系统 alert 都是独立的 `UIViewController`，
  /// 它们的 trait 不读这棵树的偏好——而设置页本身就是 sheet，于是「切了主题、
  /// 设置页却不变」变成了必现 bug。真正能盖住 modal 的只有
  /// `UIWindow.overrideUserInterfaceStyle`（modal 是 window rootViewController
  /// 的子级，trait 从 window 继承），见 `AppearanceStore.apply()`。
  ///
  /// 两者并存：window 那个管全局底色和系统控件，`preferredColorScheme` 让
  /// SwiftUI 内部（尤其动画期间）也拿到同一个值，不然切主题时会看到中间态。
  @ObservedObject private var appearance = AppearanceStore.shared

  var body: some View {
    Group {
      if state.server == nil {
        LoginView()
      } else {
        MainView()
      }
    }
    .animation(.easeInOut(duration: 0.2), value: state.server == nil)
    // nil = 不覆盖，听系统的——`AppearanceStore.Mode.system` 就返回 nil。
    .preferredColorScheme(appearance.mode.colorScheme)
    // 单例的 `init` 早于窗口创建（那时 `connectedScenes` 还是空的），
    // 所以启动时必须在这里补一次，否则「上次选的暗色」要等用户再动一次开关才生效。
    .onAppear { appearance.apply() }
  }
}
