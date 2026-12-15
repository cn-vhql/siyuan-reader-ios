import SwiftUI

// MARK: - 搜索框

/// 胶囊搜索框。视觉上是个按钮（不可编辑），点击后推出真正的搜索页。
/// 参考图的搜索框就是这么用的——首页不承担输入，只承担入口。
struct ShelfSearchField: View {
  let placeholder: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 15, weight: .medium))
          .foregroundColor(Palette.textSecondary)
        Text(placeholder)
          .font(.system(size: 15))
          .foregroundColor(Palette.textSecondary)
          .lineLimit(1)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 12)
      .frame(height: Metric.searchBarHeight)
      .background(Palette.surfaceMuted, in: Capsule())
    }
    .buttonStyle(.plain)
  }
}

// MARK: - 筛选 chip

/// 白胶囊，无边框、无阴影。选中态整块变强调蓝 + 白字。
///
/// 参考图的 chip 带一个「>」表示会跳转；我们这里是筛选，选中态更合适，
/// 但保留它的尺寸（高 34）、间距（10）和圆角（全圆角）。
struct FilterChip: View {
  let title: String
  let isSelected: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
        .foregroundColor(isSelected ? .white : Palette.textSecondary)
        .padding(.horizontal, 15)
        .frame(height: Metric.chipHeight)
        .background(isSelected ? Palette.accent : Palette.surface, in: Capsule())
    }
    .buttonStyle(.plain)
  }
}

struct FilterChipRow<Item: Identifiable>: View {
  let items: [Item]
  let title: (Item) -> String
  let selected: Item?
  let onSelect: (Item) -> Void

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: Metric.chipSpacing) {
        ForEach(items) { item in
          FilterChip(
            title: title(item),
            isSelected: selected?.id == item.id,
            action: { onSelect(item) }
          )
        }
      }
      .padding(.horizontal, Metric.sideMargin)
      .padding(.vertical, 2)   // 给选中态的胶囊留出不被裁切的余量
    }
  }
}

// MARK: - 统计卡

/// 白卡 + 灰标签 + 大数字 + 底部迷你柱图。
/// 高 109、圆角 12、内边距 14 全部来自实测。
struct StatCard<Footer: View>: View {
  let label: String
  let value: String
  let unit: String
  @ViewBuilder var footer: () -> Footer

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(label)
        .font(.system(size: 12))
        .foregroundColor(Palette.textSecondary)

      Spacer(minLength: 4)

      HStack(alignment: .firstTextBaseline, spacing: 3) {
        Text(value)
          .font(.system(size: 28, weight: .semibold))
          .foregroundColor(Palette.textPrimary)
          .monospacedDigit()
        Text(unit)
          .font(.system(size: 12))
          .foregroundColor(Palette.textPrimary)
      }

      Spacer(minLength: 8)

      footer()
    }
    .padding(14)
    .frame(width: 142, height: Metric.statCardHeight, alignment: .leading)
    .background(Palette.surface, in: RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous))
  }
}

/// 迷你柱图。参考图里是占位竖线，这里画真实数据。
/// 柱宽 2、间距 2——这个密度在 142pt 宽里正好 30 天。
struct MiniBars: View {
  let values: [Double]

  var body: some View {
    GeometryReader { geo in
      let count = max(values.count, 1)
      let gap: CGFloat = 2
      let barWidth = max((geo.size.width - gap * CGFloat(count - 1)) / CGFloat(count), 1)
      let peak = max(values.max() ?? 0, 1)

      HStack(alignment: .bottom, spacing: gap) {
        ForEach(Array(values.enumerated()), id: \.offset) { _, value in
          Capsule()
            .fill(value > 0 ? Palette.accent.opacity(0.55) : Palette.hairline)
            .frame(width: barWidth, height: max(geo.size.height * CGFloat(value / peak), 2))
        }
      }
      .frame(height: geo.size.height, alignment: .bottom)
    }
    .frame(height: 22)
  }
}

/// 一周圆点（参考图的「一二三四五六日」）
struct WeekDots: View {
  /// 7 个布尔：今天往前数 7 天是否有阅读
  let active: [Bool]

