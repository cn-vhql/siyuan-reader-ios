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
  /// 同目录下的下一篇。由 `ShelfStore.shared` 的树算一次快照，不订阅它。
  @State private var nextEntry: ReaderEntry?
  /// 正文末尾的「相关内容」。同样只取一次快照，不订阅 store。
  @State private var related: [RelatedDoc] = []

  /// 本次阅读开始时刻。放 @State 而非 ReadingProgress，因为它是**这个视图**的会话。
  @State private var sessionStart: Date?
  /// 页面顶边在屏幕上的实际 y。`TopBar` 用它算要补多少状态栏高度。
  @State private var pageTop: CGFloat = WindowSafeArea.topInset

  var body: some View {
    // 顶栏自绘（`TopBar`）。阅读页是全 App 最不该被系统导航栏干扰的一页：
    // 正文从栏下第一像素开始铺纸色，栏的位置一旦由系统摆错，整页就错位。
    VStack(spacing: 0) {
      TopBar(title: currentTitle.isEmpty ? entry.title : currentTitle, pageTop: pageTop) {
        menu
      }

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
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .measurePageTop { pageTop = $0 }
    // 栈内每一层都不要系统导航栏，理由见 `TopBar` 的注释（§12.12）。
    .navigationBarHidden(true)
    .enablesSwipeBack()
    .hidesTabBar()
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

  /// 右上角菜单。以前是 `ToolbarItem`；顶栏自绘之后就是一个普通 `Menu`，
  /// 内容不变（少了一个"系统栏位置"的变量）。
  private var menu: some View {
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
        .font(.system(size: 17))
        .foregroundColor(Palette.textPrimary)
        .frame(width: 40, height: 44)
        .contentShape(Rectangle())
    }
  }

  /// 「下一篇」条的高度。Swift 侧布局与 JS 侧底部留白必须用同一个数，
  /// 否则会出现「最后一行被条遮住」或「条下面多一截空白」。
  private static let nextBarHeight: CGFloat = 52

  private func readerContent(api: SiYuanAPI, payload: ReaderPayload) -> some View {
    // `GeometryReader` 只干一件事：**坐庄转屏**。
    //
    // 底部要留多少（`homeInset`）读的是 **window 的屏幕级安全区**
    // （`WindowSafeArea.bottomInset` = 家指示条高度：竖屏 34 / 横屏 21 / SE 0）。
    // 页面本身铺满屏、底部栏已隐藏，所以这里只剩家指示条要躲。
    // 读 window 而不是 `geo.safeAreaInsets`：外层已经 `ignoresSafeArea(.bottom)`，
    // 那里的 insets 会被归零，拿不到真实值。
    //
    // 那为什么还要 `GeometryReader`：SwiftUI 不会因为安全区变化就重算 body，
    // 而窗口尺寸变了它一定会——这就是转屏后重新读一次 `windowBottomInset` 的时机。
    // 内容不使用 geo 给的尺寸：`ZStack` 里的 `Color` 自己填满 proposed size。
    GeometryReader { _ in
      let homeInset = WindowSafeArea.bottomInset
      let contentInset = homeInset + (nextEntry == nil ? 0 : Self.nextBarHeight)

      ZStack(alignment: .top) {
        // 纸色铺底。正文 webView 不再自己 `ignoresSafeArea`：
        // 父层已经铺到底了，它跟着铺到底即可，平色纸就一直延伸到
        // 家指示条下面，暗色下也不会在「下一篇」条下方露一条黑。
        //
        // webView 自身**不给底部 padding**：让位全交给 JS 的 `body { padding-bottom }`。
        // 两边都留会双重留空——正文末尾凭空多出一大段空白。
        Palette.paper

        ReaderWebView(
          api: api,
          payload: payload,
          isDark: colorScheme == .dark,
          bottomInset: contentInset,
          onSiYuanLink: handleSiYuanLink,
          onExternalLink: openExternal,
          onPullNext: { goToNext() },
          related: related
        )

        if isLoading {
          ProgressView()
            .padding(8)
            .background(Color(.systemBackground).opacity(0.85), in: Capsule())
            .padding(.top, 8)
        }
      }
      .overlay(alignment: .bottom) {
        if let nextEntry {
          nextDocBar(nextEntry)
            .padding(.bottom, homeInset)
        }
      }
    }
    .ignoresSafeArea(edges: .bottom)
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

  // MARK: - 下一篇

  /// 底部「下一篇」条。
  ///
  /// 只给「同目录」下的下一篇，不跨目录：读完一本书的最后一章不应该跳到
  /// 另一本书的第一章（那会让「下一篇」变成不可预测的传送门）。
  /// 没有下一篇时整条不显示，也就不占高度。
  private func nextDocBar(_ next: ReaderEntry) -> some View {
    Button {
      goToNext()
    } label: {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 1) {
          Text("下一篇")
            .font(.system(size: 11))
            .foregroundColor(Palette.textTertiary)
          Text(next.title)
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(Palette.textPrimary)
            .lineLimit(1)
            .truncationMode(.middle)
        }
        Spacer(minLength: 8)
        Image(systemName: "chevron.forward")
          .font(.system(size: 13, weight: .semibold))
          .foregroundColor(Palette.accent)
      }
      .padding(.horizontal, 16)
      .frame(maxWidth: .infinity)
      .frame(height: Self.nextBarHeight)
      // 用纸色而不是 `surface`：这条紧贴在正文下面，必须和正文同色，
      // 否则底部会出现一条比纸更白（暗色下更亮）的带子，像多了一格 toolbar。
      .background(Palette.paper)
      .overlay(alignment: .top) {
        Rectangle().fill(Palette.hairline).frame(height: Metric.hairlineWidth)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  /// 当前文档在同目录下的下一篇。
  ///
  /// **只读一次 `ShelfStore.shared`，不用 `@ObservedObject`。**
  /// 阅读页在深栈顶端，订一个带 4 个 `@Published` 的 store 等于给自己
  /// 开一条被弹掉的路（同 `ChapterListView` 去掉 `store` 的理由）。
  /// 树只在书架刷新时变，而读文档期间书架不刷新，所以快照足够。
  ///
  /// 跳过容器文档（有子文档但自己没正文）：把它当「下一篇」会进入空白页。
  private static func nextEntry(after docId: String) -> ReaderEntry? {
    let siblings = ShelfStore.shared.siblings(of: docId)
    guard let index = siblings.firstIndex(where: { $0.id == docId }) else { return nil }
    for node in siblings.dropFirst(index + 1) where !node.isContainer {
      return ReaderEntry(node: node)
    }
    return nil
  }

  /// 全书阅读顺序里，当前文档之后还有没有别的可读文档。
  ///
  /// 只在「同级没有下一篇」时才查（见 `goToNext`），所以不影响常规路径的性能。
  private var hasMoreAfterCurrent: Bool {
    guard let id = currentDocId ?? entry.docId as String? else { return false }
    // 书可能有多层：先在每一棵树里找包含它的那本“书”，再用 `toc()` 判断。
    for root in ShelfStore.shared.allRoots {
      guard let hit = root.flatten().first(where: { $0.id == id }) else { continue }
      // 自身就是顶层文档（散篇/整本书）：它没有“后面”
      if hit.id == root.id { return false }
      let ordered = root.toc()
      guard let index = ordered.firstIndex(where: { $0.node.id == id }) else { return false }
      return index < ordered.count - 1
    }
    return false
  }

  private func goToNext() {
    guard let next = nextEntry else {
      // 「下一篇」只走同级（见 `nextEntry` 的注释）。但同级走完不等于全书读完：
      // 有卷的书里，一个卷的最后一节后面还有下一个卷。直接说「已是最后一篇」
      // 会让用户以为读完了，所以这里分两种情况说。
      if hasMoreAfterCurrent {
        showToast("本节已读完，下一章在目录里")
      } else {
        showToast("已是全书的最后一篇")
      }
      return
    }
    Task {
      await load(docId: next.docId, title: next.title, recordHistory: true)
    }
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
      // 放在 `load` 里而不是各个调用点：就地跳转（handleSiYuanLink）、
      // 阅读历史回退、点「下一篇」三条路径都会走这里，一处维护不会漏。
      nextEntry = Self.nextEntry(after: docId)
      // 相关内容同理放在这里。先清空再算：
      // ① 不给上一篇的推荐留在新正文下面（错配比没有更糟）；
      // ② 它是全库相似度计算，可能要几十毫秒，不能挡着正文上屏。
      related = []
      scheduleRelated(for: docId)
      // 就地跳转后当前文档变了，阅读进度必须跟上，否则「继续阅读」会指向刚才那篇。
      // 此时闸门关着（阅读页在屏），这次写入不会发布——也不会把导航栈弹掉。
      ReadingProgress.shared.markOpened(docId: docId)
    } catch {
      // 失败时保留 payload（便于「返回上一篇」），但 errorText 会让错误页优先显示
      errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    isLoading = false
  }

  /// 异步算「相关内容」，算完再交给 WebView。
  ///
  /// 用 `Task.detached` 把 CPU 部分挪出主线程：候选池是 437 篇、
  /// 每篇 400 个 bigram，两两算相似度在主线程上会让刚上屏的正文卡一下
  /// （尤其在老设备上）。`ShelfStore.shared` 与 `RecommendationEngine`
  /// 都是纯值计算，不涉及 UI，detach 出去是安全的。
  ///
  /// 结果回主线程前先核对「当前文档有没有变」：用户在几十毫秒内点走
  /// 是可能的，那时这批推荐已经属于上一篇，写进去就是错配。
  private func scheduleRelated(for docId: String) {
    // ① 主线程：取候选池快照（`ShelfStore` 是 `@MainActor`，只有这里能读它）
    let snapshot = ShelfStore.shared.relatedCandidateSnapshot()
    // ② 后台：纯相似度计算（437 篇 × 每篇 400 个 bigram）
    // ③ 主线程：映射回标题并核对当前文档
    Task {
      let hits = await Task.detached(priority: .utility) {
        ShelfStore.relatedItemIds(in: snapshot, to: docId, limit: 3)
      }.value
      guard currentDocId == docId else { return }
      related = hits.compactMap { hit in
        guard let node = ShelfStore.shared.node(for: hit.id) else { return nil }
        return RelatedDoc(id: hit.id, title: node.title, reason: hit.reason)
      }
    }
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
