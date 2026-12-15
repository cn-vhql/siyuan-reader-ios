import SwiftUI

/// 只有两个 tab：书架 / 我。
///
/// 搜索不占 tab——首页顶部就有搜索框（参考图也是这个结构）。
/// 少一个 tab 的价值：tab bar 上每格从 130pt 变成 195pt，图标和文字都更从容，
/// 而搜索这种「一天用一次」的功能不值得占掉常驻的六分之一屏宽。
@MainActor
struct MainView: View {
  var body: some View {
    TabView {
      ShelfView()
        .tabItem { Label("书架", systemImage: "books.vertical.fill") }

      MeView()
        .tabItem { Label("我", systemImage: "person.crop.circle") }
    }
    .tint(Palette.accent)
    // iOS 16+ 的 tab bar 默认是**半透明**的（iOS 26 起还是玻璃材质），
    // 内容会从它底下穿过去——滚动的最后一行正好压在 tab 上，看起来就像
    // 「tab 被内容遮住了」。`BarAppearance` 里的 UIKit 外观代理对这种新渲染
    // 不再完全生效（尤其 iOS 26），所以必须在这里再声明一次：
    // 背景**显式为不透明色**，日志/正文都不允许浸到 tab 上。
    //
    // 两行缺一不可：`.visible` 让背景带存在（否则滚动边缘时它会被隐去），
    // `.toolbarBackground(color,…)` 把颜色从玻璃换成画布同系的实色。
    .modifier(OpaqueTabBarBackground())
  }
}

/// 把 tab bar 背景钉成不透明实色（仅 iOS 16+ 有这些 API）。
///
/// iOS 15 不需要：那里 `BarAppearance.apply()` 设的 `UITabBarAppearance`
/// 就是唯一渲染路径，内容本来就穿不过去。
private struct OpaqueTabBarBackground: ViewModifier {
  func body(content: Content) -> some View {
    if #available(iOS 16.0, *) {
      content
        .toolbarBackground(Palette.tabBar, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
    } else {
      content
    }
  }
}

// MARK: - 我

/// 「我」页：把统计、服务器信息、设置合成一页。
///
/// 数据全部来自 `ReadingProgress`（纯本地），不发请求——
/// 打开这个页面永远是瞬时的，这也是它唯一值得存在的理由。
@MainActor
struct MeView: View {
  @EnvironmentObject private var state: AppState
  @StateObject private var progress = ReadingProgress.shared
  @State private var showSettings = false

  var body: some View {
    NavigationView {
      ZStack {
        Palette.canvas.ignoresSafeArea()

        ScrollView {
          VStack(spacing: 0) {
            statsBlock
            libraryBlock
            aboutBlock
          }
          .padding(.bottom, 30)
        }
      }
      .navigationTitle("我")
      .navigationBarTitleDisplayMode(.large)
      .sheet(isPresented: $showSettings) {
        SettingsView().environmentObject(state)
      }
      // 同 `ShelfView`：自己也在盯统计，被 push 盖住时要把闸门关上。
      .tracksReadingProgress()
    }
    .navigationViewStyle(.stack)
  }

  // MARK: - 统计

  private var statsBlock: some View {
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        statColumn(label: "本月阅读", value: "\(progress.monthlyDocCount)", unit: "篇")
        divider
        statColumn(label: "本周时长", value: "\(max(progress.weekSeconds / 60, 0))", unit: "分钟")
        divider
        statColumn(label: "连续天数", value: "\(progress.streakDays)", unit: "天")
      }
      .padding(.vertical, 22)

      // 30 天柱图放在同一张卡里，而不是浮在灰底上——
      // 它是这组数字的注脚，不是独立一块内容。
      MiniBars(values: progress.monthDailySeconds)
        .padding(.horizontal, 18)
        .padding(.bottom, 18)
    }
    .background(Palette.surface, in: RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous))
    .padding(.horizontal, Metric.sideMargin)
    .padding(.top, 8)
  }

  private func statColumn(label: String, value: String, unit: String) -> some View {
    VStack(spacing: 4) {
      Text(label)
        .font(.system(size: 12))
        .foregroundColor(Palette.textSecondary)
      HStack(alignment: .lastTextBaseline, spacing: 3) {
        Text(value)
          .font(.system(size: 26, weight: .semibold, design: .serif))
          .foregroundColor(Palette.textPrimary)
          .monospacedDigit()
        Text(unit)
          .font(.system(size: 12))
          .foregroundColor(Palette.textTertiary)
      }
    }
    .frame(maxWidth: .infinity)
  }

  private var divider: some View {
    Rectangle()
      .fill(Palette.hairline)
      .frame(width: Metric.hairlineWidth, height: 34)
  }

  // MARK: - 资料库

  private var libraryBlock: some View {
    VStack(spacing: 0) {
      SectionHeader(title: "资料库", caption: nil)
        .padding(.horizontal, Metric.sideMargin)
        .padding(.top, 28)
        .padding(.bottom, 12)

      VStack(spacing: 0) {
        if let server = state.server {
          infoRow(icon: "server.rack", title: "服务器", value: server.hostLabel)
          rowDivider
        }
        infoRow(icon: "books.vertical", title: "笔记本", value: "\(state.notebooks.count) 个")
        rowDivider
        Button { showSettings = true } label: {
          infoRow(icon: "gearshape", title: "设置", value: nil, showsChevron: true)
        }
        .buttonStyle(.plain)
      }
      .background(Palette.surface, in: RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous))
      .padding(.horizontal, Metric.sideMargin)
    }
  }

  // MARK: - 关于

  private var aboutBlock: some View {
    VStack(spacing: 6) {
      Text("思源阅读 · 只读客户端")
        .font(.system(size: 12))
        .foregroundColor(Palette.textTertiary)
      Text("所有内容来自你自己的思源服务器")
        .font(.system(size: 11))
        .foregroundColor(Palette.textTertiary)
    }
    .frame(maxWidth: .infinity)
    .padding(.top, 34)
  }

  // MARK: - 行

  private func infoRow(
    icon: String,
    title: String,
    value: String?,
    showsChevron: Bool = false
  ) -> some View {
    HStack(spacing: 12) {
      Image(systemName: icon)
        .font(.system(size: 14))
        .foregroundColor(Palette.textSecondary)
        .frame(width: 20)
      Text(title)
        .font(Typo.body)
        .foregroundColor(Palette.textPrimary)
      Spacer(minLength: 8)
      if let value {
        Text(value)
          .font(Typo.caption)
          .foregroundColor(Palette.textTertiary)
          .lineLimit(1)
          .truncationMode(.middle)
      }
      if showsChevron {
        Image(systemName: "chevron.right")
          .font(.system(size: 11, weight: .semibold))
          .foregroundColor(Palette.textTertiary)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 14)
    .contentShape(Rectangle())
  }

  private var rowDivider: some View {
    Rectangle()
      .fill(Palette.hairline)
      .frame(height: Metric.hairlineWidth)
      .padding(.leading, 46)
  }
}