  private let labels = ["一", "二", "三", "四", "五", "六", "日"]

  var body: some View {
    HStack(spacing: 4) {
      ForEach(0..<7, id: \.self) { index in
        VStack(spacing: 4) {
          RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(index < active.count && active[index] ? Palette.accent.opacity(0.7) : Palette.hairline)
            .frame(height: 12)
          Text(labels[index])
            .font(.system(size: 9))
            .foregroundColor(Palette.textTertiary)
        }
        .frame(maxWidth: .infinity)
      }
    }
  }
}

// MARK: - 通栏按钮

/// 「换一批」「散篇 N 篇」这类整行按钮。无边框，靠填充色区分。
struct WideButton: View {
  let title: String
  let trailingText: String?
  let centered: Bool
  let action: () -> Void

  init(
    _ title: String,
    trailingText: String? = nil,
    centered: Bool = false,
    action: @escaping () -> Void
  ) {
    self.title = title
    self.trailingText = trailingText
    self.centered = centered
    self.action = action
  }

  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        Text(title)
          .font(.system(size: 15))
          .foregroundColor(centered ? Palette.textPrimary : Palette.textSecondary)
        if let trailingText {
          Text(trailingText)
            .font(.system(size: 13))
            .foregroundColor(Palette.textTertiary)
        }
        if !centered { Spacer(minLength: 0) }
      }
      .padding(.horizontal, 16)
      .frame(maxWidth: .infinity)
      .frame(height: Metric.wideButtonHeight)
      .background(Palette.controlFill, in: RoundedRectangle(cornerRadius: Metric.buttonRadius, style: .continuous))
    }
    .buttonStyle(.plain)
  }
}

// MARK: - 区头

struct SectionHeader: View {
  let title: String
  var caption: String?

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text(title)
        .font(Typo.sectionTitle)
        .foregroundColor(Palette.textPrimary)
      if let caption {
        Text(caption)
          .font(Typo.caption)
          .foregroundColor(Palette.textTertiary)
      }
      Spacer(minLength: 0)
    }
  }
}

// MARK: - 封面

/// 封面样式。
///
/// 按 docId 稳定散列选择，同一篇文档永远同一个样式——
/// 不能随机，否则每次进书架「整墙封面重新洗牌」，用户会以为内容变了。
///
/// 为什么要多种：渐变本身只有 20 组，而「书」有几十本，
/// 单靠渐变区分会导致两本书长得一模一样（实测库里就撞过色）。
/// 换布局比换颜色更能拉开差异，且不影响文字可读性。
enum CoverStyle: Int {
  case plain      // 居中书名
  case topBand    // 顶部色带 + 居中书名
  case watermark  // 首字水印 + 底部书名
  case banner     // 底部色块托住书名
  case emojiHero  // 大 emoji 主视觉

  /// `seed` 复用 FNV 结果，但乘一个质数错开：
  /// 否则封面配色与布局会被同一个下标绑死，出现「同一批颜色总配同一种版式」。
  static func resolved(for book: Book) -> CoverStyle {
    let seed = CoverPalette.index(for: book.id)
    let mixed = (seed &* 7 &+ 3) % 12
    if book.emoji != nil, mixed % 3 == 0 { return .emojiHero }
    let variants: [CoverStyle] = [.plain, .topBand, .watermark, .banner]
    return variants[mixed % variants.count]
  }
}

/// 书的封面（有子文档）。渐变 / emoji / 首字，全部本地生成，零网络。
///
/// 单篇文稿**不走这里**，见 `PaperCover`——两者必须有肉眼可辨的差别，
/// 否则书架上一本书和一篇笔记长得一样，用户没法预期点进去是什么。
///
/// 差别做在三层上，一层都不靠颜色（颜色是随机的，靠它区分等于没区分）：
/// 1. **书脊**：左侧 8pt 压暗条 + 高光细线，这是「实体书」的强符号
/// 2. **厚度**：右侧留 2pt 暗边，让封面像有厚度的物体而不是一张贴纸
/// 3. **角标**：右下角「N 篇」（可读文档总数，容器不计），文稿没有
struct BookCover: View {
  let book: Book

