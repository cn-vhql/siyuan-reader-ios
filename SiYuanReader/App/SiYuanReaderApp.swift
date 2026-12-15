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

  var body: some View {
    Group {
      if state.server == nil {
        LoginView()
      } else {
        MainView()
      }
    }
    .animation(.easeInOut(duration: 0.2), value: state.server == nil)
  }
}
