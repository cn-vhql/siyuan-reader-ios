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