  var body: some View {
    Group {
      if book.kind == .single {
        PaperCover(book: book)
      } else {
        VolumeCover(book: book)
      }
    }
    .frame(maxWidth: .infinity)
    .aspectRatio(1 / Metric.coverAspect, contentMode: .fit)
    .clipShape(RoundedRectangle(cornerRadius: Metric.coverRadius, style: .continuous))
    // 内发光而不是外阴影：外阴影在灰色画布上会显得脏
    .overlay(
      RoundedRectangle(cornerRadius: Metric.coverRadius, style: .continuous)
        .stroke(Color.white.opacity(book.kind == .book ? 0.12 : 0), lineWidth: 1)
    )
    .overlay(alignment: .bottomTrailing) {
      if book.kind == .book, book.descendantCount > 0 {
        // 用可读文档总数，不用直接子节点数：有卷的书里，
        // 卷本身不是一章，写「N 章」会和扉页目录的编号对不上。
        Text("\(book.descendantCount) 篇")
          .font(.system(size: 10, weight: .medium))
          .foregroundColor(.white.opacity(0.85))
          .padding(.horizontal, 5)
          .padding(.vertical, 2)
          .background(Color.black.opacity(0.28), in: Capsule())
          .padding(6)
      }
    }
  }
}

// MARK: - 书（渐变封面）

private struct VolumeCover: View {
  let book: Book

  private var titleChars: Int { book.title.count }
  private var style: CoverStyle { CoverStyle.resolved(for: book) }

  private var titleFont: Font {
    // banner 样式在底部色块里，宽度更充裕，可以放大一档
    if style == .banner {
      return .system(size: titleChars <= 4 ? 15 : 13, weight: .semibold, design: .serif)
    }
    return Typo.coverTitle(chars: titleChars)
  }

  /// 首字。水印样式用它做大字底纹。
  private var initial: String { String(book.title.prefix(1)) }

  var body: some View {
    ZStack {
      // 底纹挂在**背景的 overlay** 上，**不能直接放进 ZStack**。
      //
      // `decorativeMarks` 里的圆是固定 120×120pt，而封面在 3 列网格里只有
      // 约 98.3pt 宽（390 − 2×21.5 − 2×19 = 309，309/3 ≈ 103，推荐区内更窄）。
      // 放进 ZStack 会被当成一个真实子视图参与布局：ZStack 的宽度取子视图最大值，
      // 于是封面被撑到 112pt 以上，压住相邻格子、整排宽窄不一。
      // 实测：只有 watermark 版式（返回 EmptyView）尺寸正确，其余 4 种全部溢出。
      //
      // overlay 只参与绘制不参与测量，圆照旧出血到边缘，格子尺寸回到列宽。
      background
        .overlay(decorativeMarks)
        // 可读性打底。20 组渐变里明度跨度很大——(0x003973, 0xE5E5BE) 的
        // 浅卡其、(0x1F4037, 0x99F2C8) 的薄荷绿，下半张接近白，
        // 白字压上去直接看不见。压一层自上而下 0→20% 的黑，
        // 深浅两端的差距被压平，白字在哪一组上都能读。
        // 不用给文字加 shadow：shadow 会让小字号发糊，
        // 而 scrim 是连续渐变，不改变字形边缘。
        .overlay(
          LinearGradient(
            colors: [Color.black.opacity(0.10), Color.black.opacity(0.30)],
            startPoint: .top,
            endPoint: .bottom
          )
        )
      content
      // 书脊与厚度放在最上层：它们是「这是一本书」的唯一硬信号，
      // 必须盖在所有装饰之上，不能被渐变或大字号首字冲淡。
      spine
    }
  }

  // MARK: 书脊

