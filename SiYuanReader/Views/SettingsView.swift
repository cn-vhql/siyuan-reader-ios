import SwiftUI

@MainActor
struct SettingsView: View {
  @EnvironmentObject private var state: AppState
  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var appearance = AppearanceStore.shared

  @State private var confirmingSignOut = false
  @State private var versionText: String?

  var body: some View {
    NavigationView {
      List {
        Section {
          infoRow("服务器", state.server?.hostLabel ?? "-")
          infoRow("模式", "只读")
          if let versionText { infoRow("内核版本", versionText) }
        } header: {
          Text("连接")
        } footer: {
          Text("本客户端只调用思源的查询接口（笔记本、目录、导出、搜索），不存在任何写入路径。")
        }

        // 外观放在「连接」下面、「关于」上面：设置页里「改变看得见的东西」
        // 排在「看一眼的信息」之前，但不必比连接信息更靠前（用户极少天天改它）。
        themeSection

        Section {
          infoRow("目标系统", "iOS 15.0+")
          infoRow("渲染引擎", "WKWebView + markdown-it")
          infoRow("离线依赖", "KaTeX / Mermaid / highlight.js")
        } header: {
          Text("关于")
        }

        Section {
          Button(role: .destructive) {
            confirmingSignOut = true
          } label: {
            Text("断开连接并清除 Token")
          }
        }
      }
      .listStyle(.insetGrouped)
      // List 的 `UITableView` 背景已在 `BarAppearance.apply()` 里置为透明，
      // 所以这里的画布色才真能露出来——否则 insetGrouped 的系统分组底色
      // 会盖在它上面，暗色下就是一块系统灰。
      .background(Palette.canvas.ignoresSafeArea())
      .navigationTitle("设置")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .navigationBarTrailing) {
          Button("完成") { dismiss() }
        }
      }
      .confirmationDialog("确定要清除 Token 吗？", isPresented: $confirmingSignOut, titleVisibility: .visible) {
        Button("清除", role: .destructive) {
          state.signOut()
          dismiss()
        }
        Button("取消", role: .cancel) {}
      }
      .task { await loadVersion() }
    }
    .navigationViewStyle(.stack)
  }

  /// 主题切换。
  ///
  /// 用「三行带勾选」而不是 `Picker(.segmented)`：三个选项的文字
  ///（跟随系统 / 白天 / 黑夜）在 segmented control 里会被压成两行，
  /// 而这里是「选一个持久偏好」，行式列表更接近 iOS 设置的原生观感。
  ///
  /// 勾选图标用 `checkmark` 而不是 `circle.fill`：前者是系统设置里
  /// 「当前选中项」的通用符号。
  @ViewBuilder
  private var themeSection: some View {
    Section {
      ForEach(AppearanceStore.Mode.allCases) { mode in
        Button {
          // 直接赋值：`didSet` 负责落盘，`@Published` 负责让根部重绘。
          // 不加动画——`.preferredColorScheme` 的切换本身就是整页换色，
          // 再叠一层 `withAnimation` 只会让中间帧变成两套配色混在一起。
          appearance.mode = mode
        } label: {
          HStack(spacing: 12) {
            Image(systemName: mode.symbol)
              .font(.system(size: 15))
              .foregroundColor(appearance.mode == mode ? Palette.accent : Palette.textSecondary)
              .frame(width: 22)
            Text(mode.label)
              .foregroundColor(Palette.textPrimary)
            Spacer(minLength: 12)
            if appearance.mode == mode {
              Image(systemName: "checkmark")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(Palette.accent)
            }
          }
          // `Button` 默认把 label 染成强调色，这里要显式按自己的配色走。
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    } header: {
      Text("外观")
    } footer: {
      Text("「跟随系统」会随控制中心的深色模式自动切换；选「白天」或「黑夜」则固定不变。")
    }
  }

  private func infoRow(_ title: String, _ value: String) -> some View {
    HStack(alignment: .firstTextBaseline) {
      Text(title)
      Spacer(minLength: 12)
      Text(value)
        .foregroundColor(.secondary)
        .multilineTextAlignment(.trailing)
    }
  }

  @MainActor
  private func loadVersion() async {
    guard let api = state.api else { return }
    versionText = try? await api.version()
  }
}
