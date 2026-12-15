import SwiftUI

/// 全文搜索页。
///
/// 从书架顶部的搜索框 push 进来（不是 sheet）：这样搜索结果点进去后，
/// 返回按钮的语义是「回到搜索结果」而不是「关掉搜索」，符合用户预期。
/// 所以这里**不能再包一层 `NavigationView`**，否则会与宿主的导航合并出双导航栏。
@MainActor
struct SearchView: View {
  @EnvironmentObject private var state: AppState

  @State private var keyword = ""
  @State private var blocks: [SearchBlock] = []
  @State private var page = 1
  @State private var pageCount = 0
  @State private var matchedBlocks = 0
  @State private var matchedDocs = 0
  @State private var isSearching = false
  @State private var errorText: String?
  @State private var hasSearched = false
  /// 每次发起新搜索都递增；回来的结果只有在代数匹配时才落地，
  /// 否则「快速改关键词」会让先发后至的旧结果覆盖新结果。
  @State private var searchToken = 0
  /// 同样的恒定链接：结果行在 `List` 里，点进阅读页后 `onAppear` 写阅读进度
  /// 会让 `List` 重绘，`NavigationLink` 身份一变就被弹回搜索页（问题 #4）。
  @State private var route: ReaderEntry?
  /// 页面顶边在屏幕上的实际 y。`TopBar` 用它算要补多少状态栏高度。
  @State private var pageTop: CGFloat = WindowSafeArea.topInset
  @FocusState private var focused: Bool

  var body: some View {
    VStack(spacing: 0) {
      TopBar(title: "搜索", pageTop: pageTop)

      // `searchBar` 自带左右边距（它是从旧结构搬过来的），这里不再叠一层。
      searchBar

      if isSearching && blocks.isEmpty {
        Spacer()
        ProgressView("搜索中…")
        Spacer()
      } else if let errorText, blocks.isEmpty {
        // 只在「一条结果都没有」时用整页报错；
        // 否则（翻页失败）会把已经看到的结果全部清掉。
        Spacer()
        VStack(spacing: 10) {
          Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundColor(.orange)
          Text(errorText).font(.footnote).multilineTextAlignment(.center).padding(.horizontal, 32)
          Button("重试") { Task { await startSearch() } }
            .buttonStyle(.bordered)
        }
        Spacer()
      } else if hasSearched && blocks.isEmpty {
        Spacer()
        VStack(spacing: 10) {
          Image(systemName: "doc.text.magnifyingglass").font(.largeTitle).foregroundColor(.secondary)
          Text("没有找到「\(keyword)」").foregroundColor(.secondary)
        }
        Spacer()
      } else if !hasSearched {
        Spacer()
        VStack(spacing: 10) {
          Image(systemName: "magnifyingglass").font(.largeTitle).foregroundColor(.secondary)
          Text("在全部笔记本中搜索").foregroundColor(.secondary)
        }
        Spacer()
      } else {
        List {
          Section {
            ForEach(blocks) { block in
              Button {
                focused = false
                route = ReaderEntry(docId: block.documentId, title: block.displayTitle)
              } label: {
                resultRow(block)
              }
              .buttonStyle(.plain)
            }
          } header: {
            Text("命中 \(matchedBlocks) 处 / \(matchedDocs) 个文档")
          } footer: {
            if let errorText {
              Text(errorText).foregroundColor(.orange)
            }
          }

          if page < pageCount {
            Button {
              Task { await loadMore() }
            } label: {
              HStack {
                Spacer()
                if isSearching { ProgressView().scaleEffect(0.85) }
                Text(isSearching ? "加载中…" : "加载更多（\(page)/\(pageCount)）")
                Spacer()
              }
              .font(.footnote)
            }
            .disabled(isSearching)
          }
        }
        .listStyle(.insetGrouped)
      }
    }
    .measurePageTop { pageTop = $0 }
    .background(Palette.canvas.ignoresSafeArea())
    .pushDestination($route) { entry in
      ReaderView(entry: entry)
    }
    // 栈内每一层都不要系统导航栏，理由见 `TopBar` 的注释（§12.12）。
    .navigationBarHidden(true)
    .enablesSwipeBack()
    .hidesTabBar()
    // 进来直接唤起键盘：用户点搜索框就是为了打字，多一次点击没有理由
    .onAppear { focused = true }
  }

  private var searchBar: some View {
    HStack(spacing: 8) {
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass")
          .foregroundColor(Palette.textTertiary)
          .font(.system(size: 13))
        TextField("搜索全部笔记本", text: $keyword)
          .font(Typo.body)
          .foregroundColor(Palette.textPrimary)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled(true)
          .submitLabel(.search)
          .focused($focused)
          .onSubmit { Task { await startSearch() } }
        if !keyword.isEmpty {
          Button { keyword = ""; blocks = []; hasSearched = false } label: {
            Image(systemName: "xmark.circle.fill")
              .foregroundColor(Palette.textTertiary)
          }
        }
      }
      .padding(.horizontal, 12)
      .frame(height: Metric.searchBarHeight)
      .background(Palette.surfaceMuted, in: Capsule())

      Button {
        focused = false
        Task { await startSearch() }
      } label: {
        Text("搜索")
          .font(.system(size: 15, weight: .medium))
          .foregroundColor(isSearchEnabled ? Palette.accent : Palette.textTertiary)
      }
      .disabled(!isSearchEnabled)
    }
    .padding(.horizontal, Metric.sideMargin)
    .padding(.vertical, 10)
  }

  private var isSearchEnabled: Bool {
    !keyword.trimmingCharacters(in: .whitespaces).isEmpty && !isSearching
  }

  private func resultRow(_ block: SearchBlock) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(block.highlighted)
        .font(Typo.body)
        .foregroundColor(Palette.textPrimary)
        .lineLimit(4)
        .fixedSize(horizontal: false, vertical: true)

      if let path = block.hPath, !path.isEmpty {
        Text(path)
          .font(Typo.caption)
          .foregroundColor(Palette.textTertiary)
          .lineLimit(1)
      }
    }
    .padding(.vertical, 3)
  }

  @MainActor
  private func startSearch() async {
    let term = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !term.isEmpty, let api = state.api else { return }

    searchToken &+= 1
    let token = searchToken

    isSearching = true
    errorText = nil
    hasSearched = true
    blocks = []
    page = 1

    do {
      let result = try await api.fullTextSearch(keyword: term, page: 1)
      guard token == searchToken else { return }
      blocks = result.blocks
      pageCount = max(result.pageCount, 1)
      matchedBlocks = result.matchedBlockCount
      matchedDocs = result.matchedRootCount
    } catch {
      guard token == searchToken else { return }
      errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
    if token == searchToken { isSearching = false }
  }

  @MainActor
  private func loadMore() async {
    guard let api = state.api, page < pageCount else { return }
    let term = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !term.isEmpty else { return }

    let token = searchToken
    isSearching = true
    do {
      let result = try await api.fullTextSearch(keyword: term, page: page + 1)
      guard token == searchToken else { return }
      page += 1
      blocks.append(contentsOf: result.blocks)
      pageCount = max(result.pageCount, 1)
      errorText = nil
    } catch {
      guard token == searchToken else { return }
      errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
    if token == searchToken { isSearching = false }
  }
}