  /// 左侧书脊 + 右侧厚度。宽度不随封面尺寸变化（封面在 3 列网格里
  /// 只有约 103pt 宽），用固定值比用比例更稳。
  private var spine: some View {
    HStack(spacing: 0) {
      // 书脊：压暗 + 一道高光
      LinearGradient(
        colors: [Color.black.opacity(0.38), Color.black.opacity(0.10), .clear],
        startPoint: .leading,
        endPoint: .trailing
      )
      .frame(width: 9)
      .overlay(alignment: .trailing) {
        Rectangle()
          .fill(Color.white.opacity(0.16))
          .frame(width: 1)
      }
      Spacer(minLength: 0)
      // 右侧厚度：书页的边缘
      LinearGradient(
        colors: [.clear, Color.black.opacity(0.16)],
        startPoint: .leading,
        endPoint: .trailing
      )
      .frame(width: 3)
    }
  }

  // MARK: 布局

  @ViewBuilder
  private var content: some View {
    switch style {
    case .emojiHero:
      VStack(spacing: 6) {
        Text(book.emoji ?? "📖").font(.system(size: 40))
        Text(book.title)
          .font(.system(size: 11.5, weight: .semibold, design: .serif))
          .foregroundColor(Palette.textOnCover.opacity(0.92))
          .lineLimit(2)
          .lineSpacing(1)
          .multilineTextAlignment(.center)
      }
      .padding(.horizontal, 8)

    case .topBand:
      VStack(spacing: 0) {
        Rectangle()
          .fill(Color.black.opacity(0.22))
          .frame(height: 26)
        Spacer(minLength: 0)
        titleText
          .padding(.horizontal, 8)
        Spacer(minLength: 0)
      }

    case .watermark:
      ZStack {
        Text(initial)
          .font(.system(size: 74, weight: .bold, design: .serif))
          .foregroundColor(Color.white.opacity(0.13))
          .offset(x: 0, y: -2)
        VStack {
          Spacer(minLength: 0)
          titleText
            .padding(.horizontal, 8)
          Spacer(minLength: 0)
        }
      }

    case .banner:
      VStack(spacing: 0) {
        Spacer(minLength: 0)
        titleText
          .padding(.horizontal, 8)
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity)
          .background(Color.black.opacity(0.26))
      }

    case .plain:
      titleText
        .padding(.horizontal, 10)
    }
  }

  private var titleText: some View {
    Text(book.title)
      .font(titleFont)
      .tracking(titleChars <= 2 ? 4 : 1)
      .foregroundColor(Palette.textOnCover)
      .lineLimit(style == .banner ? 2 : 3)
      .minimumScaleFactor(0.7)
      .multilineTextAlignment(.center)
  }

  // MARK: 底纹

  /// 极淡的几何纹样。目的不是装饰，是让相邻两本同色系的书不至于糊成一块。
  @ViewBuilder
  private var decorativeMarks: some View {
    switch style {
    case .watermark:
      EmptyView()
    case .topBand:
      VStack {
        Spacer(minLength: 0)
        HStack(spacing: 5) {
          ForEach(0..<3, id: \.self) { _ in
            Circle().fill(Color.white.opacity(0.16)).frame(width: 4, height: 4)
          }
        }
        .padding(.bottom, 8)
      }
    default:
      // 不用 GeometryReader：每个封面都挂一个几何读取器，下拉弹性滚动时
      // 每帧都要重新测量，40 个格子叠加起来就是可感知的卡顿。
      // 封面尺寸变化不大，用固定值 + 比例偏移就够了。
      Circle()
        .stroke(Color.white.opacity(0.07), lineWidth: 14)
        .frame(width: 120, height: 120)
        .offset(x: 34, y: -30)
    }
  }

  @ViewBuilder
  private var background: some View {
    if let colors = book.coverColors, colors.count >= 2 {
      LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    } else {
      CoverPalette.gradient(for: book.id)
    }
  }
}

// MARK: - 文稿（纸面封面）

