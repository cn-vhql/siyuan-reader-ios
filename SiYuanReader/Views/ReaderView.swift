import SwiftUI
import UIKit

/// 阅读页的入口参数。
struct ReaderEntry: Hashable, Identifiable {
  let docId: String
  let title: String

  var id: String { docId }

  init(docId: String, title: String) {
    self.docId = docId
    self.title = title
  }

  init(node: ShelfNode) {
    self.docId = node.id
    self.title = node.title
  }
}

@MainActor
struct ReaderView: View {
  @EnvironmentObject private var state: AppState
  @Environment(\.colorScheme) private var colorScheme

  let entry: ReaderEntry

  @State private var payload: ReaderPayload?
  @State private var currentDocId: String?
  @State private var currentTitle: String = ""
  @State private var isLoading = true
  @State private var errorText: String?
  @State private var history: [(id: String, title: String)] = []
  @State private var toast: String?

  /// 本次阅读开始时刻。放 @State 而非 ReadingProgress，因为它是**这个视图**的会话。
  @State private var sessionStart: Date?

  var body: some View {
    Group {
      // 顺序即优先级：错误 > 正文 > 加载中。
      // 错误必须优先于 payload，否则跳转失败时旧正文仍在，
      // 用户看到的是上一篇文章而没有任何失败提示。
      if let errorText {
        errorView(errorText)
      } else if let payload, let api = state.api {
        readerContent(api: api, payload: payload)
      } else {
        ProgressView("加载文档…")
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .navigationTitle(currentTitle.isEmpty ? entry.title : currentTitle)
    .navigationBarTitleDisplayMode(.inline)
    .navigationBarHidden(false)  // 宿主书架隐藏了导航栏，push 目标要显式声明
    .hidesTabBar()
    .toolbar {
      ToolbarItem(placement: .navigationBarTrailing) {
        Menu {
          // 文档内跳转是「就地换正文」，系统返回箭头只会退回目录，
          // 所以这里单独提供阅读历史回退。
          if !history.isEmpty {
            Button {
              goBackInHistory()
            } label: {
              Label("返回上一篇（\(history.count)）", systemImage: "chevron.backward")
            }
            Divider()
          }

          Button {
            if let payload { UIPasteboard.general.string = payload.markdown }
            showToast("已复制 Markdown")
          } label: {
            Label("复制 Markdown", systemImage: "doc.on.doc")
          }

          if let server = state.server {
            Button {
              let docId = currentDocId ?? entry.docId
              let url = server.baseURL.appendingPathComponent("blocks/\(docId)")
              UIApplication.shared.open(url)
            } label: {
              Label("在浏览器中打开", systemImage: "safari")
            }
          }

          Button {
            Task { await load(docId: currentDocId ?? entry.docId) }
          } label: {
            Label("重新加载", systemImage: "arrow.clockwise")
          }
        } label: {
          Image(systemName: "ellipsis.circle")
        }
      }
    }
    .overlay(alignment: .bottom) {
      if let toast {
        Text(toast)
          .font(.footnote)
          .padding(.horizontal, 14)
          .padding(.vertical, 8)
          .background(Color(.systemBackground).opacity(0.94), in: Capsule())
          .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
          .padding(.bottom, 28)
          .transition(.opacity)
      }
    }
    .task(id: entry.docId) {
      // 从目录/搜索进入新的根文档时重置历史，否则会跨文档串味
      history.removeAll()

      let id = entry.docId
      currentDocId = id
      currentTitle = entry.title
      await load(docId: id, title: entry.title)
    }
    .onAppear {
      // 先关闸门再记一笔：`markOpened` 会写阅读进度，而此刻 push 转场才刚开始。
      // 阅读期间不需要（也不应该）刷新书架——用户看不到它，重绘只会把导航栈弹掉。
      ReadingProgress.shared.readingAppeared()
      // 打开即记一笔，用来喂书架上的「继续阅读」。
      // 直接调即可：`markOpened` 内部有发布闸门 + 转场延迟，不会让观察者在
      // 转场中重绘（见该方法的注释）。
      // 就地跳转（handleSiYuanLink）不走这里，那个路径在 load() 里自己记。
      ReadingProgress.shared.markOpened(docId: currentDocId ?? entry.docId)
      sessionStart = Date()
    }
    .onDisappear {
      if let sessionStart {
        ReadingProgress.shared.addReadingTime(Int(Date().timeIntervalSince(sessionStart)))
      }
      sessionStart = nil
      // 退出时才开闸门，攒下的统计在这次转场结束之后补发一次。
      ReadingProgress.shared.readingDisappeared()
    }
  }

  // MARK: - 子视图

  private func readerContent(api: SiYuanAPI, payload: ReaderPayload) -> some View {
    ZStack(alignment: .top) {
      ReaderWebView(
        api: api,
        payload: payload,
        isDark: colorScheme == .dark,
        onSiYuanLink: handleSiYuanLink,
        onExternalLink: openExternal
      )
      .ignoresSafeArea(edges: .bottom)

      if isLoading {
        ProgressView()
          .padding(8)
          .background(Color(.systemBackground).opacity(0.85), in: Capsule())
          .padding(.top, 8)
      }
    }
  }

  private func errorView(_ message: String) -> some View {
    VStack(spacing: 12) {
      Image(systemName: "exclamationmark.triangle")
        .font(.largeTitle)
        .foregroundColor(.orange)
      Text("文档加载失败").font(.headline)
      Text(message)
        .font(.footnote)
        .foregroundColor(.secondary)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 32)
      HStack(spacing: 12) {
        Button("重试") {
          Task { await load(docId: currentDocId ?? entry.docId) }
        }
        .buttonStyle(.borderedProminent)

        // 跳转失败时旧正文还在，给一个明确的回退出口
        if payload != nil, !history.isEmpty {
          Button("返回上一篇") { goBackInHistory() }
            .buttonStyle(.bordered)
        }
      }
      .padding(.top, 4)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  // MARK: - 加载

  private func load(docId: String, title: String? = nil, recordHistory: Bool = false) async {
    guard !docId.isEmpty else {
      errorText = "文档 ID 为空"
      isLoading = false
      return
    }

    isLoading = true
    errorText = nil

    do {
      let loaded = try await state.loadDocument(docId: docId, fallbackTitle: title ?? entry.title)
      if recordHistory, let previous = currentDocId, !previous.isEmpty, previous != docId {
        history.append((id: previous, title: currentTitle))
      }
      payload = loaded
      currentDocId = docId
      currentTitle = loaded.title.isEmpty ? (title ?? entry.title) : loaded.title
      // 就地跳转后当前文档变了，阅读进度必须跟上，否则「继续阅读」会指向刚才那篇。
      // 此时闸门关着（阅读页在屏），这次写入不会发布——也不会把导航栈弹掉。
      ReadingProgress.shared.markOpened(docId: docId)
    } catch {
      // 失败时保留 payload（便于「返回上一篇」），但 errorText 会让错误页优先显示
      errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    isLoading = false
  }

  private func goBackInHistory() {
    guard let last = history.popLast() else { return }
    Task { await load(docId: last.id, title: last.title, recordHistory: false) }
  }

  // MARK: - 链接

  /// 处理 `siyuan://blocks/<id>` 形式的思源内部链接
  private func handleSiYuanLink(_ href: String) {
    guard let api = state.api, let blockId = Self.blockId(from: href) else { return }

    if blockId == currentDocId { return }

    Task {
      do {
        guard let docId = try await api.documentId(forBlockId: blockId) else {
          showToast("未找到引用目标")
          return
        }
        guard docId != currentDocId else {
          showToast("目标就在当前文档内")
          return
        }
        await load(docId: docId, recordHistory: true)
      } catch {
        showToast("跳转失败：\(error.localizedDescription)")
      }
    }
  }

  private func openExternal(_ href: String) {
    let normalized = href.hasPrefix("//") ? "https:" + href : href
    guard let url = URL(string: normalized), let scheme = url.scheme?.lowercased() else { return }
    // 只放行 http/https，避免 markdown 里的 javascript:/data: 等被直接打开
    guard scheme == "http" || scheme == "https" else {
      showToast("不支持的链接类型")
      return
    }
    UIApplication.shared.open(url)
  }

  private static func blockId(from href: String) -> String? {
    guard let range = href.range(of: "siyuan://blocks/", options: .caseInsensitive) else { return nil }
    var rest = String(href[range.upperBound...])
    // 思源链接常带片段参数：siyuan://blocks/2021-x?focus=1#anchor
    // 不剥掉会导致 SQL 查不到、误报「未找到引用目标」。
    if let cut = rest.firstIndex(where: { $0 == "?" || $0 == "#" }) {
      rest = String(rest[rest.startIndex..<cut])
    }
    rest = rest.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
    rest = rest.removingPercentEncoding ?? rest
    let id = rest.trimmingCharacters(in: .whitespacesAndNewlines)
    return id.isEmpty ? nil : id
  }

  // MARK: - 提示

  private func showToast(_ text: String) {
    withAnimation { toast = text }
    Task {
      try? await Task.sleep(nanoseconds: 1_500_000_000)
      withAnimation { toast = nil }
    }
  }
}
