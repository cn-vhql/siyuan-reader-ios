import SwiftUI

@MainActor
struct LoginView: View {
  @EnvironmentObject private var state: AppState

  @State private var baseURL = KeychainStore.loadBaseURL() ?? ""
  @State private var token = ""
  @State private var isSubmitting = false
  @State private var errorText: String?
  @FocusState private var focused: Field?

  private enum Field { case url, token }

  var body: some View {
    NavigationView {
      ScrollView {
        VStack(alignment: .leading, spacing: 22) {
          header

          VStack(alignment: .leading, spacing: 8) {
            Text("思源地址").font(.subheadline.weight(.semibold)).foregroundColor(.secondary)
            TextField("http://192.168.1.10:6806", text: $baseURL)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled(true)
              .keyboardType(.URL)
              .focused($focused, equals: .url)
              .textFieldStyle(.roundedBorder)
          }

          VStack(alignment: .leading, spacing: 8) {
            Text("API Token").font(.subheadline.weight(.semibold)).foregroundColor(.secondary)
            SecureField("设置 → 关于 → API token", text: $token)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled(true)
              .focused($focused, equals: .token)
              .textFieldStyle(.roundedBorder)
          }

          if let errorText {
            Text(errorText)
              .font(.footnote)
              .foregroundColor(.red)
              .fixedSize(horizontal: false, vertical: true)
          }

          Button(action: submit) {
            HStack {
              if isSubmitting { ProgressView().tint(.white) }
              Text(isSubmitting ? "连接中…" : "连接")
                .fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
          }
          .buttonStyle(.borderedProminent)
          .disabled(isSubmitting || baseURL.isEmpty || token.isEmpty)

          hint
        }
        .padding(24)
      }
      .navigationTitle("思源阅读")
      .navigationBarTitleDisplayMode(.inline)
    }
    .navigationViewStyle(.stack)
    .onAppear { focused = baseURL.isEmpty ? .url : .token }
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("只读模式")
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color.accentColor.opacity(0.14))
        .foregroundColor(.accentColor)
        .clipShape(Capsule())

      Text("连接你的思源笔记")
        .font(.title2.weight(.bold))

      Text("本客户端不会对思源做任何写入操作，只读取笔记本、目录与正文。")
        .font(.footnote)
        .foregroundColor(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var hint: some View {
    VStack(alignment: .leading, spacing: 6) {
      Label("Token 保存在系统钥匙串，仅本机可见", systemImage: "lock.shield")
      Label("内网 http 地址可直接使用", systemImage: "wifi")
      Label("若思源开启了锁屏密码，需先在网页端解锁", systemImage: "key")
    }
    .font(.caption)
    .foregroundColor(.secondary)
    .padding(.top, 6)
  }

  @MainActor
  private func submit() {
    focused = nil
    isSubmitting = true
    errorText = nil

    Task {
      let ok = await state.signIn(baseURLText: baseURL, token: token)
      await MainActor.run {
        isSubmitting = false
        if !ok { errorText = state.lastError ?? "连接失败" }
      }
    }
  }
}
