import Foundation

/// 思源的时间戳是 **14 位本地时间串**（`20251116220629`），不是 Unix 时间，
/// 也不是 ISO 8601。所有格式化都必须按这个格式解析，不能交给 `ISO8601DateFormatter`。
enum DocDateFormat {
  /// 解析成 `Date`。
  ///
  /// 用 `Calendar` 拼而不是 `DateFormatter`：
  /// 这个函数在「为你推荐」的排序里会被调用几百次，
  /// `DateFormatter` 每次创建约 0.1ms，几百次就是几十毫秒，卡在主线程上能感觉到。
  static func parsed(_ raw: String) -> Date? {
    guard raw.count >= 14 else { return nil }
    let year = Int(raw.prefix(4))
    let month = Int(raw.dropFirst(4).prefix(2))
    let day = Int(raw.dropFirst(6).prefix(2))
    let hour = Int(raw.dropFirst(8).prefix(2))
    let minute = Int(raw.dropFirst(10).prefix(2))
    let second = Int(raw.dropFirst(12).prefix(2))
    guard let year, let month, let day, let hour, let minute, let second,
          (1...12).contains(month), (1...31).contains(day)
    else { return nil }

    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    components.hour = hour
    components.minute = minute
    components.second = second
    return Calendar.current.date(from: components)
  }

  /// 14 位串 → Unix 时间戳（秒）。解析失败返回 nil。
  static func epoch(_ raw: String) -> TimeInterval? {
    parsed(raw)?.timeIntervalSince1970
  }

  /// `20251116220629` → `11月16日更新`
  static func short(_ raw: String) -> String {
    guard raw.count >= 8 else { return "" }
    let month = Int(raw.dropFirst(4).prefix(2)) ?? 0
    let day = Int(raw.dropFirst(6).prefix(2)) ?? 0
    guard month > 0, day > 0 else { return "" }
    return "\(month)月\(day)日更新"
  }

  /// `20251116220629` → `11月16日`（不带"更新"，用于单篇文稿卡片）
  static func compact(_ raw: String) -> String {
    guard raw.count >= 8 else { return "" }
    let month = Int(raw.dropFirst(4).prefix(2)) ?? 0
    let day = Int(raw.dropFirst(6).prefix(2)) ?? 0
    guard month > 0, day > 0 else { return "" }
    return "\(month)月\(day)日"
  }

  /// 今天的 `yyyyMMdd` 前缀，用于「今日」筛选。
  ///
  /// 思源的 `created` / `updated` 是 14 位本地时间串，所以「是不是今天」
  /// 等价于「前 8 位是不是今天的前 8 位」——纯字符串比较，
  /// 不需要把 617 条时间戳逐个解析成 `Date`（那会比整个筛选还慢）。
  ///
  /// 用 `Calendar` 而不是 `DateFormatter`：后者每次创建约 0.1ms，
  /// 而这里在每次筛选时都会被调用（`todaySections` 按笔记本调多次）。
  static func dayStamp(_ date: Date = Date()) -> String {
    let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
    guard let y = c.year, let m = c.month, let d = c.day else { return "" }
    return String(format: "%04d%02d%02d", y, m, d)
  }

  /// 相对时间：`3天前`。排序展示用，比绝对日期更符合"最近"的语感。
  static func relative(_ raw: String) -> String? {
    guard let date = parsed(raw) else { return nil }
    let seconds = Date().timeIntervalSince(date)
    guard seconds >= 0 else { return "刚刚" }
    let day = Int(seconds / 86_400)
    if day == 0 { return "今天" }
    if day == 1 { return "昨天" }
    if day < 30 { return "\(day)天前" }
    let month = day / 30
    if month < 12 { return "\(month)个月前" }
    return "\(month / 12)年前"
  }
}