/// 单篇文稿的封面：纸面 + 稿纸横线 + 顶部色带 + 衬线标题。
///
/// 刻意**不用**渐变：渐变是「书」的语言，一墙渐变里出现几张纸面，
/// 一眼就能分出「这是一本书」和「这是一篇稿子」。
/// 顶部色带取自与书同一套渐变表，所以每篇文稿仍有稳定的个人色。
///
/// ## 上一版为什么丑（三个具体原因，都不是"没调好"）
///
/// 1. **首字用配件色、透明度 0.24**。配件色来自那 20 组手挑渐变，
///    明度跨度极大（`0xE5E5BE` 浅卡其 到 `0x190A05` 近黑）。淡的那一半
///    印在纸上几乎是空白，深的那一半是一坨脏印子——同一排卡片里
///    有的看起来"没做完"、有的像糊了一块墨。锚点色不稳定的元素不能当主视觉。
/// 2. **纯 `Palette.surface` 打底**。白纸贴在灰画布上是一张没有温度的卡片；
///    而"纸"的关键恰恰是它**不是纯白**。
/// 3. **横线是凭感觉摆的**（`padding(.top, 22).padding(.bottom, 26)`），
///    既不与文字基线对齐，也没铺满，读起来像随手的划痕而不是稿纸。
///
/// ## 这一版的做法
///
/// - 纸底 = `surface` + 一层**来自本书配件色的 14% 斜向染色**。
///   染色保证每张都有肉眼可见的差异（不再依赖配件色本身的明度），
///   同时把纯白压成"米色纸"。
/// - 首字改用水墨色（`textPrimary`）6% 的水印，锚在右下角、出血裁切。
///   墨色恒定，所以**每张卡的水印浓淡一致**——差异交给染色层去表达。
/// - 横线按固定 11pt 节奏从色带下面一路铺到纸底，不再手动 padding。
/// - 标题从"只露一个首字"改成**真的把书名写上去**（2–3 行衬线墨字）：
///   这是"标题只能看到前几个字"最直接的解法——封面本身就有 83pt 宽、
///   三行、约 18 个字的容量，白白空着只用首字才是浪费。
private struct PaperCover: View {
  let book: Book

  private var accent: [Color] {
    if let colors = book.coverColors, colors.count >= 2 { return colors }
    let pair = CoverPalette.gradients[CoverPalette.index(for: book.id)]
    return [Color(rgb: pair.from), Color(rgb: pair.to)]
  }

  private var initial: String { String(book.title.prefix(1)) }

  var body: some View {
    // **所有装饰都走 `.overlay`，不进 ZStack。**
    //
    // 这是本项目已经踩过的坑（见 `VolumeCover` 的注释）：ZStack 的尺寸取
    // 所有子视图的最大值，而稿纸横线是「固定 11pt 节奏 × 12 条 = 132pt」的
    // 定高内容——混排小卡的封面只有 116pt 高，ZStack 会被它顶到 132，
    // 于是整块被撑大、再被外层裁掉，标题跟着往下错位。
    // overlay 只参与绘制不参与测量，纸底有多大，装饰就画多大。
    Palette.surface
      .overlay(tint)
      .overlay(ruledLines)
      .overlay(watermark)
      .overlay(alignment: .top) { band }
      .overlay(alignment: .top) { titleBlock }
      .overlay(binding)
      // 裁掉溢出：水印首字与横线都刻意出血到纸边，
      // 不裁会在圆角外露出一圈脏边。`BookCover` 的 `clipShape` 也能裁，
      // 但那是在 `.aspectRatio` 之后、位置已经定好——这里先裁一次更稳。
      .clipped()
      .overlay(
        RoundedRectangle(cornerRadius: Metric.coverRadius, style: .continuous)
          .stroke(Palette.hairline, lineWidth: 1)
      )
  }

  /// 染色层：本书配件色的极淡斜向渐变。
  ///
  /// 这一层是「每张卡都看起来不同」的**全部来源**。上一版靠首字的配件色
  /// 表达差异，但那 20 组渐变明度跨度极大，淡的几乎看不见、深的像墨点。
  /// 压低到 16%→5% 之后，再深的配件色都只是「淡淡的暖调」，
  /// 而差异仍然存在——这才是可控的做法。
  private var tint: some View {
    LinearGradient(
      colors: [accent[0].opacity(0.16), accent[1].opacity(0.05)],
      startPoint: .topLeading,
      endPoint: .bottomTrailing
    )
  }

