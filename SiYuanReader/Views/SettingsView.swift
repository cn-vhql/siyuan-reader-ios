import SwiftUI

@MainActor
struct SettingsView: View {
  @EnvironmentObject private var state: AppState
  @Environment(\.dismiss) private var dismiss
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

        // 外观不在这里改：主题切换已移到「我」tab 右上角（一个图标点开三选一）。
        // 设置页只在需要「改一次就不管」的地方才收一个入口，而主题是会被反复改的，
        // 藏在两层 sheet 里不方便。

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

  // MARK: - 行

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
