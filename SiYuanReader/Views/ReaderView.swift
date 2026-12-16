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
  /// 导航动作。
  ///
  /// 自绘导航栈之后，**每一篇正文就是一个真的页面**：文档内链接、
  /// 「下一篇」都是 `nav.push(.reader(...))`，返回是 `nav.pop()`。
  /// 以前是「就地换正文 + 自记一份 history」，那套东西是为了绕开
  /// iOS 15 `NavigationView` 深栈下弹页的毛病；现在栈由我们自己管，
  /// 每个页面天然保留自己的滚动位置，历史就是个多余的概念。
  @Environment(\.nav) private var nav

  let entry: ReaderEntry

  @State private var payload: ReaderPayload?
  @State private var currentDocId: String?
  @State private var currentTitle: String = ""
  @State private var isLoading = true
  /// 正文可以上屏了吗。
  ///
  /// 只在「本页是被 push 进来的」时才有意义：转场动画在跑的时候，WebView 就算
  /// 已经渲染完也不让它出现——它会和 `.transition(.offset(x: 宽))` 同时动，
  /// 等于让 0.30s 的滑入动画和 180ms 的淡入、以及进栈那一下的首次合成
  /// 抢同一个主线程帧。压到转场结束之后再显，手感上就是「滑进来一个骨架页，
  /// 停了就出正文」。
  ///
  /// 被盖住的页（`isTopPage == false`）：也是 `true`，反正不在屏幕上，等是白拖。
  /// 根页（栈空时）同理——那里不存在阅读页。
  @State private var revealBody = false
  @State private var errorText: String?
  @State private var toast: String?
  /// 同目录下的下一篇。由 `ShelfStore.shared` 的树算一次快照，不订阅它。
  @State private var nextEntry: ReaderEntry?
  /// 正文末尾的「相关内容」。同样只取一次快照，不订阅 store。
  @State private var related: [RelatedDoc] = []

  /// 本次阅读开始时刻。放 @State 而非 ReadingProgress，因为它是**这个视图**的会话。
  @State private var sessionStart: Date?

  /// 本页是否在栈顶（`NavStack` 提供）。
  ///
  /// 自绘栈里被盖住的页面不会收到 `onDisappear`，所以「什么时候算在阅读」
  /// 只看这个值：盖住时把这段时长结掉，露出时重新开一段。
  @Environment(\.isTopPage) private var isTopPage

  var body: some View {
    // 顶栏自绘（`TopBar`）。阅读页是全 App 最不该被系统导航栏干扰的一页：
    // 正文从栏下第一像素开始铺纸色，栏的位置一旦由系统摆错，整页就错位。
    VStack(spacing: 0) {
      TopBar(title: currentTitle.isEmpty ? entry.title : currentTitle, onBack: { nav.pop() }) {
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
          // 加载中不给一个居中的 `ProgressView` + 一行字：转场还没播完它就白了、
          // 变成一块比屏幕还窄的居中内容，看起来像「页面没准备好」。
          // 用纸色打底的骨架条，宽度、行距、段落间距和真实正文同一套节奏，
          // 于是转场结束时它只是一个「轻到几乎看不出在变」的衔接。
          ReaderSkeleton()
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    // 同上：忽略系统 top，`TopBar` 按屏幕真值补回。
    .ignoresTopSafeAreaForTopBar()
    // 侧滑：正文渲染出来之后交给 JS（`reader.js` 的「侧滑返回」→ `onSwipeBack`）；
    // 加载中 / 错误页 / 正文还没露面（`revealBody == false`，WebView 尚未创建）
    // 都没有 JS 可接，那边由原生手势接。
    // 注意本页在 `NavStackHost` 里被标为「不接原生侧滑」（`allowsInteractivePop`），
    // 所以这里装的手势不会和栈级手势重复触发。
    .enablesSwipeBack(when: !revealBody || errorText != nil) { nav.pop() }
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
      let id = entry.docId
      currentDocId = id
      currentTitle = entry.title
      await load(docId: id, title: entry.title)
    }
    .onAppear {
      // 打开即记一笔，用来喂书架上的「继续阅读」。
      ReadingProgress.shared.markOpened(docId: currentDocId ?? entry.docId)
      if isTopPage { sessionStart = Date() }

      // 正文什么时候上屏（理由见 `revealBody`）。
      //
      // 一律等转场播完，哪怕是缓存命中：要避开的不是网络，而是
      // 「WebView 首次创建 + 首次合成」这一大块主线程开销正好落在滑入动画里。
      // 缓存命中省掉的是接口往返与重新解析，WebView 那边该建的还是要建。
      if isTopPage {
        Task { await revealAfterTransition() }
      } else {
        revealBody = true
      }
    }
    .onChange(of: isTopPage) { top in
      // 自绘栈里被盖住的页面收不到 `onDisappear`，所以「算不算在阅读」只看这个值。
      if top {
        sessionStart = Date()
      } else {
        closeSession()
      }
    }
    .onDisappear {
      closeSession()
    }
  }

  /// 结掉当前阅读段（不足 3s 的段由 `addReadingTime` 自己丢弃）。
  private func closeSession() {
    if let sessionStart {
      ReadingProgress.shared.addReadingTime(Int(Date().timeIntervalSince(sessionStart)))
    }
    sessionStart = nil
  }

  /// 等 push 转场播完再让正文上屏。
  ///
  /// 时长读 `NavMotion.pushSeconds`：两处必须同源，否则「等动画结束」会等错。
  /// 加一点余量而不是精确相等：`withAnimation` 的时长是「到动画模型结束」，
  /// 实际最后一帧可能晚一两帧。
  private func revealAfterTransition(seconds: Double = NavMotion.pushSeconds + 0.04) async {
    guard !revealBody else { return }
    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    revealBody = true
  }

  // MARK: - 子视图

  /// 右上角菜单。以前是 `ToolbarItem`；顶栏自绘之后就是一个普通 `Menu`。
  ///
  /// 以前这里还有一项「返回上一篇（N）」：那时文档间跳转是就地换正文，
  /// 系统返回只会退回目录，所以得另给一个出口。现在每次跳转都是一个
  /// 真页面，顶栏返回键 / 侧滑就是「上一篇」，这一项没存在的理由了。
  private var menu: some View {
    Menu {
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
        Task { await load(docId: currentDocId ?? entry.docId, forceReload: true) }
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
      // 底部只让出家指示条：「下一篇」已经放进正文流末尾（见 `reader.js`
      // 的「文末模块」），不再需要为悬浮条预留高度，也就没有「条高算错
      // → 最后一行被遮」这类问题。
      let contentInset = WindowSafeArea.bottomInset

      ZStack(alignment: .top) {
        // 纸色铺底。正文 webView 不再自己 `ignoresSafeArea`：
        // 父层已经铺到底了，它跟着铺到底即可，平色纸就一直延伸到
        // 家指示条下面，暗色下也不会在文末模块下方露一条黑。
        //
        // webView 自身**不给底部 padding**：让位全交给 JS 的 `body { padding-bottom }`。
        // 两边都留会双重留空——正文末尾凭空多出一大段空白。
        Palette.paper

        // 正文晚一拍露面（理由见 `revealBody`），那段时间铺骨架而不是纯白：
        // 纯白在转场末尾会让人以为「页建好了但是空的」。两者都是纸色打底、
        // 同样边距，换过去只是一次很轻的填充变化。
        if revealBody {
          ReaderWebView(
            api: api,
            payload: payload,
            isDark: colorScheme == .dark,
            bottomInset: contentInset,
            onSiYuanLink: handleSiYuanLink,
            onExternalLink: openExternal,
            onPullNext: { goToNext() },
            onSwipeBack: { nav.pop() },
            nextDoc: tailNextDoc,
            related: related
          )
        } else {
          ReaderSkeleton()
        }

        // 骨架/正文在同一个位置切换；`isLoading` 只在缓存刷新这类极短路径下
        // 还会露一下，长了就会和骨架叠在一起显得吵。
        if isLoading, revealBody {
          ProgressView()
            .padding(8)
            .background(Color(.systemBackground).opacity(0.85), in: Capsule())
            .padding(.top, 8)
        }
      }
    }
    .ignoresSafeArea(edges: .bottom)
  }

  private func errorView(_ message: String) -> some View {    VStack(spacing: 12) {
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
      }
      .padding(.top, 4)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  // MARK: - 下一篇

  /// 文末「下一篇」模块要显示的那一条。
  ///
  /// `RelatedDoc` 而不是 `ReaderEntry`：它现在和「相关内容」走同一条通道
  /// （`reader.js` 的同一套 DOM 与样式）。`reason` 留空——文末那块的标题
  /// 已经写着「下一篇」，副标题再重复一遍标题就是噪音。
  private var tailNextDoc: RelatedDoc? {
    guard let nextEntry else { return nil }
    return RelatedDoc(id: nextEntry.docId, title: nextEntry.title, reason: "")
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
    // 真正 push 一页：转场、返回手势、滚动位置都由导航栈管。
    nav.push(.reader(next))
  }

  // MARK: - 加载

  private func load(docId: String, title: String? = nil, forceReload: Bool = false) async {
    guard !docId.isEmpty else {
      errorText = "文档 ID 为空"
      isLoading = false
      return
    }

    isLoading = true
    errorText = nil

    do {
      let loaded = try await state.loadDocument(
        docId: docId,
        fallbackTitle: title ?? entry.title,
        forceReload: forceReload
      )
      payload = loaded
      currentDocId = docId
      currentTitle = loaded.title.isEmpty ? (title ?? entry.title) : loaded.title
      // 放在 `load` 里而不是各个调用点：`task(id:)` 与「重新加载」都会走这里。
      nextEntry = Self.nextEntry(after: docId)
      // 相关内容同理放在这里。先清空再算：
      // ① 不给上一篇的推荐留在新正文下面（错配比没有更糟）；
      // ② 它是全库相似度计算，可能要几十毫秒，不能挡着正文上屏。
      related = []
      scheduleRelated(for: docId)
      ReadingProgress.shared.markOpened(docId: docId)
    } catch {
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
        // 跳过去是一个新页面，标题先用占位：真正的标题在加载完后由 `load` 覆盖。
        nav.push(.reader(ReaderEntry(docId: docId, title: "加载中…")))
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

// MARK: - 加载骨架

/// 正文还没拿到时铺在纸上的骨架条。
///
/// 不用居中的 `ProgressView("加载文档…")`：那一块在转场过程中是**突然出现的一块白**，
/// 而且居中内容的总宽比正文窄很多，视觉上像「页面没建好」。
/// 骨架条按正文的排版节奏铺开，颜色只比纸深一档，于是它读起来就是
/// 「这张纸上还没写字」，而不是「另一块东西」。
///
/// **与 `webassets/index.html` 里的 `.skeleton` 逐行一致**（同一个行数、同一个宽度
/// 序列、同一个 22/11/13 节奏）：整个加载过程是「原生骨架 → WebView 骨架 → 正文」
/// 三阶段，三次切换只换颜色、不换版式，所以看不到跳。
/// 改任何一边都要同步改另一边。
///
/// 不做闪烁动画：iOS 15 上同时跑转场 + WebView 首次合成时，任何额外动画
/// 都在抢帧；静态骨架反而更安静。
private struct ReaderSkeleton: View {
  var body: some View {
    ZStack(alignment: .top) {
      Palette.paper

      VStack(alignment: .leading, spacing: 11) {
        // 首行当标题：更短、更粗一点
        bar(width: 0.52, height: 22)
          .padding(.bottom, 11)

        ForEach(Array(Self.paragraphs.enumerated()), id: \.offset) { _, widths in
          VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(widths.enumerated()), id: \.offset) { _, width in
              bar(width: width, height: 13)
            }
          }
          .padding(.bottom, 11)
        }
      }
      // 和 `app.css` 的 `body { padding: 18px 20px }` 同一套边距，
      // 转场结束时骨架与正文的左右边缘对齐。
      .padding(.horizontal, 20)
      .padding(.top, 18)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  /// 一根条。宽度用 `scaleEffect` 而不是 `frame`：\*.frame(width:)* 需要先知道容器宽，
  /// 而这里只需要「占满可用宽度 × 比例」，缩放相对最省事。
  private func bar(width: Double, height: CGFloat) -> some View {
    RoundedRectangle(cornerRadius: 4, style: .continuous)
      .fill(Palette.textPrimary.opacity(0.06))
      .frame(height: height)
      .frame(maxWidth: .infinity, alignment: .leading)
      .scaleEffect(x: CGFloat(width), anchor: .leading)
  }

  /// 每段里各行的宽度比例。固定值不随机：骨架换一遍形状会闪，固定节奏反而稳。
  /// 末行短、中间行长，右边缘参差才像真文字。
  /// ⚠️ 与 `index.html` 中 `.skeleton` 的 `i` 序列一一对应。
  private static let paragraphs: [[Double]] = [
    [0.96, 0.96, 0.62],
    [0.96, 0.96, 0.96, 0.45],
    [0.96, 0.68],
    [0.96, 0.96, 0.96, 0.52],
    [0.96, 0.96, 0.58]
  ]
}