  /// 水墨首字：恒定墨色，所以每张卡的浓淡一致，锚在右下角出血裁切。
  private var watermark: some View {
    VStack {
      Spacer(minLength: 0)
      HStack {
        Spacer(minLength: 0)
        Text(initial)
          .font(.system(size: 82, weight: .bold, design: .serif))
          .foregroundColor(Palette.textPrimary.opacity(0.06))
          // 往上提一点，让字头落在纸面内、字尾出血——像画在纸上的淡墨。
          .offset(x: 8, y: 10)
      }
    }
  }

  /// 稿纸横线：固定 11pt 节奏，从标题区下面铺到纸底。
  ///
  /// 用 11 而不是随封面高度自适应：3 列网格里封面是 103×151，混排小卡是
  /// 79×116——按比例算的话小卡上的线会挤成一片糊。固定节奏下两种尺寸看到的
  /// 是**同一张纸**，只是裁掉了多少的区别。
  private var ruledLines: some View {
    VStack(spacing: 11) {
      // 8 条 × 11 = 88，加上顶部 62 的起排点，最长也只在 150 以内，
      // 不会超过网格封面的 151；小卡那 116 会被 `.clipped()` 裁掉超出部分。
      ForEach(0..<8, id: \.self) { _ in
        Rectangle()
          .fill(Palette.hairline.opacity(0.9))
          .frame(height: 0.5)
      }
    }
    .padding(.horizontal, 9)
    .padding(.top, 62)
    .frame(maxHeight: .infinity, alignment: .top)
  }

  /// 顶部色带。与书封渐变同源，是「同一个人写的」的唯一色信号。
  private var band: some View {
    VStack(spacing: 0) {
      LinearGradient(colors: accent, startPoint: .leading, endPoint: .trailing)
        .frame(height: 5)
      Rectangle()
        .fill(accent[0].opacity(0.18))
        .frame(height: 0.5)
    }
  }

  /// 标题区：小字「文稿」+ 衬线书名。
  ///
  /// 字号分两档而不是跟着封面宽度算：`BookCell` / 横滑卡 / 混排小卡
  /// 三种尺寸共用这一个视图，比例算法在 79pt 上会算出 9pt 那种看不清的字。
  /// 小尺寸靠 `minimumScaleFactor` 兜，不另开一套字号。
  private var titleBlock: some View {
    VStack(spacing: 5) {
      // 中性灰而不是配件色：那 20 组渐变的起点里有一半是近黑
      // （0x141E30 / 0x190A05 / 0x232526），暗色纸上直接看不见。
      // 颜色身份交给顶部色带——那里一定看得见，且是整块卡上最先被看到的元素。
      Text("文稿")
        .font(.system(size: 8, weight: .semibold))
        .tracking(3)
        .foregroundColor(Palette.textTertiary)

      Text(book.title)
        .font(.system(size: 13, weight: .semibold, design: .serif))
        .foregroundColor(Palette.textPrimary)
        .lineLimit(3)
        .minimumScaleFactor(0.72)
        .multilineTextAlignment(.center)
        .lineSpacing(1)
    }
    .padding(.horizontal, 9)
    // 从色带下沿再往下 16pt 起排，且**顶部对齐**：书名长短不同时，
    // 「文稿」二字始终在同一条水平线上，整排卡片的标题行才齐。
    .padding(.top, 16)
    .frame(maxWidth: .infinity, alignment: .top)
  }

  /// 左侧装订线：稿纸竖红线的克制版本。
  ///
  /// 同样用中性灰而不是配件色，理由见 `titleBlock` 里那行注释。
  private var binding: some View {
    HStack(spacing: 0) {
      Rectangle()
        .fill(Palette.textTertiary.opacity(0.3))
        .frame(width: 1.5)
        .padding(.vertical, 14)
        .padding(.leading, 7)
      Spacer(minLength: 0)
    }
  }
}

// MARK: - 书架格子

/// 封面 + 下方书名。书名单独一行而不是压进封面，
/// 因为算法生成的渐变封面里塞两行小字会糊成一团。
struct BookCell: View {
  let book: Book
  /// 推荐区用：一行推荐理由（「最近在读」「3 天前新建」）。非推荐区传 nil。
  var note: String?

