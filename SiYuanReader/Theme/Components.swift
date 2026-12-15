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
  let action: () -> Void

  init(_ title: String, trailingText: String? = nil, action: @escaping () -> Void) {
    self.title = title
    self.trailingText = trailingText
    self.action = action
  }

  var body: some View {
    Button(action: action) {
      HStack(spacing: 6) {
        Text(title)
          .font(.system(size: 15))
          .foregroundColor(Palette.textSecondary)
        if let trailingText {
          Text(trailingText)
            .font(.system(size: 13))
            .foregroundColor(Palette.textTertiary)
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 16)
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

/// 书的封面。三层降级（渐变 / emoji / emoji on 渐变），全部本地生成，零网络。
struct BookCover: View {
  let book: Book

  private var titleChars: Int { book.title.count }

  var body: some View {
    ZStack {
      background

      if let emoji = book.emoji, !emoji.isEmpty {
        // 有 emoji 用 emoji 当主视觉，书名移到下方小字
        VStack(spacing: 6) {
          Text(emoji).font(.system(size: 38))
          Text(book.title)
            .font(Typo.coverTitle(chars: titleChars))
            .foregroundColor(Palette.textOnCover)
            .lineLimit(3)
            .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 10)
      } else {
        Text(book.title)
          .font(Typo.coverTitle(chars: titleChars))
          .tracking(titleChars <= 2 ? 4 : 1)
          .foregroundColor(Palette.textOnCover)
          .lineLimit(3)
          .multilineTextAlignment(.center)
          .padding(.horizontal, 10)
      }
    }
    .frame(maxWidth: .infinity)
    .aspectRatio(1 / Metric.coverAspect, contentMode: .fit)
    .clipShape(RoundedRectangle(cornerRadius: Metric.coverRadius, style: .continuous))
    // 内发光而不是外阴影：外阴影在灰色画布上会显得脏
    .overlay(
      RoundedRectangle(cornerRadius: Metric.coverRadius, style: .continuous)
        .stroke(Color.white.opacity(0.12), lineWidth: 1)
    )
    .overlay(alignment: .bottomTrailing) {
      if book.chapterCount > 0 {
        Text("\(book.chapterCount) 章")
          .font(.system(size: 10, weight: .medium))
          .foregroundColor(.white.opacity(0.85))
          .padding(.horizontal, 5)
          .padding(.vertical, 2)
          .background(Color.black.opacity(0.28), in: Capsule())
          .padding(6)
      }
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

// MARK: - 书架格子

/// 封面 + 下方书名。书名单独一行而不是压进封面，
/// 因为算法生成的渐变封面里塞两行小字会糊成一团。
struct BookCell: View {
  let book: Book

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      BookCover(book: book)
      Text(book.title)
        .font(.system(size: 13))
        .foregroundColor(Palette.textPrimary)
        .lineLimit(1)
        .truncationMode(.tail)
      if let subtitle = book.subtitle {
        Text(subtitle)
          .font(.system(size: 11))
          .foregroundColor(Palette.textTertiary)
          .lineLimit(1)
      }
    }
  }
}
