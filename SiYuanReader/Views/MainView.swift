import SwiftUI

@MainActor
struct MainView: View {
  var body: some View {
    TabView {
      NotebooksView()
        .tabItem { Label("笔记本", systemImage: "books.vertical") }

      SearchView()
        .tabItem { Label("搜索", systemImage: "magnifyingglass") }
    }
  }
}

// MARK: - 笔记本列表

@MainActor
struct NotebooksView: View {
  @EnvironmentObject private var state: AppState
  @State private var showSettings = false
  @State private var errorText: String?

  var body: some View {
    NavigationView {
      List {
        if let errorText {
          Section {
            VStack(alignment: .leading, spacing: 6) {
              Text("加载失败").font(.subheadline.weight(.semibold))
              Text(errorText).font(.footnote).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
              Button("重试") { Task { await reload() } }
                .font(.footnote)
            }
            .padding(.vertical, 4)
          }
        }

        if state.isLoadingNotebooks && state.notebooks.isEmpty {
          Section {
            HStack(spacing: 10) {
              ProgressView()
              Text("读取笔记本…").font(.footnote).foregroundColor(.secondary)
            }
          }
        }

        if !state.notebooks.isEmpty {
          Section {
            ForEach(state.notebooks) { notebook in
              NavigationLink {
                DocListView(notebook: notebook)
              } label: {
                HStack(spacing: 12) {
                  Image(systemName: notebook.icon?.isEmpty == false ? "square.grid.2x2" : "book.closed")
                    .frame(width: 26)
                    .foregroundColor(.accentColor)
                  Text(notebook.name)
                  Spacer()
                }
                .padding(.vertical, 4)
              }
            }
          } header: {
            Text("\(state.notebooks.count) 个笔记本")
          } footer: {
            if let server = state.server {
              Text(server.hostLabel).font(.caption2)
            }
          }
        }
      }
      .listStyle(.insetGrouped)
      .navigationTitle("思源阅读")
      .toolbar {
        ToolbarItem(placement: .navigationBarLeading) {
          Button {
            Task { await reload() }
          } label: {
            Image(systemName: "arrow.clockwise")
          }
          .disabled(state.isLoadingNotebooks)
        }
        ToolbarItem(placement: .navigationBarTrailing) {
          Button { showSettings = true } label: {
            Image(systemName: "ellipsis.circle")
          }
        }
      }
      .refreshable { await reload() }
      .sheet(isPresented: $showSettings) {
        SettingsView().environmentObject(state)
      }
      .task {
        if state.notebooks.isEmpty { await reload() }
      }
    }
    .navigationViewStyle(.stack)
  }

  @MainActor
  private func reload() async {
    await state.loadNotebooks()
    errorText = state.notebooks.isEmpty ? state.lastError : nil
  }
}
