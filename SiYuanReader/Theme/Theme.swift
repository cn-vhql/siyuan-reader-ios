import SwiftUI
import UIKit

// MARK: - 语义色

/// 视觉 token。取值来自对微信读书首页截图的逐像素采样（1170×2532 @3x，逻辑 390×844pt）。
///
/// 三条贯穿全表的规则，写代码时别破坏：
/// 1. **没有阴影、没有边框**。层次只靠「白卡 / 灰底」的填充对比，
///    一旦加了 `shadow` 或 `strokeBorder`，就不像这套设计了。
/// 2. **暗色下 surface 必须比 canvas 亮**，维持「卡片浮起」。
///    反过来（卡片更暗）整页会像一块凹陷的面板。
/// 3. **只有一个强调色**。蓝只给：tab 激活、chip 选中、链接。
///    标签、章数、时间一律用灰阶——多一种彩色就会变成「管理后台」。
enum Palette {
  /// 页面画布。不是白色——这是整套观感的地基。
  static let canvas = dynamic(light: 0xF3F4F6, dark: 0x1B1C1E)
  /// 卡片 / chip / 面板底
  static let surface = dynamic(light: 0xFFFFFF, dark: 0x242528)
  /// 搜索框、输入类控件的填充
  static let surfaceMuted = dynamic(light: 0xECEDF1, dark: 0x2C2D31)
  /// 通栏次要按钮（「换一批」「散篇」入口）
  static let controlFill = dynamic(light: 0xEAEBED, dark: 0x2C2D31)
  /// 1px 分隔线。刻意比 Apple 的 `separator` 更淡。
  static let hairline = dynamic(light: 0xEFEFEF, dark: 0x2E2F32)

  static let textPrimary = dynamic(light: 0x111214, dark: 0xE8E9EB)
  static let textSecondary = dynamic(light: 0x6F7072, dark: 0x8E8F93)
  static let textTertiary = dynamic(light: 0xA0A1A4, dark: 0x63646A)
  /// 覆盖在封面上（渐变或图片）的文字，两套模式都用白/浅色
  static let textOnCover = Color.white

  /// 阅读页正文纸。与 `webassets/app.css` 的 `--bg` 完全同值。
  ///
  /// 单独开一个 token 而不是复用 `surface`：`surface` 是卡片的白（暗色下比 canvas 亮），
  /// 而纸是「一整页」，暗色下必须等于 canvas。用错会把阅读页暗色底色提亮一层。
  static let paper = dynamic(light: 0xFFFFFF, dark: 0x1B1C1E)

  static let accent = dynamic(light: 0x3E8EF7, dark: 0x4C93F8)
  static let tabBar = dynamic(light: 0xFAFAFA, dark: 0x17181A)

  /// iOS 15 没有 `Color(light:dark:)`，但 `UIColor` 的动态构造器从 iOS 13 就有。
  /// 用 `UIColor { traits in ... }` 包一层即可，`Color` 会保留动态性。
  private static func dynamic(light: UInt32, dark: UInt32) -> Color {
    Color(UIColor { traits in
      traits.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light)
    })
  }
}

extension UIColor {
  fileprivate convenience init(rgb: UInt32) {
    self.init(
      red: CGFloat((rgb >> 16) & 0xFF) / 255,
      green: CGFloat((rgb >> 8) & 0xFF) / 255,
      blue: CGFloat(rgb & 0xFF) / 255,
      alpha: 1
    )
  }
}

// MARK: - 度量

/// 实测尺寸。改任何一个数之前先看 `Alternatives` 注释里的推演，别凭手感调。
enum Metric {
  static let sideMargin: CGFloat = 20      // 卡片 / 按钮的左右边距
  static let gridMargin: CGFloat = 21.5    // 封面网格专用
  static let gridSpacing: CGFloat = 19     // 封面列间距
  static let gridRowSpacing: CGFloat = 16  // 封面行间距

  static let cardRadius: CGFloat = 12
  static let buttonRadius: CGFloat = 8
  static let coverRadius: CGFloat = 3      // 刻意接近直角：圆角一大就"像卡片"而不"像书"

  static let searchBarHeight: CGFloat = 36
  static let chipHeight: CGFloat = 34
  static let chipSpacing: CGFloat = 10
  static let statCardHeight: CGFloat = 109
  static let wideButtonHeight: CGFloat = 44
  static let hairlineWidth: CGFloat = 1 / 3  // 1px @3x

