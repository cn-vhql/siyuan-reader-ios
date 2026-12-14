import SwiftUI

/// 单笔记本的文档目录。
///
/// 目录树用「扁平化 + 手动缩进」实现，而不是 `DisclosureGroup`：
/// iOS 15 上把 `NavigationLink` 塞进 `DisclosureGroup` 的 label 里点击行为不稳定，
/// 扁平化后每行都是普通 `List` 行，展开/收起与跳转互不干扰。
@MainActor
struct DocListView: View {
  @EnvironmentObject private var state: AppState
  let notebook: Notebook

  @StateObject private var store: DocTreeStore
  @State private var errorText: String?

  init(notebook: Notebook) {
    self.notebook = notebook
    // DocTreeStore 是 @MainActor 类型，必须在同样被隔离的初始化器里构造
    _store = StateObject(wrappedValue: DocTreeStore())
  }

  var body: some View {
    Group {
      if store.isLoadingRoot && store.rows.isEmpty {
        ProgressView("加载目录…")
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if let errorText, store.rows.isEmpty {
        VStack(spacing: 12) {
          Image(systemName: "exclamationmark.triangle")
            .font(.largeTitle).foregroundColor(.orange)
          Text("目录加载失败").font(.headline)
          Text(errorText).font(.footnote).foregroundColor(.secondary)
            .multilineTextAlignment(.center).padding(.horizontal, 32)
          Button("重试") { Task { await load() } }
        }
        .padding()
      } else if store.rows.isEmpty {
        VStack(spacing: 10) {
          Image(systemName: "tray").font(.largeTitle).foregroundColor(.secondary)
          Text("这个笔记本还没有文档").foregroundColor(.secondary)
        }
      } else {
        List(store.rows) { row in
          DocRowView(row: row, store: store)
        }
        .listStyle(.plain)
        .refreshable { await load() }
      }
    }
    .navigationTitle(notebook.name)
    .navigationBarTitleDisplayMode(.inline)
    .task {
      if store.rows.isEmpty { await load() }
    }
  }

  @MainActor
  private func load() async {
    guard let api = state.api else { return }
    errorText = nil
    do {
      try await store.loadRoot(api: api, notebookId: notebook.id)
    } catch {
      errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
  }
}

// MARK: - 扁平化后的行

struct DocTreeRow: Identifiable {
  let node: DocNode
  let depth: Int

  var id: String { node.id }
}

// MARK: - 目录树状态

@MainActor
final class DocTreeStore: ObservableObject {
  @Published private(set) var rows: [DocTreeRow] = []
  @Published private(set) var isLoadingRoot = false
  /// 正在加载子节点的节点 id，用于行内转圈
  @Published private(set) var loadingIds: Set<String> = []
  @Published private(set) var errors: [String: String] = [:]

  private var roots: [DocNode] = []
  private var notebookId = ""
  var api: SiYuanAPI?

  func loadRoot(api: SiYuanAPI, notebookId: String) async throws {
    self.api = api
    self.notebookId = notebookId
    isLoadingRoot = true
    defer { isLoadingRoot = false }

    let entries = try await api.listDocs(notebookId: notebookId, path: "/")
    roots = entries.map { DocNode(entry: $0, notebookId: notebookId) }
    rebuild()
  }

  func toggle(_ node: DocNode) {
    if node.expanded {
      node.expanded = false
      rebuild()
      return
    }

    node.expanded = true
    rebuild()

    // 已有请求在飞时直接返回，否则连点两次会发两个相同请求，
    // 后回来的那个会用旧数据覆盖（同时 loadingIds 计数也会错乱）。
    guard node.hasChildren, node.children.isEmpty, !loadingIds.contains(node.id), let api else { return }
    loadingIds.insert(node.id)
    errors[node.id] = nil

    Task {
      do {
        let entries = try await api.listDocs(notebookId: node.notebookId, path: node.path)
        node.children = entries.map { DocNode(entry: $0, notebookId: node.notebookId) }
      } catch {
        errors[node.id] = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        node.expanded = false
      }
      loadingIds.remove(node.id)
      rebuild()
    }
  }

  private func rebuild() {
    var flat: [DocTreeRow] = []

    func walk(_ nodes: [DocNode], depth: Int) {
      for node in nodes {
        flat.append(DocTreeRow(node: node, depth: depth))
        if node.expanded && !node.children.isEmpty {
          walk(node.children, depth: depth + 1)
        }
      }
    }

    walk(roots, depth: 0)
    rows = flat
  }
}

// MARK: - 行视图

@MainActor
struct DocRowView: View {
  let row: DocTreeRow
  @ObservedObject var store: DocTreeStore
  private let node: DocNode

  init(row: DocTreeRow, store: DocTreeStore) {
    self.row = row
    self.store = store
    self.node = row.node
  }

  var body: some View {
    HStack(spacing: 0) {
      // 展开按钮（仅对有子文档的节点显示，占位保证左对齐一致）
      Button {
        store.toggle(node)
      } label: {
        ZStack {
          if node.hasChildren {
            if store.loadingIds.contains(node.id) {
              ProgressView().scaleEffect(0.7)
            } else {
              Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundColor(.secondary)
                .rotationEffect(.degrees(node.expanded ? 90 : 0))
            }
          }
        }
        .frame(width: 26, height: 30)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(!node.hasChildren)

      NavigationLink {
        ReaderView(entry: ReaderEntry(node: node))
      } label: {
        VStack(alignment: .leading, spacing: 2) {
          Text(node.title)
            .font(.body)
            .lineLimit(2)
          if let updated = node.updatedLabel, !updated.isEmpty {
            Text(updated).font(.caption2).foregroundColor(.secondary)
          }
          if let message = store.errors[node.id] {
            Text(message).font(.caption2).foregroundColor(.red)
          }
        }
        .padding(.vertical, 4)
      }
    }
    .padding(.leading, CGFloat(row.depth) * 16)
  }
}

/// 统一的阅读目标，让目录树与搜索结果共用 ReaderView
struct ReaderEntry: Hashable, Identifiable {
  let docId: String
  let title: String

  var id: String { docId }

  init(node: DocNode) {
    self.docId = node.id
    self.title = node.title
  }

  init(docId: String, title: String) {
    self.docId = docId
    self.title = title
  }
}
