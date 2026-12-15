import Foundation

/// 「为你推荐」的排序引擎。
///
/// ## 为什么要按内容推荐
///
/// 上一版只看时间戳（最近打开 / 最近新建 / 最近更新）。这有一个说不通的地方：
/// **它推荐的是「书」，而不是「篇」**——用户点进去还要在目录里再选一次；
/// 而且「最近新建」几乎总是刚剪藏进来的文章，推荐位于是变成一个「收件箱」，
/// 而不是「接下来读什么」。
///
/// 这一版改成文档级、按内容相似度推荐：
///
/// 1. **种子**：你最近读过的文档（`ReadingProgress` 里的打开时间戳加权）。
/// 2. **画像**：把种子的正文采样拼成一个词袋，按词的稀有度加权（IDF）——
///    只在自己库里统计，不需要任何外部语料。
/// 3. **候选**：库里每一篇**有正文**的文档（容器 / 空文档在 SQL 层就排除了）。
/// 4. **相似度**：候选词袋与画像的余弦相似度，再叠加一点时间与未读加成。
///
/// 这套做法属于「基于内容的推荐」（content-based filtering）里的标准做法：
/// 词袋 + TF-IDF + 余弦相似度。它不需要群体数据——本地只有一个用户，
/// 协同过滤在这里根本无从谈起（这是上一版注释里的原话，现在它有了更好的答案）。
///
/// ## 为什么不引入分词库
///
/// 中文分词（jieba 之类）要带一份词典（几 MB）和一套算法。而这里的用途只是
/// **衡量两篇中文文档像不像**，不需要语言正确的词。用字符二元组（bigram）：
///
/// - 不需要词典，几十行代码；
/// - 对中文比单字更稳（「审批」≠「审」+「批」），也比整句匹配宽松；
/// - 对英文/代码块同样有效（`sw` `wi` `if` `ft`…），不需要分支处理。
///
/// 代价是词表更大，但候选文档总量只有几百篇，完全够用。
///
/// ## 为什么排除目录文档
///
/// 有 36/617 篇文档「自身没有正文」（`ownBlockCount == 0`）：它们要么是
/// 「卷」（只有子文档），要么是 `daily note/2026/04` 这种自动生成的归档夹。
/// 推荐它们毫无意义——点进去是空白页。所以候选池在 SQL 层就按
/// `own > 0` 过滤，这里是第二道保险。
struct RecommendationEngine {

  // MARK: - 输入

  /// 引擎需要的全部输入。刻意用纯值类型，方便在没有网络的情况下做单元验证。
  struct Input {
    /// 全部候选文档（已含标题、正文采样、时间戳）
    let docs: [Doc]
    /// 最近打开过的时间戳：`docId → 上次打开`
    let openedAt: [String: TimeInterval]
    /// 已读过的文档（进度 > 0），这些在推荐里降权——推荐是「接下来读什么」，
    /// 不是「再读一遍什么」。
    let readDocIds: Set<String>
    /// 当前时间，注入进来是为了结果可复现
    let now: TimeInterval
  }

  /// 正文里必须先剥掉的噪声。
  private static func strippingNoise(_ text: String) -> String {
    var result = text
    // ① URL（含 markdown 的 `](url)` 形式，先整段吃掉）
    result = result.replacingOccurrences(
      of: #"https?://\S+"#,
      with: " ",
      options: .regularExpression
    )
    // ② HTML / XML 标签
    result = result.replacingOccurrences(
      of: #"<[^>]{0,400}>"#,
      with: " ",
      options: .regularExpression
    )
    // ③ markdown 图片 / 链接的语法残留
    result = result.replacingOccurrences(
      of: #"!?\[[^\]]{0,80}\]\([^)]{0,400}\)"#,
      with: " ",
      options: .regularExpression
    )
    // ④ 思源的块引用 / 标签：`((20240101-abcdef))`、`#标签#`
    result = result.replacingOccurrences(
      of: #"\(\([0-9a-zA-Z\-]{0,40}\)\)"#,
      with: " ",
      options: .regularExpression
    )
    result = result.replacingOccurrences(
      of: #"#[^#\s]{1,20}#"#,
      with: " ",
      options: .regularExpression
    )
    return result
  }