  init(book: Book, note: String? = nil) {
    self.book = book
    self.note = note
  }

  /// 书名行高（两行）。常量提到 `Metric` 里，见那里的注释。
  private static let titleFontSize: CGFloat = 13

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      BookCover(book: book)
      // 书名给两行。
      //
      // 之前是 `lineLimit(1)`：103pt 宽的格子里 13pt 汉字只能放下约 6 个字，
      // 「思源笔记使用心得（第三版）」在书架上永远显示成「思源笔记使用…」——
      // 而中文标题的信息量基本都在后半段（版本、副题、时间），截掉的正是最需要的那部分。
      // 改成两行后 12 个字，覆盖了库里绝大多数标题；余下的靠尾部省略。
      //
      // **固定两行高度**（`cellTitleHeight`）而不是让它自然高：书架是网格，
      // 高度不一致会让同一行下面参差、下一行被推歪。空一行反而更整齐。
      Text(book.title)
        .font(.system(size: Self.titleFontSize))
        .foregroundColor(Palette.textPrimary)
        .lineLimit(2)
        .lineSpacing(1)
        .truncationMode(.tail)
        .frame(height: Metric.cellTitleHeight(fontSize: Self.titleFontSize), alignment: .topLeading)
      metaLine
    }
  }

  /// 第三行：推荐理由 / 类型+篇数+更新时间。
  ///
  /// 这一行的存在是为了让"只有书名"的格子带上可辨的信息差：
  /// 书是「N 篇 · 11月16日」，文稿是「doc · 11月16日」。
  /// 图标是第二重信号（封面缩略图小的时候颜色不够分）。
  @ViewBuilder
  private var metaLine: some View {
    if let note {
      Text(note)
        .font(.system(size: 11))
        .foregroundColor(Palette.accent.opacity(0.85))
        .lineLimit(1)
    } else {
      HStack(spacing: 3) {
        Image(systemName: book.kind == .book ? "book.closed" : "doc.text")
          .font(.system(size: 9, weight: .medium))
        Text(cellSubtitle)
          .font(.system(size: 11))
          .lineLimit(1)
      }
      .foregroundColor(Palette.textTertiary)
    }
  }

  /// 格子副标题。刻意**不使用** `book.subtitle`：
  /// 封面角标已经写了全书篇数，这里改用「类型 + 篇数 / 更新时间」——
  /// 两个位置信息不重叠，且「多少内容」和「什么时候更新的」是两类不同的信号。
  ///
  /// 返回**非可选**：这一行现在是固定存在的第三行（`metaLine`），
  /// 返回 nil 会让格子高度比同排的矮一行，正是要避免的参差。
  /// 时间缺失时退化成类型名，仍然占位。
  private var cellSubtitle: String {
    switch book.kind {
    case .book:
      let count = book.descendantCount > 0 ? " · \(book.descendantCount) 篇" : ""
      guard let updated = book.updated, updated.count >= 8 else { return "共\(book.descendantCount) 篇" }
      return DocDateFormat.compact(updated) + count
    case .single:
      // 不再重复写「文稿」：左边已经有 `doc.text` 图标，那是同一件事的第二次说。
      guard let updated = book.updated, updated.count >= 8 else { return "文稿" }
      return DocDateFormat.compact(updated)
    }
  }
}

// MARK: - 大小混排书架