  /// 自绘 tab bar 的高度（不含家指示条那一段——那一段由背景色铺满）。
  /// 49pt 就是系统 tab bar 的标准高度，沿用它能保证竖屏下整条栏（49 + 34）看不出破绽。
  static let tabBarHeight: CGFloat = 49

  /// 封面尺寸。**这组数字是能整除屏宽的唯一解**：
  /// 21.5 + 103 + 19 + 103 + 19 + 103 + 21.5 = 390
  /// 用 `coverWidth(in:)` 计算而不是硬编码 103，iPad / 大屏会自动摊开。
  static let coverAspect: CGFloat = 151.0 / 103.0   // ≈ 1.466，即 2:3 竖版书

  static func coverWidth(in totalWidth: CGFloat) -> CGFloat {
    (totalWidth - gridMargin * 2 - gridSpacing * 2) / 3
  }

  /// 书架格子的**书名区**固定高度（两行）。
  ///
  /// 为什么是固定值而不是 `.lineLimit(2, reservesSpace: true)`：后者是 iOS 16
  /// API，本项目最低 iOS 15。而不用「就让它自然高」的原因更明确——书架是网格，
  /// 一格一个高度的话同一行里「两字书名」和「十一个字书名」会把下一行推歪，
  /// 整屏看起来像散架。固定两行高度 = 所有格子底部自动对齐，
  /// 一行的书名下面留白，反而读起来更整齐。
  ///
  /// 系数 1.2 对齐系统的默认行高比例（`UIFont.systemFont(ofSize: 13).lineHeight
  /// ≈ 15.5`）；先 `rounded()` 再乘 2，避免半像素让两行文字互相抱在一起。
  static func cellTitleHeight(fontSize: CGFloat) -> CGFloat {
    (fontSize * 1.2).rounded() * 2
  }

  /// 书架分区横滑时，卡片（封面）的宽度。
  ///
  /// 比 3 列网格里的 103pt 宽一点：横滑区一屏只该看到 3 张多一点，
  /// 太窄会变成「一长排小图」，反而比网格更难扫。
  static let shelfStripCoverWidth: CGFloat = 108
}

// MARK: - 字阶

/// 只有 5 档，且刻意在 20 → 12 之间不开中间调。
/// 中间调（14/15）一多，页面立刻变成列表 App，失去"书架"的呼吸感。
enum Typo {
  static let sectionTitle = Font.system(size: 20, weight: .bold)
  static let cardTitle = Font.system(size: 17, weight: .semibold)
  static let body = Font.system(size: 15)
  static let caption = Font.system(size: 12)
  static let tabLabel = Font.system(size: 10, weight: .medium)

  /// 封面上的书名。103pt 宽的封面里可用宽度 = 103 - 2×10 = 83pt，
  /// 两个汉字最多 38pt（83 / 2 - 字距）。36pt 是留了余量的安全值。
  /// 用 serif 是因为参考图里的《终宋》《复长安》都是衬线，这是"纸书感"的来源。
  static func coverTitle(chars: Int) -> Font {
    switch chars {
    case ...2: return .system(size: 36, weight: .semibold, design: .serif)
    case 3...5: return .system(size: 21, weight: .semibold, design: .serif)
    default: return .system(size: 15, weight: .semibold, design: .serif)
    }
  }
}

// MARK: - 封面配色

/// 算法生成的封面。83% 的文档既没有真封面也没有 emoji，只能靠这个。
enum CoverPalette {
  /// 20 组手挑渐变。刻意避开纯高饱和（`#FF0000` 那种），
  /// 全部压在中低明度——因为封面上的白字要能读。
  static let gradients: [(from: UInt32, to: UInt32)] = [
    (0x2C3E50, 0x4CA1AF), (0x141E30, 0x243B55), (0x42275A, 0x734B6D),
    (0x603813, 0xB29F94), (0x1D4350, 0xA43931), (0x3A1C71, 0xD76D77),
    (0x0F2027, 0x2C5364), (0x4B134F, 0xC94B4C), (0x232526, 0x414345),
    (0x1F4037, 0x99F2C8), (0x5F2C82, 0x49A09D), (0x3C1053, 0xAD5389),
    (0x373B44, 0x4286F4), (0x870000, 0x190A05), (0x134E5E, 0x71B280),
    (0x2B5876, 0x4E4376), (0x5D4157, 0xA8CABA), (0x29323C, 0x485563),
    (0x6A3093, 0xA044FF), (0x003973, 0xE5E5BE),
  ]

