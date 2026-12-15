import Foundation

/// 本地阅读统计。
///
/// 只写 `UserDefaults`，**不碰思源任何数据**——只读承诺完整成立。
/// 三项数据都是为了首页那两张统计卡：
/// 1. `lastOpened[docId]`：继续阅读、最近打开排序
/// 2. `dailySeconds[yyyyMMdd]`：本周柱图 + 连续天数
/// 3. `monthlyDocs[yyyyMM]`：本月读了几本/几篇
///
/// 刻意用「篇数」而不是参考图的「分钟数」：只读 App 里用户可能打开就退出，
/// 分钟数常年是 0，首页会显得空；篇数只要有打开动作就会 +1，反馈更实在。
@MainActor
final class ReadingProgress: ObservableObject {
  static let shared = ReadingProgress()

  @Published private(set) var monthlyDocCount: Int = 0
  @Published private(set) var weekSeconds: Int = 0
  @Published private(set) var streakDays: Int = 0
  @Published private(set) var monthDailySeconds: [Double] = []
  @Published private(set) var weekActiveDays: [Bool] = []

  private let defaults = UserDefaults.standard
  private let dayFormatter = DateFormatter()
  private let monthFormatter = DateFormatter()

  private enum Keys {
    static let lastOpened = "reading.lastOpened"       // [String: TimeInterval]
    static let docProgress = "reading.docProgress"     // [String: Double]
    static let dailySeconds = "reading.dailySeconds"   // [String: Int]
    static let monthlyDocs = "reading.monthlyDocs"     // [String: [String]]
  }

  private init() {
    dayFormatter.dateFormat = "yyyyMMdd"
    monthFormatter.dateFormat = "yyyyMM"
    refresh()
  }

  // MARK: - 记录

  /// 打开文档时调用。
  ///
  /// **写盘立即发生，但 `@Published` 的发布延到下一帧。**
  ///
  /// 为什么要分离：本方法的典型调用点是 `ReaderView.onAppear`，那一刻
  /// 系统 push 转场正在播放。观察本对象的 `ShelfView` / `BookDetailView`
  /// 都在 `background` 上挂了隐藏的 `NavigationLink`；转场中重绘会让
  /// iOS 15 的 `NavigationView` 重建导航栈，把刚推入的页面弹回去
  /// （「点进正文闪一下退回扉页」就是这个）。详见 `deferPublish()`。
  func markOpened(docId: String) {
    var map = defaults.dictionary(forKey: Keys.lastOpened) as? [String: TimeInterval] ?? [:]
    map[docId] = Date().timeIntervalSince1970
    // 只保留最近 200 条，避免无限增长
    if map.count > 200 {
      let kept = map.sorted { $0.value > $1.value }.prefix(200)
      map = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
    }
    defaults.set(map, forKey: Keys.lastOpened)

    let month = monthFormatter.string(from: Date())
    var monthly = defaults.dictionary(forKey: Keys.monthlyDocs) as? [String: [String]] ?? [:]
    var ids = monthly[month] ?? []
    if !ids.contains(docId) {
      ids.append(docId)
      monthly[month] = ids
      // 只保留最近 3 个月
      if monthly.count > 3 {
        let kept = monthly.sorted { $0.key > $1.key }.prefix(3)
        monthly = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
      }
      defaults.set(monthly, forKey: Keys.monthlyDocs)
    }
    deferPublish()
  }

  /// 离开阅读页时调用，累加本次时长
  func addReadingTime(_ seconds: Int) {
    // 两个边界，都是实测出来的：
    // ① < 3s 是「点进去又马上退出来」，不算阅读；
    // ② > 2h 是 App 被切到后台放了很久，这段时长记进去会让统计彻底失真。
    let clamped = min(max(seconds, 0), 2 * 60 * 60)
    guard clamped >= 3 else { return }
    let key = dayFormatter.string(from: Date())
    var map = defaults.dictionary(forKey: Keys.dailySeconds) as? [String: Int] ?? [:]
    map[key, default: 0] += clamped
    // 只保留最近 90 天
    if map.count > 90 {
      let kept = map.sorted { $0.key > $1.key }.prefix(90)
      map = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
    }
    defaults.set(map, forKey: Keys.dailySeconds)
    // 这一条来自 `onDisappear`（出栈转场），同样不能当场发布——
    // 否则书架在 pop 动画中重绘，表现为「返回到一半列表跳了一下」。
    deferPublish()
  }

