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
  /// 影响那一支；而且设置页是 sheet，它自己的偏好出不了 sheet。放在 `RootView`
  /// 上，正文、书架、tab bar、sheet 全部同步切换。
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
  }
}
