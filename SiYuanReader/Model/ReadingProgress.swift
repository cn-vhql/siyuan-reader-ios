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

  // MARK: - 发布闸门

  /// 屏幕上还有几个「观察本对象的视图」。
  ///
  /// 发布**只在有人看的时候**发生（`canPublish`）。这不是省性能，
  /// 是 iOS 15 `NavigationView` 的一条硬约束：**栈深 ≥3 时，被压在下面的
  /// 视图只要因 `@Published` 重绘一次，系统就会把上面两层一起弹掉**。
  /// 现象是「点进去闪一下退回上一页」，而且只在深路径上出现——
  /// 这正是本项目里唯一一条 4 层路径：书架 → 扉页 → 目录 → 正文（问题 #9）。
  /// 从书架直接点文稿是 2 层（书架 → 正文），所以一直是好的；
  /// 搜索进正文也是 2 层，也好。
  /// 苹果论坛上同一现象的讨论与「暂停发布」解法：
  /// https://developer.apple.com/forums/thread/665369
  private var visibleObservers = 0

  /// 当前有几个阅读页在屏幕上。阅读页期间一律不发布：
  /// 用户看不到书架，此时发布没有任何收益，只有把导航栈弹掉的风险。
  private var readingDepth = 0

  /// 有变更待发布（在 `canPublish` 为真之前只记账，不发）。
  private var needsRefresh = false

  /// 转场时长。push/pop 约 0.35s，取 0.4s 覆盖全程。
  private static let publishDelay: UInt64 = 400_000_000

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

  // MARK: - 观察者登记

  /// 观察本对象的视图**出现**时调用（`ShelfView` / `BookDetailView` / `MeView`）。
  ///
  /// 它们在被 push 盖住时 `onDisappear` 里调 `observerDisappeared()`，
  /// 于是「压在下面的书架/扉页」会把发布闸门关掉——这是修
  /// 「目录 → 正文闪退上一页」的关键，见 `visibleObservers` 的注释。
  func observerAppeared() {
    visibleObservers += 1
    flushIfPossible()
  }

  /// 观察本对象的视图**被盖住/消失**时调用。
  func observerDisappeared() {
    visibleObservers = max(visibleObservers - 1, 0)
  }

  /// 阅读页出现。阅读期间不发布（用户看不到统计，发了只有风险）。
  func readingAppeared() {
    readingDepth += 1
  }

  /// 阅读页消失。退出时才把攒下的变更补发（带转场延迟，见 `flushIfPossible`）。
  func readingDisappeared() {
    readingDepth = max(readingDepth - 1, 0)
    flushIfPossible()
  }

  /// 闸门：有人看，且没有阅读页压在上面。
  private var canPublish: Bool { visibleObservers > 0 && readingDepth == 0 }

  /// 打开文档时调用。
  ///
  /// **写盘立即发生，`@Published` 的发布则被闸门挡住后延。**
  ///
  /// 为什么要分离：本方法的典型调用点是 `ReaderView.onAppear`，那一刻
  /// 系统 push 转场正在播放。观察本对象的 `ShelfView` / `BookDetailView`
  /// 都在 `background` 上挂了隐藏的 `NavigationLink`；转场中重绘会让
  /// iOS 15 的 `NavigationView` 重建导航栈，把刚推入的页面弹回去
  /// （「点进正文闪一下退回扉页」就是这个）。详见 `flushIfPossible()`。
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
    needsRefresh = true
    flushIfPossible()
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
    needsRefresh = true
    flushIfPossible()
  }

  /// 闸门开了才把 `refresh()`（即 `@Published` 的发布）排上，并且延到转场之后。
  ///
  /// 两级保护，缺一不可：
  ///
  /// 1. **闸门**（`canPublish`）：栈深 ≥3 时，被压在下面的视图一重绘，
  ///    iOS 15 的 `NavigationView` 就把上面两层弹掉。光靠延时没用——
  ///    延时只是把弹回从「立刻」推迟到 0.4s 后，用户照样看到「进去又出来」。
  ///    所以只要扉页/目录压在下面（`visibleObservers == 0`）或阅读页在屏
  ///    （`readingDepth > 0`），就只记账不发布。
  /// 2. **延时**：转场约 0.35s（约 20 帧），其间任何一帧重绘都可能触发
  ///    同一次重建。用 0.4s 覆盖全程。不用 `Task.yield()`：那只能躲开当前帧。
  ///
  /// 写盘本身始终是同步的：`mostRecentDocId` 直接读 `UserDefaults`，
  /// 所以「打开后立即退出」也不会丢记录，闸门只影响统计数字何时刷新——
  /// 而用户看不到统计的那段时间（在正文里/在目录里）本来也不需要它刷新。
  private func flushIfPossible() {
    guard needsRefresh, canPublish else { return }
    Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds: Self.publishDelay)
      guard let self, self.needsRefresh, self.canPublish else { return }
      self.needsRefresh = false
      self.refresh()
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

  /// 打开过的全部文档 id。
  ///
  /// 「为你推荐」用它给**已读**的文档降权：推荐位要回答的是
  /// 「接下来读什么」，不是「再读一遍什么」。
  ///
  /// 这里用「打开过」而不是「读完」：`docProgress`（滚动百分比）
  /// 从来没有被写入过——阅读页只记录打开时间。与其假装有精确进度，
  /// 不如就用这个真实存在的信号。
  func readDocIds() -> [String] {
    Array(openedTimestamps().keys)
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
    needsRefresh = false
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