/// 一张大卡 + 四张小卡的混排区块。
///
/// 版式照参考图：**左侧一张大封面**，右侧 2×2 四张小封面。
///
/// ```
/// ┌───────────┬─────┬─────┐
/// │           │ 小1 │ 小2 │
/// │   大封面   ├─────┼─────┤
/// │           │ 小3 │ 小4 │
/// └───────────┴─────┴─────┘
/// ```
///
/// ## 宽度必须从可用宽度反算
///
/// 大卡宽 = `2w + gap`，右侧 = `2w + gap`，整块含 **3 个** gap
/// （大卡与右组之间、右组两列之间、大卡内部那一个）：
///
/// ```
/// 整块 = (2w + gap) + gap + w + gap + w = 4w + 3gap
/// ```
///
/// 若拿 3 列网格的封面宽 103 当 `w`，整块需 `4×103 + 30 = 442pt`，
/// 而 390 屏宽减左右 21.5 边距只有 347pt —— **溢出 95pt**，
/// 右侧两列会被裁掉一半。所以 `w = (avail - 3gap) / 4`：
/// 390 屏宽下 `w = (347 - 30) / 4 = 79.25`，大卡 168.5，合计正好 347。
///
/// 这个比例还带来一个**天然对齐**：右侧两行小卡总高
///（`2×(w×aspect + 4 + 13) + rowGap = 286.4`）与左侧大卡含标题后的总高
///（`bigW×aspect + 6 + 34 = 287.0`）几乎相等（差 0.7pt）。
/// 也就是大卡占「2 列宽」时，高度恰好也占「2 行」——上下沿自然齐平，
/// 不需要靠 `Spacer` 或 `frame(maxHeight:)` 硬撑。换个比例就不成立了。
///
/// ## 宽度由父视图实测后传入
///
/// **不用 `UIScreen.main.bounds`**：iPad 分屏、Slide Over 下屏幕宽不等于
/// 内容宽，按屏幕宽算出的封面会溢出或被压扁。
///
/// **也不用 `GeometryReader` 自己量**：它是贪心的，会占满父级给的**全部**
/// 垂直空间（而非内容高度），放进 `ScrollView` 里就变成一整屏空白。
struct FeatureShelfLayout: View {
  let books: [Book]
  /// 内容区可用宽度（已扣掉左右边距）。
  let availableWidth: CGFloat
  let onSelect: (Book) -> Void

  /// 列间距。比 3 列网格的 `gridSpacing`（19）小：混排里大卡和小卡是
  /// 「一张主题图 + 一组配图」的关系，间距太大会读成两块不相干的东西。
  private let gap: CGFloat = 10
  /// 右侧两行之间的间距。比 `gap` 大，这样小卡不会上下糊成一张大图。
  private let rowGap: CGFloat = 20

  var body: some View {
    // 见上面「宽度必须从可用宽度反算」。下限 1 防宽度尚未量到时的负数 frame。
    let w = max(1, (availableWidth - gap * 3) / 4)
    let bigW = w * 2 + gap
    let smallH = w * Metric.coverAspect

    let feature = books.first
    let rest = Array(books.dropFirst().prefix(4))

    HStack(alignment: .top, spacing: gap) {
      if let feature {
        Button {
          onSelect(feature)
        } label: {
          VStack(alignment: .leading, spacing: 6) {
            BookCover(book: feature)
              .frame(width: bigW, height: bigW * Metric.coverAspect)
            Text(feature.title)
              .font(.system(size: 14, weight: .medium))
              .foregroundColor(Palette.textPrimary)
              .lineLimit(2)
              .multilineTextAlignment(.leading)
              .frame(width: bigW, alignment: .leading)
          }
        }
        .buttonStyle(.plain)
      }

      HStack(alignment: .top, spacing: gap) {
        ForEach([0, 1], id: \.self) { col in
          VStack(spacing: rowGap) {
            // col=0 取下标 0/2，col=1 取 1/3 —— 即「先横后竖」：
            // 上排是小 1 小 2，下排是小 3 小 4，与参考图一致。
            ForEach(Array(rest.enumerated()), id: \.element.id) { index, book in
              if index % 2 == col {
                Button {
                  onSelect(book)
                } label: {
                  VStack(alignment: .leading, spacing: 4) {
                    BookCover(book: book)
                      .frame(width: w, height: smallH)
                    Text(book.title)
                      .font(.system(size: 11))
                      .foregroundColor(Palette.textSecondary)
                      .lineLimit(2)
                      .lineSpacing(1)
                      .frame(
                        width: w,
                        height: Metric.cellTitleHeight(fontSize: 11),
                        alignment: .topLeading
                      )
                  }
                }
                .buttonStyle(.plain)
              }
            }
          }
        }
      }
    }
  }
}