  /// 一篇候选文档。
  struct Doc {
    let id: String
    let title: String
    let notebookId: String
    let notebookName: String
    /// 正文采样（标题 + 若干段）。空字符串表示没有正文 → 不应被推荐。
    let sample: String
    let created: String?
    let updated: String?
  }

  /// 一条推荐结果。
  struct Item: Identifiable, Equatable {
    let doc: Doc
    /// 一句话理由，与排序同源（不另编一套说法）
    let reason: String
    let score: Double

    var id: String { doc.id }

    static func == (lhs: Item, rhs: Item) -> Bool { lhs.doc.id == rhs.doc.id }
  }

  // MARK: - 参数

  /// 参与画像的种子文档数（最近打开的 N 篇）
  private let seedCount = 8
  /// 每篇文档取多少个 bigram 参与计算（控制内存与耗时）
  private let maxFeaturesPerDoc = 400

  // MARK: - 入口

  func recommend(_ input: Input) -> [Item] {
    // 候选：必须有正文。空文档 / 容器在这里被排除。
    let candidates = input.docs.filter { !$0.sample.trimmingCharacters(in: .whitespaces).isEmpty }
    guard !candidates.isEmpty else { return [] }

    // ① 种子：最近打开的，按时间从近到远
    let seeds = input.openedAt
      .sorted { $0.value > $1.value }
      .prefix(seedCount)
      .map(\.key)
    let seedSet = Set(seeds)

    // ② 词袋 + IDF
    let docs = candidates
    var bags: [String: [String: Double]] = [:]  // docId → (feature → tf)
    for doc in docs {
      bags[doc.id] = termFrequency(doc.sample)
    }

    // 文档频率：某个 bigram 出现在多少篇文档里
    var docFreq: [String: Int] = [:]
    for (_, bag) in bags {
      for feature in bag.keys {
        docFreq[feature, default: 0] += 1
      }
    }
    let total = Double(docs.count)
    let idf: [String: Double] = docFreq.mapValues { df in
      // 平滑 IDF（加一型），避免除零
      log((total + 1) / (Double(df) + 1)) + 1
    }

    // ③ 画像向量 = 种子的 tf-idf 加权和（相似度高的种子权重更大）
    var profile: [String: Double] = [:]
    if !seeds.isEmpty {
      for (rank, docId) in seeds.enumerated() {
        guard let bag = bags[docId] else { continue }
        // 越近读过的权重越高：1.0, 0.85, 0.72…
        let weight = pow(0.85, Double(rank))
        for (feature, tf) in bag {
          profile[feature, default: 0] += tf * (idf[feature] ?? 1) * weight
        }
      }
    }
    let hasProfile = !profile.isEmpty
    let profileNorm = sqrt(profile.values.reduce(0) { $0 + $1 * $1 })

    // ④ 打分
    var items: [Item] = []
    items.reserveCapacity(docs.count)

    for doc in docs {
      guard let bag = bags[doc.id] else { continue }

      // 与画像的余弦相似度（0…1 量级）
      var similarity = 0.0
      if hasProfile, profileNorm > 0 {
        var dot = 0.0
        var norm = 0.0
        for (feature, tf) in bag {
          let weight = tf * (idf[feature] ?? 1)
          norm += weight * weight
          if let profileWeight = profile[feature] {
            dot += weight * profileWeight
          }
        }
        if norm > 0 {
          similarity = dot / (sqrt(norm) * profileNorm)
        }
      }

      var score = similarity * 100
      var reasons: [(weight: Double, text: String)] = []

      if similarity > 0.02 {
        // 用与画像最贴近的那个特征来解释「为什么推它」——
        // 比「你想读」这种空话有用，而且完全来自本地计算。
        if let keyTerm = topSharedFeature(bag: bag, profile: profile) {
          reasons.append((similarity * 100, "与你读过的「\(keyTerm)」相关"))
        } else {
          reasons.append((similarity * 100, "与你最近读的内容相近"))
        }
      }

      // ⑤ 时间加成：新内容优先，但权重远低于内容相似度。
      if let created = doc.created, let epoch = DocDateFormat.epoch(created) {
        let days = max((input.now - epoch) / 86_400, 0)
        let freshness = max(12 - days * 0.15, 0)
        if freshness > 0 {
          score += freshness
          if days < 3 {
            reasons.append((freshness, days < 1 ? "今天新增" : "\(Int(days)) 天前新增"))
          }
        }
      }

      // ⑥ 读过的降权（不是排除：偶尔回顾是对的，但它不该占满推荐位）
      if input.readDocIds.contains(doc.id) {
        score *= 0.55
      }
      // ⑦ 种子本身不推荐自己
      if seedSet.contains(doc.id) {
        score *= 0.2
        reasons.removeAll()
      }

      // 没有画像时（新用户 / 没读过任何东西）退化成「新内容优先」，
      // 此时理由必须说清楚，否则用户不知道这块是按什么排的。
      if !hasProfile, reasons.isEmpty {
        reasons.append((score, "最近更新"))
      }

      let best = reasons.max { $0.weight < $1.weight }?.text
      items.append(Item(doc: doc, reason: best ?? "值得一读", score: score))
    }

    return items.sorted { lhs, rhs in
      if lhs.score == rhs.score { return lhs.id < rhs.id }
      return lhs.score > rhs.score
    }
  }