  /// **不能用 `String.hashValue`**：Swift 的哈希带每进程随机种子，
  /// 同一次安装重启后颜色就会变，用户会以为书架"乱了"。
  /// 这里用 FNV-1a，稳定且与运行环境无关。
  static func index(for docId: String) -> Int {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in docId.utf8 {
      hash ^= UInt64(byte)
      hash = hash &* 0x1_0000_01b3
    }
    return Int(hash % UInt64(gradients.count))
  }

  static func gradient(for docId: String) -> LinearGradient {
    let pair = gradients[index(for: docId)]
    return LinearGradient(
      colors: [Color(rgb: pair.from), Color(rgb: pair.to)],
      startPoint: .topLeading,
      endPoint: .bottomTrailing
    )
  }

  /// 从思源文档的 `title-img` 内联样式里解析出颜色。
  ///
  /// 实测你库里 62 篇带 `title-img` 的文档，**没有一张是真图片 URL**，全是：
  ///   `background-image:linear-gradient(to top, #a8edea 0%, #fed6e3 100%)`
  ///   `background-color:#269;background-image: radial-gradient(...)`
  /// 所以直接抓 hex 就能还原作者当时的配色意图，比抓图更靠谱。
  static func colors(fromTitleImg style: String) -> [Color]? {
    let pattern = try? NSRegularExpression(pattern: "#[0-9a-fA-F]{3,8}\\b")
    let ns = style as NSString
    let matches = pattern?.matches(in: style, range: NSRange(location: 0, length: ns.length)) ?? []
    let hexes = matches.compactMap { match -> UInt32? in
      var text = ns.substring(with: match.range)
      text.removeFirst()  // 去掉 '#'
      // 展开 3 位简写：#269 → #226699
      if text.count == 3 {
        text = text.map { "\($0)\($0)" }.joined()
      }
      guard text.count >= 6 else { return nil }
      return UInt32(text.prefix(6), radix: 16)
    }
    guard !hexes.isEmpty else { return nil }
    if hexes.count == 1 { return [Color(rgb: hexes[0]), Color(rgb: hexes[0])] }
    return [Color(rgb: hexes[0]), Color(rgb: hexes[1])]
  }
}

extension Color {
  init(rgb: UInt32) {
    self.init(
      red: Double((rgb >> 16) & 0xFF) / 255,
      green: Double((rgb >> 8) & 0xFF) / 255,
      blue: Double(rgb & 0xFF) / 255
    )
  }
}

// MARK: - 系统栏外观

/// iOS 15 拿不到 `.toolbarBackground`（iOS 16 API），
/// 而默认的 `UINavigationBar` 是**半透明毛玻璃**，
/// 我们这套设计的画布是纯色 `#F3F4F6`，毛玻璃会把下面的内容透上来变成脏色。
/// 所以必须用 UIKit 外观代理强制成不透明色。
enum BarAppearance {
  /// 只处理导航栏。**tab bar 已经不归系统管了**——底部栏是自绘的
  /// （`Views/AppTabBar.swift`），所以这里不再设 `UITabBarAppearance`：
  /// 留着它对渲染没有任何影响，只会让下一个人以为「tab 外观是这里配置的」。
  static func apply() {
    let nav = UINavigationBarAppearance()
    nav.configureWithOpaqueBackground()
    nav.backgroundColor = UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(rgb: 0x1B1C1E) : UIColor(rgb: 0xF3F4F6)
    }
    nav.shadowColor = UIColor { traits in
      // 阅读页的纸是纯白/纯黑（见 webassets app.css），和导航栏的 canvas 不同色，
      // 所以这里保留一根 1/3pt 发丝线：书架/扉页是 canvas 压 canvas，几乎看不见；
      // 阅读页则正好把「导航栏」和「正文纸」分开，避免顶部一条生硬色块。
      traits.userInterfaceStyle == .dark
        ? UIColor(rgb: 0x2E2F32) : UIColor(rgb: 0xE8E9EB)
    }
    UINavigationBar.appearance().standardAppearance = nav
    UINavigationBar.appearance().scrollEdgeAppearance = nav

    // List（实为 `UITableView`）的背景不归 SwiftUI 管：iOS 15 没有
    // `.scrollContentBackground(.hidden)`（iOS 16 API），`.background(_:)` 加在
    // `List` 上会被 `UITableView` 自己的 `backgroundColor` 盖住。
    // 默认值又是系统分组底色（浅灰 / 纯黑），与我们的 canvas 差一层，
    // 切到暗色时尤其明显——用户看到的「主题没全局生效」有一半来自这里。
    // 改成透明，背景统一交给 SwiftUI 的 `.background(Palette.canvas)` 画。
    UITableView.appearance().backgroundColor = .clear
  }
}