  /// 把 `refresh()`（即 `@Published` 的发布）推迟到导航转场之后。
  ///
  /// 不用 `Task.yield()`：那只能躲开当前帧，而 push/pop 转场要持续约 0.35s
  /// （约 20 帧）。观察者在这段时间里任何一帧重绘，都可能让 iOS 15 的
  /// `NavigationView` 重建导航栈、把刚推入的页面弹回去。
  /// 用 0.4s 覆盖整个转场，代价只是统计数字晚 0.4s 出现——用户看不到。
  ///
  /// 写盘本身仍然是同步的：`mostRecentDocId` 直接读 `UserDefaults`，
  /// 所以「打开后立即退出」也不会丢记录。
  private func deferPublish() {
    Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds: 400_000_000)
      self?.refresh()
    }
  }

  func lastOpenedAt(docId: String) -> Date? {
    let map = defaults.dictionary(forKey: Keys.lastOpened) as? [String: TimeInterval] ?? [:]
    guard let stamp = map[docId] else { return nil }
    return Date(timeIntervalSince1970: stamp)
  }

  /// 全部「最近打开」记录：`docId → Unix 时间戳`。
  ///
  /// 「为你推荐」需要一次性读全量做排序，逐条调 `lastOpenedAt` 会把
  /// `UserDefaults` 反序列化 200 次（每次都是一次 plist 解析）。
  func openedTimestamps() -> [String: TimeInterval] {
    defaults.dictionary(forKey: Keys.lastOpened) as? [String: TimeInterval] ?? [:]
  }

  /// 最近打开的一个文档 id（「继续阅读」）
  var mostRecentDocId: String? {
    let map = defaults.dictionary(forKey: Keys.lastOpened) as? [String: TimeInterval] ?? [:]
    return map.max { $0.value < $1.value }?.key
  }

  func reset() {
    [Keys.lastOpened, Keys.docProgress, Keys.dailySeconds, Keys.monthlyDocs].forEach {
      defaults.removeObject(forKey: $0)
    }
    refresh()
  }

  // MARK: - 聚合

  private func refresh() {
    let calendar = Calendar.current
    let today = calendar.startOfDay(for: Date())

    // 本月篇数
    monthlyDocCount = (defaults.dictionary(forKey: Keys.monthlyDocs) as? [String: [String]])?[
      monthFormatter.string(from: Date())
    ]?.count ?? 0

    // 本月每天的阅读秒数（30 天柱图）
    let daily = defaults.dictionary(forKey: Keys.dailySeconds) as? [String: Int] ?? [:]
    monthDailySeconds = (0..<30).reversed().map { offset -> Double in
      guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return 0 }
      return Double(daily[dayFormatter.string(from: date)] ?? 0)
    }

    // 本周（周一起）每天是否有阅读
    var active: [Bool] = []
    var weekTotal = 0
    let weekday = calendar.component(.weekday, from: today)   // 1=周日
    let daysFromMonday = (weekday + 5) % 7
    // 先按「周一→周日」算 7 个位置
    var byWeekday = [Int](repeating: 0, count: 7)
    for offset in 0..<7 {
      guard let date = calendar.date(byAdding: .day, value: offset - daysFromMonday, to: today) else { continue }
      let seconds = daily[dayFormatter.string(from: date)] ?? 0
      let index = (calendar.component(.weekday, from: date) + 5) % 7
      byWeekday[index] = seconds
      weekTotal += seconds
    }
    active = byWeekday.map { $0 > 0 }
    weekActiveDays = active
    weekSeconds = weekTotal

    // 连续天数：从今天往前数，遇到第一个 0 就停
    var streak = 0
    for offset in 0..<365 {
      guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { break }
      let seconds = daily[dayFormatter.string(from: date)] ?? 0
      if seconds > 0 {
        streak += 1
      } else if offset == 0 {
        // 今天还没读，不算断——从昨天继续数
        continue
      } else {
        break
      }
    }
    streakDays = streak
  }
}