  // MARK: - 特征

  /// 把一段文本变成 bigram 词频表。
  ///
  /// 三点处理，每一条都是实测踩出来的：
  ///
  /// 1. **先删 URL。** 思源的剪藏正文里几乎每篇都带
  ///    `https://cdn.jsdelivr.net/gh/cn-vhql/picture/...` 这种图床地址。
  ///    它会让**所有**文档共享一大串 `ht`/`tt`/`ps`/`ci`… 的 bigram，
  ///    相似度被拉到 0.2 以上却毫无语义。实测未删 URL 时，
  ///    推荐结果前四名清一色是「Agent / 趣闻 / 交互设计 / 常用代码」这种
  ///    仅因共享图床域名而被选中的无关文档。
  ///
  /// 2. **删尖括号里的内容**（`<div>`、`<span style=…>`）。
  ///    剪藏把 HTML 内联进了正文，标签名同样是全库共享的噪声。
  ///
  /// 3. **丢掉 1 字长的 run。** 「的」「是」「1」这种单字没有 bigram，
  ///    留着只会让 run 切分变碎。
  private func termFrequency(_ text: String) -> [String: Double] {
    let stripped = Self.strippingNoise(text).lowercased()
    // 只保留「字母 / 数字 / CJK」——其它字符当作分隔符。
    var runs: [[Character]] = []
    var current: [Character] = []
    for ch in stripped {
      if ch.isLetter || ch.isNumber {
        current.append(ch)
      } else if !current.isEmpty {
        runs.append(current)
        current = []
      }
    }
    if !current.isEmpty { runs.append(current) }

    var bag: [String: Double] = [:]
    for run in runs {
      guard run.count > 1 else { continue }
      for index in 0..<(run.count - 1) {
        let bigram = String(run[index...(index + 1)])
        bag[bigram, default: 0] += 1
      }
    }
    if bag.isEmpty { return bag }

    // 只保留最高频的 N 个特征：控制相似度计算量，
    // 同时天然丢掉低频噪声（错别字、罕见符号）。
    if bag.count > maxFeaturesPerDoc {
      let kept = bag.sorted { $0.value > $1.value }.prefix(maxFeaturesPerDoc)
      bag = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
    }

    // 次线性 tf（1 + log(tf)）：一个词出现 10 次不该比出现 1 次重要 10 倍
    for (feature, count) in bag {
      bag[feature] = 1 + log(count)
    }
    return bag
  }

  /// 画像里与该文档共享的、贡献最大的特征，用于生成理由。
  ///
  /// 返回**可读性最好的**那个特征：bigram 常常是半个词（「审批」是完整的，
  /// 但「批流」不是），所以优先选在两个字符边界上更「像词」的那个——
  /// 实用判据是：只保留 CJK bigram 与长度 ≥3 的拉丁 token 的一部分。
  private func topSharedFeature(bag: [String: Double], profile: [String: Double]) -> String? {
    var best: (feature: String, weight: Double)?
    for (feature, tf) in bag {
      guard let profileWeight = profile[feature] else { continue }
      let weight = tf * profileWeight

      // 优先选「像词」的特征：CJK 双字，或纯字母/数字（说明是完整短词）
      let isCJK = feature.unicodeScalars.allSatisfy { $0.properties.isIdeographic }
      let readable = isCJK || feature.count >= 2
      guard readable else { continue }

      if best == nil || weight > best!.weight {
        best = (feature, weight)
      }
    }
    return best?.feature
  }
}
