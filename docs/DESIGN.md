# SiYuan Reader 移动端设计稿 v1

> **读法：本文有三轮迭代，最新一轮是第 12 节（已落地）。**
> 第 1–9 节是「笔记列表 + 可写编辑器」方案（**已废弃**，代码已删除，弃用理由与实测记录见 §13），
> 第 11 节是调研修正，第 **12** 节是最终采用的「书架即封面」方案。
> 全文带 ✅ 的平台行为，都是在本地 SiYuan 3.6.1 内核上用真实请求验过的，不是看文档推的。
>
> 版本状态（2026-12-16）：导航容器已换为自绘栈（§12.13），系统 `NavigationView` 退出主流程。
> 本机无 Swift 工具链，渲染效果待 CI 出包后在真机确认。

---

## 0. 当前状态速查

| 问题 | 答案 |
|---|---|
| 现在是什么产品？ | **只读**阅读器，2 tab（书架 / 我），搜索走顶部搜索框 push |
| 写操作存在吗？ | **不存在**。`SiYuanAPI` 只有 5 个只读端点（见 README） |
| 哪些章节还有效？ | §11（调研结论）、**§12（当前方案）**、附录（内核实测数据） |
| 哪些章节已废？ | §1–§9（笔记列表 + 可写编辑器，代码已删，仅存档论证）、§10（已无待定项） |
| 想加回笔记列表怎么办？ | 读 §13 的废弃理由与实测记录，别重走一遍 |
| 导航栈是什么？ | 自绘的 `NavRouter`（`Views/NavStack.swift`），全 App 一个栈、页数上限 6，见 §12.13 |

---

## 1. 结论先行

**（已废弃，历史存档。** 这是 2026-12-14 的方案，后来被 §12 推翻。
保留是为了记住「当初为什么那么想」，以及每一条错在哪，详见 §8.3。**）**

三件事定了：

1. **砍掉卡片流，只做列表。** 列表是默认也是唯一形态，不提供图库切换。
2. **砍掉抽屉侧边栏。** 底部 tab + 导航栏按钮，一级入口全部可见。
3. **v1 编辑器 = Markdown 源码编辑。** 保存时整篇替换正文。

依据在下一节，不认同可以只改这里、不动后面。

---

## 2. 为什么不做卡片、不做抽屉

这两条本来是照 flomo 抄的，调研后都推翻了。

### 2.1 卡片的成本是垂直空间，而笔记首页的主任务是扫标题

- 小屏一屏放不下 4 张卡片（一屏通常 ≤3 张）；列表一屏 7–8 行。
- 笔记 App 首页唯一的工作是「把你送到想看的那篇」，扫标题就是主任务。卡片塞 4 行摘要，是在跟标题抢注意力。
- 主流做法一致：Apple 备忘录是列表/图库可切，Bear 是纯列表 + 分隔线，Obsidian 是纯列表。**没有一个把卡片当默认。**

### 2.2 抽屉式导航的代价有量化数据

NN/g 对 179 名用户 × 6 个真实站点的测试（移动端）：

| 指标 | 隐藏式（汉堡/抽屉） | 组合式（可见 + 隐藏） |
|---|---|---|
| 导航实际被使用率 | 57% | 86%（**1.5×**） |
| 内容可发现性 | 基准 | **高 20%+** |
| 任务难度评分 | 基准 | **低 11%** |
| 任务耗时 | 基准 | **低 15%** |

四个原因：图标可注意度低、信息气味低（图标不说里面有什么）、多一步展开成本、缺标准。
NN/g 的建议：**≤4 个一级入口就直接摆出来**，超过 4 个才考虑隐藏。

**旁证**：印象笔记 2020 年移动端改版的核心动作就是「去抽屉式设计」——旧版首页要在列表栏与笔记页之间来回切换才能找到功能/笔记本/笔记，新版保留底栏「+」、删掉抽屉，官方理由是「用户不需要在抽屉式导航和笔记列表页来回切换，屏效大大提升」。

### 2.3 如果将来要加回卡片，怎么加才对

不是新做一套卡片设计，而是**同一组件的两种密度**（Oxy Bloom NoteCard 的做法）：

| | grid（卡片） | row（列表，v1 采用） |
|---|---|---|
| padding / radius | 16 / 12 | 12 / 8 |
| 标题 | 2 行 | 1 行 |
| 摘要 | 4 行 | 1 行 |
| 标签 | 独立一行 | 折进元信息行 |
| min-height | — | 72（v1 取 64） |

**硬约束：一个屏幕只能用一种分隔策略。** 上面几张卡片、下面几条分隔线，用户会读成两个不同的列表。这是列表设计里最常见的失败模式。

---

## 3. 信息架构

```
Tab 1  书架    3 列封面网格 + 笔记本 chip 筛选     ← 已落地（第 12 节）
Tab 2  我      统计 / 服务器 / 设置               ← 已落地
       搜索    首页顶部搜索框 push 进来的独立页      ← 不占 tab
```

> **本节原方案的 3 tab（笔记/笔记本/搜索）已被第 12 节推翻。**
> 最终结论是「只留一个搜索入口」：一个顶部搜索框 + 不占 tab。
>
> 原论证里仍然成立的部分（保留供参考）：
> - 搜索**不应该和另一个搜索框并存**——两个入口做同一件事，用户不知道该用哪个。
> - Apple 备忘录在 iOS 26 把搜索栏**从顶部移到底部**，官方效率理由是「省掉一次下滑 + 一次点击」。
> - iOS 26 原生给了 `Tab(role: .search)`——搜索被渲染成 tab bar 末端的独立按钮（`https://developer.apple.com/videos/play/wwdc2025/323/`）。
>
> 不成立的部分：当时假设「搜索很重要所以要占一个常驻 tab」。实际上搜索是低频动作，
> 而**正文页占屏时间最长**——把六分之一屏宽长期给一个低频入口是亏的。
> 参考图也证明「顶部搜索框 + 不占 tab」同样自洽。

所以：Tab 1 里**没有搜索框**，只有 chip 行；搜索的全部职责归原来的 Tab 3。

> ⚠️ 上面这段**也是旧方案**（3 tab 版）。iOS 26 的 `Tab(role: .search)` 和 iOS 15 的 tab 内 `.searchable`
> 都未采用。当前实现见 §12：2 tab + 顶部自绘搜索框 push 进 `SearchView`。
> 不采用 `.searchable` 的理由是实测：iOS 15 下切 tab 后搜索框阴影不消失。

---

## 4. 页面规格

### 4.1 Tab 1「笔记」——主列表

```
┌──────────────────────────────────────────────┐
│ 笔记                                    [⋯]  │  ← large title，滚动时收成 inline
│ [全部 618] [置顶 3] [无标签 402] [有图片 87]  │  ← 横向滚动 chip 行，sticky 在顶部
├──────────────────────────────────────────────┤
│ ── 置顶 ──────────────────────────────────── │  ← sticky section header
│ ▌浙商证券 vs 财通证券 2026H1 对比：规模…      │
│ ▌段永平：真正赚钱的 AI 只有一类 · 2 小时前     │
├──────────────────────────────────────────────┤
│ ── 今天 ──────────────────────────────────── │
│  湖蓝配色方案                     14:32      │
│  主色 #4A6FA5，辅助 #E8EDF5 · 设计 · 12 段    │
├──────────────────────────────────────────────┤
│ ── 昨天 ──────────────────────────────────── │
│  MCP 协议踩坑记录                 09:15      │
├──────────────────────────────────────────────┤
│ ── 2026-12-11 ────────────────────────────── │  ← 更早的组显示日期，不显示时间
│  ...                                         │
│                                              │
│         —— 已经到底了 · 共 618 篇 ——          │  ← 明确终止，不是无限滚动
└──────────────────────────────────────────────┘
```

**分组规则**（`updated` 字段在客户端分组，14 位本地时间字符串字典序即时间序 ✅）

| 组 | 范围 | 行内右侧显示 |
|---|---|---|
| 置顶 | `custom-pin="1"` ✅ | 时间 |
| 今天 | 当日 00:00 起 | `HH:mm` |
| 昨天 | 前一日 | `HH:mm` |
| 本周 | 2–6 天前 | 星期几 |
| 更早 | 7 天前以上 | `yyyy-MM-dd` |

置顶组**始终排最前**，即使内容很旧；置顶组内部按 `updated` 倒序。

**为什么日期分组比搜索更重要**：长平列表即使有搜索也难导航，因为搜索要求用户先知道搜什么；分组不需要。分组头 sticky 化，把「无差别长卷」变成「一串地标」。

### 4.2 行规格（可直接写代码的参数）

```swift
HStack(spacing: 12) {
  // 可选缩略图：只在 hasImage 时占位，没有就整列不留空
  if note.hasImage {
    AsyncImage(...)
      .frame(width: 44, height: 44)
      .clipShape(RoundedRectangle(cornerRadius: 8))
  }

  VStack(alignment: .leading, spacing: 3) {
    Text(note.title)                       // .body，1 行
      .lineLimit(1)
    if !note.preview.isEmpty {
      Text(note.preview)                   // .caption，1 行，secondary
        .lineLimit(1)
    }
    HStack(spacing: 6) {                   // .caption2，secondary
      ForEach(note.tags.prefix(2)) { TagChip($0) }   // 最多 2 个，超出显示 +N
      Text("·")
      Text("\(note.paragraphCount) 段")
    }
  }
  Spacer(minLength: 4)
}
.frame(minHeight: 64)
.contentShape(Rectangle())   // 整行可点，含 padding
```

**四条硬规则**

1. **整行是点击目标**，包括 padding。只有标题可点是误触的持续来源。
2. **行内只能有一个点击目标。** 标签不做成可点 chip——用户得瞄准而不是点。改标签走详情页或滑动。
3. **缩略图宽高比统一**（`aspectFill` + 固定 44×44），否则左边缘参差，扫读直接失效。
4. **元信息不能与标题同字号同字重。** 标题 `.body` 默认字重，元信息 `.caption2` + secondary，形成明确主次。

### 4.3 筛选 chip 行

`[全部] [置顶] [无标签] [有图片] [最近 7 天] [标签…]`

- 单选，选中态：accent 填充 + 白字；未选中：次级灰底 + 主文字色。
- **已生效状态必须常显**：chip 高亮 + 结果数，两者都在列表上方。sheet/菜单关掉后列表如果看起来和未筛选时一样，用户会以为数据丢了。
- **Tab 1 不做关键词搜索**，筛选和搜索是两个职责，分别落在 Tab 1 和 Tab 3。
- 「标签…」弹 sheet，列出全库标签 + 篇数（`fetchTagCounts` 已有）。sheet 用 `.presentationDetents([.medium, .large])` 半屏展开 + 原生搜索框——Obsidian 1.16 把菜单/选择器统一改成了半屏 sheet 带搜索，理由是大列表在半屏里比全屏休克式切换更轻。

### 4.4 空状态（三套不同文案，不能复用）

| 场景 | 图标 | 主文案 | 副文案 / 动作 |
|---|---|---|---|
| 首次为空（全库 0 篇） | `tray` | 还没有笔记 | 「点右上角 + 建第一篇」 |
| 筛选为 0 | `line.3.horizontal.decrease.circle` | 没有符合筛选的笔记 | 「清除筛选」按钮 |
| 搜索为 0 | `magnifyingglass` | 没有匹配「xxx」 | 「清除关键词」按钮 |

「筛选为 0」绝不能复用「首次为空」的文案——那是把用户的操作结果当成事实陈述。

### 4.5 交互

**点击行** → `NoteDetailView`（阅读正文，复用现有 `ReaderWebView`）。

**滑动（`.swipeActions`）**

| 方向 | 动作 |
|---|---|
| 右滑（leading，最多 2 个） | 置顶/取消置顶（黄）、标签（紫） |
| 左滑（trailing，最多 2 个） | 移动（蓝）、删除（红，`role: .destructive`） |

**规则一：滑动永远不能是唯一路径。** 同样的四个动作必须在「⋯」菜单里也有一份——滑动对一部分用户完全不可发现。两条外部佐证：
- ServiceNow Horizon 设计系统：每侧 1–3 个，超过 3 个折叠成 ellipsis；且要求「每个滑动动作必须有等价的按钮/菜单入口，以适配读屏与行动不便用户」。
- Monokit 组件库原文：**「A destructive action is held, not tapped. A swipe is already a coarse gesture; pairing it with a single tap to destroy something means a mis-swipe and a mis-tap are one motion apart.」**——误滑和误点是相邻的一个动作，所以删除这个动作要多一道门。

**规则二：删除不做 full-swipe（滑到底直接删）。** 点击红色单元格后还要过一道 `confirmationDialog`。滑动单元格宽度给 72pt 而不是 44pt——手指已经在移动中，瞄准精度比静止点击差。

**长按行** → context menu：重命名 / 移动 / 标签 / 置顶 / 复制 Markdown / 在浏览器打开 / 删除。

> Obsidian 1.16 的更新日志里正好加了同一组：「Added “Rename”, “Move”, and “Delete” quick actions when you press and hold a file or folder in Files on a phone.」——长按出重命名/移动/删除已经是移动端笔记 app 的默认手势词汇。

**下拉刷新** → 重拉第一页，**保留当前筛选与滚动位置**。

**分页**：接近底部 3 行时自动加载下一页 30 条；加载中行内小 spinner；**底部显式终止标记**。

**从详情返回必须保持滚动位置**——这是这套模式里最常被做坏的行为，用 `ScrollViewReader` + 记录首个可见行 id 实现。

### 4.6 Tab 1 导航栏

```
左：[⋯ 设置]             右：[+] 新建
```

- `+` 单击 → **弹出菜单**，两项：「新建笔记」→ `NoteEditorView`（sheet）；「快速记录」→ 直接 `appendBlock` 到今日日记（不存在则建），弹 toast「已追加到今日日记」
- `+` 长按 → 直接进「快速记录」（加速器，不是唯一路径）
- **不放 FAB。** iOS HIG 没有 FAB，主操作应在 toolbar 或内容区。

**为什么快速记录不能只挂在长按上**：长按是完全不可发现的路径，等于这个功能只对写文档的人存在。Obsidian 1.16 的处理是「Added “Capture” to the + menu to open Quick Capture」——进 `+` 菜单，让长按只做加速。Notion 移动端的 `+` 也是块类型菜单而非直接新建。

---

## 5. 新建 / 编辑 / 管理

> **⚠️ 整节已废弃，代码已删除（2026-12-15）。** 本 App 最终形态是**只读阅读器**，
> 没有任何写入路径。`SiYuanAPI+Write.swift` 与它服务的编辑器已从仓库移除。
> 保留本节是为了：如果将来真的要做写入，下面的实测结论能直接用，不用重跑一遍。
> **每条行为都带实测结果，不是推测。**

### 5.1 新建（`NoteEditorView`，sheet）

字段：标题（必填）/ 笔记本（默认当前 tab 上次用的）/ 上级文档（可选，默认根）/ 标签（可选，逗号分隔）/ 正文（Markdown 源码 `TextEditor`）。

保存流程：

```
1. existingTitles(notebookId:parentPath:) 查同级已有标题
2. 重名 → 自动加后缀 "标题 2"，并在保存前用行内提示告知用户
3. createDocument(...) → 拿新 docId
4. 有标签 → setDocumentTags(docId:tags:)
5. 成功 → 本地插入到列表顶部（不重新拉列表，见 6.2 延迟问题）
```

**为什么必须自己消歧**：`createDocWithMd` 对同一 path 重复调用**不覆盖，而是静默建出第二篇同名文档** ✅（实测两次返回不同 id，两篇都真实存在）。服务端不会拒绝重名。

**标题里的 `/` 必须替换成全角 `／`** ✅，否则被当成层级分隔符，文档会建到意外的目录下。

### 5.2 编辑（v1：Markdown 源码）

进入方式：详情页右下「编辑」按钮，或长按行 → 编辑。

```
1. fetchEditableBody(docId:title:) 读回正文
   → exportMdContent 带 frontmatter 且自动插入一个等于标题的 H1 ✅
   → 必须剥掉（stripExportPreamble 已实现），否则每编辑一次多一层标题
2. TextEditor 编辑 Markdown 源码
3. 保存 → replaceDocumentBody(docId:markdown:)
4. 若原有标签 → 重新 setDocumentTags 写回（其实不必，见下）
```

**⚠️ 实测修正（重要）**：之前判断「整篇替换会丢 ial 属性」是**错的**。实测两轮：

- 文档级 ial **完整保留**。`custom-pin="1"` 和 `tags="设计,研究"` 在 `updateBlock` 之后都还在 ✅
- 只有**子块级的 ial**（子块的书签、备注、自定义属性）会随旧子块一起消失
- `blocks.updated` 会更新到替换时刻 ✅（所以列表排序会正常变化）

结论：**v1 不需要在保存后重写标签和置顶状态**，这一步去掉，少一次往返也少一个失败点。UI 上只需提示「正文中的块级书签/备注不会保留」——但这个提示可以放到 v2 的块级编辑里再给。

### 5.3 重命名

`renameDocument(docId:title:)` → **必须本地先行渲染新标题** ✅
原因：`code==0` 后 SQL 查到的 `content` 有 **2–3 秒**索引延迟。改完立刻重拉列表会看到旧标题回弹。

### 5.4 删除

`deleteDocument(docId:)` → **必须本地立即移除该行** ✅
原因：`code==0` 后 SQL 仍能查到该文档，**3–4 秒**后才消失。靠重拉列表验证删除=看到它还在。
删除进思源回收站，不是物理删除，文案可以写成「已移到思源回收站」。

### 5.5 移动

`moveDocuments(fromIds:[toId])` → `toID` 可以是父文档 id 或笔记本 id ✅。
目标选择器：两级列表（笔记本 → 该笔记本的文档树），复用 `DocTreeStore`。

### 5.6 标签

`setDocumentTags(docId:tags:)` → 写 ial 的 `tags`（逗号分隔），内核自动生成 `blocks.tag = "#a# #b#"` ✅；传空数组 = 清空 ✅。

**这是标签功能唯一的写入途径**——`blocks.tag` 是内核派生列，不能直接写。

### 5.7 置顶

思源没有内置 pin。用 `setBlockAttrs {custom-pin:"1"}` 存文档块属性 ✅，取消时写 `custom-pin:""`。

查询：`and d.ial like '%custom-pin="1"%'` ✅（已实测可命中）

---

## 6. 数据层

> **⚠️ 本节已废弃，代码已删除。** `SiYuanAPI+Cards.swift`（卡片流查询）与 `CardModels.swift`
> 已于 2026-12-15 删除。当前数据层只有 `SiYuanAPI+Tree.swift`（一次 SQL 拿全库文档树）。
> 下列 SQL 片段本身仍然正确，只是没有调用方了。

### 6.1 列表查询（现有 `SiYuanAPI+Cards.swift` 基本可用，改名即可）

```sql
select d.id, d.content as title, d.hpath, d.tag, d.updated, d.box,
  (select substr(group_concat(c.content, ' '), 1, 260)
   from (select content from blocks
         where root_id = d.id and type = 'p' and length > 1
         order by rowid limit 3) c) as preview,
  (select count(*) from blocks where root_id = d.id and type = 'p') as pcount,
  (select count(*) from assets where root_id = d.id) as imgcount
from blocks d
where d.type = 'd'
order by d.updated desc, d.id desc
limit 30 offset 0
```

**两个必须坚持的点**

1. **`order by rowid`，绝不能用 `sort`。** 实测同一文档下所有段落块 `sort` 全是 `10`、所有标题块全是 `5`（内核只给容器维护 sort），按 sort 排序得到任意顺序，摘要会张冠李戴。`rowid` 是 SQLite 隐式主键，与块物理顺序一致 ✅。
2. **先 `limit 3` 再 `group_concat`**，否则把整篇拼起来再截断，白传一堆数据。

### 6.2 筛选片段

| 筛选 | 条件 |
|---|---|
| 置顶 | `and d.ial like '%custom-pin="1"%'` ✅ |
| 无标签 | `and (d.tag is null or d.tag = '')` |
| 有图片 | `and exists (select 1 from assets where assets.root_id = d.id)` ✅（`assets` 有 `root_id` 列，不必 join blocks） |
| 标签 | `and d.tag like '%#工作#%'` — 两侧带 `#`，避免 `#工作#` 命中 `#工作台#` |
| 最近 N 天 | `and d.updated >= '20261207000000'` — 14 位字符串字典序即时间序 |
| 关键词 | `and (d.content like '%kw%' or exists (select 1 from blocks b where b.root_id=d.id and b.content like '%kw%'))` ✅ |

关键词搜索走 SQL LIKE 而不是 `/api/search/fullTextSearchBlock`：前者匹配标题+正文且结果可直接拼进列表，后者返回块而不返回文档、还要二次归并。Tab 3 的全文搜索仍然用 fullTextSearchBlock，两者是不同需求。

### 6.3 分页与计数

- `limit 30 offset N`，`count(*)` 单独查一次用于「还有没有下一页」和底部总数。
- **不用 `/api/block/getRecentUpdatedBlocks`**：内部把返回条数硬编码成 16，无法分页，长列表会静默截断。

---

## 7. 文件规划

> **⚠️ 本节整节已废弃。** 这里规划的「Cards→Notes 改名」已经不需要了——
> 那些文件直接删了。当前实际文件结构见 §12.5。

### 7.1 改名（卡片 → 笔记）——已废弃

Cards 这个命名随卡片流一起废掉，避免后来者误以为要重建卡片 UI。

| 现文件 | 改为 |
|---|---|
| `Model/CardModels.swift` | `Model/NoteModels.swift`，`Card`→`NoteItem`，`CardFilter`→`NoteFilter` |
| `Net/SiYuanAPI+Cards.swift` | `Net/SiYuanAPI+Notes.swift`，`fetchCards`→`fetchNotes`，`countCards`→`countNotes`，`fetchCard`→`fetchNote` |
| `cardListSQL` | `noteListSQL` |

`NewNoteDraft`、`SiYuanTime`、`RelativeTime` 保留，名字本来就对。

### 7.2 新增

| 文件 | 职责 |
|---|---|
| `Model/NoteFeedState.swift` | 列表状态：分页、筛选、搜索、分组、局部增删改（含乐观更新） |
| `Views/NoteListView.swift` | Tab 1 主列表 + chip 行 + 分组 + 空状态 |
| `Views/NoteRowView.swift` | 单行（4.2 规格） |
| `Views/NoteDetailView.swift` | 详情：`ReaderWebView` + 底部操作栏 + 「⋯」菜单 |
| `Views/NoteEditorView.swift` | 新建/编辑（Markdown 源码），含重名消歧提示 |
| `Views/TagPickerSheet.swift` | 标签多选（全库标签 + 搜索 + 新建） |
| `Views/MoveTargetSheet.swift` | 移动目标选择（笔记本 → 文档树） |

### 7.3 改造

| 文件 | 改动 |
|---|---|
| `Views/MainView.swift` | `TabView` 从 2 tab → 3 tab，Tab 1 插入 `NoteListView` |
| `Model/AppState.swift` | 加 `noteFeed: NoteFeedState`，加写操作的统一错误处理 |
| `Views/ReaderView.swift` | 抽出正文渲染部分供 `NoteDetailView` 复用（`ReaderWebView` 已可复用，主要是把工具栏动作抽成参数） |
| `README.md` | 删掉「不存在任何写入路径」整节，改成写入接口清单 + 副作用说明 |
| `Views/SettingsView.swift` | 「只读客户端」文案改掉 |

**代码量预估**：新增约 900–1100 行，改造约 150 行，改名涉及 3 个文件。

---

## 8. 视觉基调

Bear 值得抄的一句话：**「正文即界面」**——阅读页把 chrome 压到最低，正文本身就是设计。我们已有 `ReaderWebView`，方向不变。

> **⚠️ 本节已被第 12 节取代。** 原方案「只用系统语义色」在实测微信读书配色后被推翻：
> 系统语义灰 `#F2F2F7` 偏紫，和「书卷气」要的中性冷灰差得能看出来。
> 现在 `Theme/Palette` 是一套自定义 token（仍用 `UIColor { traits in }` 动态构造，深色模式无损）。

配色：见第 12.2 节的实测色表。

## 9. 落地顺序

> **⚠️ 本节已废弃。** 下表是「笔记列表 + 可写编辑器」方案的施工顺序，**一步也没执行**，
> 该方案被 §12 推翻。实际采用的书架方案落地顺序见 §12.6。
> 这里保留原表只为说明：当初设想的十个步骤里，第 5–8 步全部是写操作，而最终一个都没做——
> 这就是「只读」定位的价值，它一次性干掉了近一半工作量。

| # | 内容 | 验证点 |
|---|---|---|
| 1 | 改名 Cards→Notes，加 `NoteFilter.pinned` | 能编译，SQL 仍返回数据 |
| 2 | `NoteFeedState`：分页 + 筛选 + 分组 + 局部更新 | 无 UI 也应可单测分组逻辑 |
| 3 | `NoteListView` + `NoteRowView`（只读列表）；搜索独立成 tab（原 Tab 3 改造） | 618 篇能翻到底，滚动不跳；两个搜索入口不存在 |
| 4 | `NoteDetailView`（复用 ReaderWebView）+ 滑动/菜单接只读动作 | 点击/返回位置保持 |
| 5 | `NoteEditorView` 新建 + 重名消歧 | 建出文档标题正确、不重名 |
| 6 | Markdown 源码编辑 + 保存 | 保存后正文对、标题不变、**标签和置顶还在** |
| 7 | 重命名 / 删除 / 移动 / 标签 / 置顶 | 各自验证延迟期的本地乐观更新 |
| 8 | 快速记录（长按 + → appendBlock 到今日日记） | 不碰既有块 |
| 9 | 空状态三套 + 到底标记 + 停止加载 | 筛选为 0 的文案与首次为空不同 |
| 10 | README / SettingsView 文案 | 与实际能力一致 |

---

## 10. 待定 / 需要你拍板

1. ~~**Tab 2「笔记本」是否保留？**~~ **已解决（第 12 节）**：不保留独立的「笔记本」tab。
   Tab 2 变成了「我」（统计 / 服务器 / 设置），笔记本的层级浏览由 `ShelfView` 的 chip 筛选 +
   `BookDetailView` → `ChapterListView` 承担，且比 tab 更深但路径更短（选笔记本→选书→目录，共 3 次点击）。
2. **置顶是否要做？** 需要写 `custom-pin` 块属性，会给用户数据加一个思源本身不认识的属性（思源忽略未知属性，无害）。如果不想动用户数据，v1 可以先只做「最近 7 天」。
3. **快速记录的目标文档**：固定「今日日记」（`/daily note/2026/12/2026-12-14`）还是让用户选一次默认文档？前者更符合闪念捕获，后者更可控。
4. **编辑器是否要实时预览？** v1 我建议**不要**——`TextEditor` 纯源码，键盘上方一条 Markdown 快捷栏（标题/加粗/列表/引用/待办）就够。实时预览会让 sheet 里的布局在键盘弹出后严重受限。

   补充证据：Apple 备忘录在 iOS 26 才刚加 Markdown 导入/导出，而且**明确不支持在 app 内书写 Markdown 语法**、也不给 Markdown 渲染样式。Bear 是「混合编辑器」——能看到语法符号，同时看到格式变化。两条路都成立，但都不需要「双栏预览」。**双栏预览是 iPad/桌面形态，不是手机形态。**

5. **最低系统版本要不要从 iOS 15 提到 iOS 17？** 这一条是本轮调研逼出来的新问题。

   Liquid Glass 的那批 API（`Tab(role: .search)`、`.tabBarMinimizeBehavior`、`.searchToolbarBehavior`、`.buttonStyle(.glass)`、`ToolbarSpacer`、`.glassEffect`、`.navigationTransition(.zoom)`）全部要求 **iOS 26.0+**。当前 `project.yml` 写的是 `deploymentTarget: iOS 15.0`，等于每一处都要 `if #available(iOS 26, *)` 分叉，代码量翻倍、测试面翻倍。

   三个选项：
   - **A（推荐）：提到 iOS 17.** 这是自己的客户端，不是要上架的产品。iOS 17 拿到 `NavigationStack`、`.scrollTargetBehavior`、`.symbolEffect`，代码只写一套；iOS 26 的 Liquid Glass 用 `if #available` 局部增强（tab bar / 工具栏），不增强也不难看。
   - B：维持 iOS 15，完全不用 iOS 26 API。代价是用不上 `.tabBarMinimizeBehavior`（滚动时收起 tab bar，正文多出一整行），也拿不到 `Tab(role: .search)` 的原生搜索 tab。
   - C：直接提到 iOS 26。代码最干净，但设备要求最苛刻。

   > **最终决定：走 B（维持 iOS 15）。** 理由是 §11.2 列的那些 Liquid Glass API
   > 全部只影响观感，不影响任何功能；而 iOS 15 能覆盖的设备多得多。本项目已经用
   > 自定义 `Palette` + 自绘搜索框 + 自绘 tab 样式拉齐了视觉，不用系统新 API 也不难看。

---

## 11. 第二轮调研带来的修正

这一轮去看「更现代化的移动端笔记软件现在在做什么」，结论不是推翻原稿，而是**修掉 7 个具体决定**。改了的条目已在正文里直接改，这里是索引与依据。

### 11.1 已采纳的修正

| # | 原稿 | 改为 | 依据 |
|---|---|---|---|
| 1 | Tab 1 顶部灰搜索框 + Tab 3 全文搜索 | **Tab 1 不做搜索**，搜索全部归 Tab 3，iOS 26 用 `Tab(role: .search)` | 两个入口做同一件事；iOS 26 备忘录把搜索移到底部省掉两步操作 |
| 2 | 快速记录只挂长按 `+` | **进 `+` 菜单**（新建笔记 / 快速记录），长按只做加速器 | 长按不可发现；Obsidian 1.16 把 Capture 放进了 `+` 菜单 |
| 3 | 滑动删除一步到底 | 点红色单元格后**再过一道 confirmationDialog**，单元格宽 72pt | 误滑和误点是相邻动作；ServiceNow/Monokit 都要求每侧 ≤3 且有等价菜单入口 |
| 4 | 标签 sheet 全屏 | 半屏 `.presentationDetents([.medium, .large])` + 原生搜索 | Obsidian 1.16 把菜单/选择器统一改成半屏 sheet 带搜索 |
| 5 | （未写） | 长按行的菜单明确颁「重命名/移动/删除」 | Obsidian 1.16 新增的正是这三个 |
| 6 | 编辑器快捷键栏（未定形） | **上下文按钮**：光标在列表/表格/代码块里时工具条换一组按钮 | iOS 26 备忘录 adaptive toolbar 同做法 |
| 7 | （未写） | 详情页用 `matchedTransitionSource` + `.navigationTransition(.zoom)` 做缩放转场 | iOS 26 原生能力，零成本拿到「从行长成页面」 |

### 11.2 iOS 26 可直接用的 API（全部来自 WWDC25 session 323）

```swift
// tab bar 滚动时收起（正文多出一整行）
TabView { … }.tabBarMinimizeBehavior(.onScrollDown)

// 搜索 tab（渲染成 tab bar 末端的独立按钮，点开才展开输入框）
Tab(role: .search) { NavigationStack { SearchTabContent() } }

// 底部栏：筛选 + 弹性间距 + 系统搜索 + 新建
ToolbarItem(placement: .bottomBar) { FilterPicker() }
ToolbarSpacer(.flexible, placement: .bottomBar)
DefaultToolbarItem(kind: .search, placement: .bottomBar)
ToolbarSpacer(.fixed, placement: .bottomBar)
ToolbarItem(placement: .bottomBar) { NewMessageButton() }

// 搜索框最小化成图标，不占一整行
.searchable(text: $searchText).searchToolbarBehavior(.minimize)

// 胶囊按钮 / 玻璃按钮
.buttonBorderShape(.capsule)
.buttonStyle(.glass) / .buttonStyle(.glassProminent)

// 自定义玻璃（不需要就别用）
.glassEffect() / .glassEffect(.regular.tint(.green)) / .glassEffect(.regular.interactive())

// 弹性间距把工具栏项分组（同组共享一个玻璃胶囊，不写代码也是默认行为）
ToolbarSpacer(.fixed)

// 半屏 sheet + 磨砂背景
.presentationDetents([.height(180), .medium, .large])
.presentationBackground(.thickMaterial)

// 缩放转场
.matchedTransitionSource(id: "x", in: namespace)
.navigationTransition(.zoom(sourceID: "x", in: namespace))
```

**两条要注意的坑**

1. **工具栏图标不要手写 `Image(systemName:)` 代替 `Label`**。iOS 26 里图标类工具栏项会自动共享玻璃胶囊；文本按钮、`SystemItem.done`/`.close`、`.prominent` 样式按钮各自独立背景。我们的 `+` 和 `⋯` 都是图标，默认就能共享，不要额外包一层。
2. **`.searchable` 在 iOS 27 上有行为变化**（Apple 开发者论坛 2026-09）：`.navigationBarDrawer(displayMode: .automatic)` 在 iOS 27 上首次进入页面时**搜索框默认隐藏**，要下拉才出现；iOS 26 上可见。不想腻烦就**别依赖导航栏抽屉式搜索**，直接用 `Tab(role: .search)` 或底部搜索栏。

### 11.3 看过但没采纳的

| 做法 | 谁在做 | 为什么不抄 |
|---|---|---|
| 卡片流首页 | flomo、Capacities | 已在 2.1 论证：小屏一屏 ≤3 张，抢标题注意力 |
| 双向链接/图谱 | Obsidian、Lionote、Roam | 思源本身有，但这是**阅读与写作之后**的需求，不是首页导航需求 |
| 块级编辑器（`/` 命令） | Notion、思源自身 | 手机端 `/` 输入比点工具栏慢；Notion 自己在移动端就是用「键盘上方工具条 + `+` 块菜单」**取代**了桌面端的 `/` |
| AI 摘要 / 语义搜索 | Evernote、Craft、Summit | 需要 embedding 索引与网络，与我们「直连本地内核、零中间层」的定位冲突；且思源内核侧已经有向量能力，不在客户端做 |
| 语音转写 | Apple 备忘录、Obsidian 1.16（Android）、Lionote | 客户端做不了端上全局转写（需 SFSpeechRecognizer + 权限链），v2 再说 |
| Apple Watch / 小组件 / CarPlay | Apple 备忘录、Obsidian、Bear | 都是捕获入口，不是 v1 范围 |

### 11.4 一个值得记住的行业共识（捕获 / 归档分离）

多做调研后反复出现同一条原则，值得写进设计约束：

> **捕获和归档是两个不同的活。捕获花几秒、几乎不需要注意力；归档需要判断（哪个项目？是任务还是笔记？谁能看？）。强行同时做，结果只有两种：人不捕获了，因为太麻烦；或者乱归档，因为赶时间。**
> —— Kevin Horek

对应到本设计的两条硬约束：

1. **长按 `+` / 「快速记录」必须跳过所有选择**（不选笔记本、不填标题、不加标签）——它就是「捕获」，不归档。
2. **新建笔记表单不应该是全屏深路径。** Obsidian 1.16 在这个点上走得更远：Quick Capture 在 iPhone 上可以用 **on-device 生成短标题**（需 Apple Intelligence，默认开启、可按位置关闭）——不逼用户当场想标题。我们 v1 简单用「未命名笔记 + 时间」，但**表单不能因为想逼标题而拦住保存**。

---

## 12. 第三轮：书架即封面（已落地）

### 12.1 结构与依据

首页改成「微信读书式」：搜索框 → 笔记本筛选 chip → 横滑统计卡 → 按笔记本分组的 3 列封面网格 → 散篇入口。

与旧方案（列表）的关键取舍：

| 取舍 | 决定 | 依据 |
|---|---|---|
| 列表 vs 封面网格 | **封面网格** | 全库顶层文档只有 **28 篇**，3 列 × 10 行 = 一屏半，正好是「书架」的规模；617 篇是**叶子**文档，不在首页出现 |
| 笔记本各做分组 vs chip 筛选 | **chip 筛选，下面永远只有一块网格** | `实践` 笔记本 246 篇，分组后是 82 行超长网格，滚动体验崩溃 |
| 散篇是否进网格 | **不进**，汇总成 `散篇 N 篇` 入口 | 无子文档的顶层文档封面化没有信息量（它没有「章节」） |
| Tab 结构 | **2 tab：书架 / 我** | 参考图证明「只留一个搜索入口 + 不占 tab」同样自洽；tab bar 每格从 130pt 变 195pt |

### 12.2 色板（从参考图逐像素采样，非估算）

采样方法：PIL 直接读原图（924×2000px），换算比 `924/390 = 2.369 px/pt`。

| token | Light | Dark | 说明 |
|---|---|---|---|
| `canvas` | `#F3F4F6` | `#1B1C1E` | **不是白色**。比系统 `#F2F2F7` 更冷、紫色更少。换成这个色是整套观感提升最大的单一改动 |
| `surface` | `#FFFFFF` | `#242528` | 卡片/chip 底 |
| `surfaceMuted` | `#ECEDF1` | `#2C2D31` | 搜索框底 |
| `controlFill` | `#EAEBED` | `#2C2D31` | 通栏按钮底 |
| `hairline` | `#EFEFEF` | `#2E2F32` | 1/3pt 分隔线 |
| `textPrimary` | `#111214` | `#E8E9EB` | |
| `textSecondary` | `#6F7072` | `#8E8F93` | |
| `textTertiary` | `#A0A1A4` | `#63646A` | |
| `accent` | `#3E8EF7` | `#4C93F8` | 采样最饱和像素 `#438EFF` |
| `tabBar` | `#FAFAFA` | `#17181A` | 无毛玻璃 |

三条比色值更重要的规则：

1. **全页零阴影、零边框。** chip 无描边，卡片无 shadow。层次**完全靠填充色对比**（白卡压灰底）。
2. **圆角只有三档**：卡片 12 / 按钮 8 / 搜索框与 chip = 全圆角胶囊。没有第四种。
3. **暗色下 `surface` 必须比 `canvas` 亮**，保持「卡片浮起」。反过来会让界面像一块凹陷的黑色面板。

### 12.3 尺寸（实测，恰好整除屏宽）

```
21.5 + 103 + 19 + 103 + 19 + 103 + 21.5 = 390  ✓
```

- 封面 **103 × 151pt**（比例 1:1.466 ≈ 2:3），列间距 19、行间距 16
- 统计卡 **142 × 109pt**，圆角 12，内边距 14，卡间距 15
- 搜索框高 **36pt**，chips 高 34、间距 10
- 通栏按钮高 44、圆角 8
- 封面可用宽 `103 − 2×10 = 83` → 两汉字最大 **38pt** → 版式 **36pt serif + 字距 4**（44pt 会溢出）

### 12.4 需要解释的实现细节

| 位置 | 做法 | 理由 |
|---|---|---|
| `Theme.swift` `CoverPalette.index(for:)` | **FNV-1a 手写哈希** | 不能用 `String.hashValue`：Swift 哈希带每进程随机 seed，重启后同一本书会换色 |
| `ShelfModels.swift` `buildTree` | 用 **`path` 连边**，不是 `parent_id` | 思源文档的 `parent_id` 恒为空串（实测 `count(*) where type='d' and parent_id != ''` = 0） |
| `ChapterListView` 缩进 | **只对前 2 层缩进**（4/20/36/44 封顶），第 3 层起用左侧 2pt 竖线 | 库最深 5 层，每层 16pt 缩进会吃掉 80pt 屏宽，标题只剩不到 100pt |
| `BarAppearance.apply()` | 强制 **nav bar** 不透明 | 这套画布是纯色，系统默认毛玻璃会透上来变脏色 |
| `Views/AppTabBar.swift` | 底部栏**自绘**，不用 `TabView` | 系统 tab bar 是 tab 内容的兄弟节点，半透明与 push 不消失都治不了，见 §12.9 |
| `webassets/app.css` | `--bg: #1b1c1e`（暗）与原生 canvas **完全同色** | 进出阅读页不跳色。衔接感靠「一模一样」而不是「几乎一样」 |
| `ReadingProgress` | 只写 `UserDefaults`，存 `lastOpened` / `dailySeconds` / `monthlyDocs` | 纯本地，打开「我」页零请求、永远瞬时 |
| `ReaderView` 计时 | `@State sessionStart` + `onAppear`/`onDisappear` 算差值 | 不用 Timer 累加：App 被杀时 Timer 会漏记，而差值是幂等的 |

**没有照抄参考图的一处**：统计卡显示「37 篇」而不是「小于 1 分钟」。阅读时长在小样本下会长期停在「小于 1 分钟」，这个数字不提供任何信息；篇数至少反映「本月动过多少东西」。

### 12.5 文件规划（已落地）

```
SiYuanReader/
├─ Theme/
│  ├─ Theme.swift        Palette / Metric / Typo / CoverPalette / BarAppearance
│  └─ Components.swift   ShelfSearchField / FilterChip / StatCard / MiniBars /
│                        WeekDots / WideButton / SectionHeader / BookCover / BookCell
├─ Model/
│  ├─ ShelfModels.swift  ShelfNode / ShelfRow / Book / ShelfSection / ShelfStore
│  └─ ReadingProgress.swift
├─ Net/
│  └─ SiYuanAPI+Tree.swift   fetchDocTree（走 /api/query/sql readonly）
└─ Views/
   ├─ ShelfView.swift        书架首页
   ├─ BookDetailView.swift   扉页（封面 + 继续阅读 + 目录预览）
   ├─ ChapterListView.swift  章节目录 + LooseDocsView
   ├─ MainView.swift         2 tab + MeView（自绘底部栏）
   └─ AppTabBar.swift        底部栏本体
```

**本次删掉的**：`DocListView.swift`（224 行，逐层 `listDocsByPath` 的老实现）、`DocNode`、`DocFileEntry`、`SiYuanAPI.listDocs`。理由：新树一次 SQL 拿全量，旧实现展开三层要三个来回；两个实现并存只会让后来的人选错。

### 12.6 书 vs 文稿：两种封面（2026-12-15 补）

**问题**：书架一墙算法生成的渐变封面，一本书（有子文档）和一篇稿子（无子文档）长得一样。
用户点开前无法预期「这里进去是目录还是正文」。

**决定**：同一个 `BookCover` 里按 `Book.kind` 分叉成两个实现，差别做在**形状**上而不是颜色上——颜色是 FNV 散列出来的，靠颜色区分等于没区分。

| 维度 | 书（`VolumeCover`） | 文稿（`PaperCover`） |
|---|---|---|
| 底 | 渐变（20 组色板之一） | `Palette.surface` 白纸 |
| 书脊 | 左侧 9pt 压暗渐变 + 1pt 高光 | 无（改左侧 1.5pt 装订线，颜色取自该书 accent） |
| 厚度 | 右侧 3pt 压暗渐变 | 无 |
| 纹理 | 极淡几何圆 / 三点 | 9 条 0.5pt 稿纸横线 |
| 主视觉 | 书名（5 种版式：plain / topBand / watermark / banner / emojiHero） | 首字大字 + 顶部 6pt 色带 + 底部「文稿」 |
| 角标 | 右下 `N 章` | 无 |
| 格子副标题 | `book.closed` + 「全书 N 篇」 | `doc.text` + 更新日期 |

两个刻意的细节：

1. **格子副标题不用 `Book.subtitle`**。书的角标已经写了「N 章」，副标题再写「N 章」是同一信息占两行；改成全书篇数（角标给不出）。
2. **`BookCover` 的外描边按 kind 分叉**：书用 `white.opacity(0.12)` 内发光（深色渐变上提亮轮廓），文稿用 `Palette.hairline` 细边（白纸上白边看不见）。

目录页（`ChapterListView`）同步补了三态图标，因为那里没有封面，需要另一个信号接上：
`folder`（容器，只能展开）/ `book.closed`（有正文也有章节）/ `doc.text`（单篇）。
散篇列表（`LooseDocsView`）无 emoji 时也占位一个 `doc.text`，否则该行比相邻行左移 7pt，整列标题参差不齐。

### 12.7 「目录 → 正文闪退上一页」：栈深 ≥3 的发布闸门（2026-12-15 补）

**症状**：书架点文稿正常、搜索进正文正常，唯独「书籍卡片 → 扉页 → 目录 → 点文档」进去后闪一下退回目录（早期版本是退回扉页）。

**根因**：这是全 App 唯一一条 **4 层**路径（书架 → 扉页 → 目录 → 正文）。iOS 15 的 `NavigationView` 有一条退化行为——
**栈深 ≥3 时，栈里任意一层因 `@Published` 重绘一次，系统就把上面几层一起弹掉**。
2 层路径（书架 → 文稿、搜索 → 正文）不触发，所以另外两条入口一直好的，掩盖了问题。
`ReaderView.onAppear` 会写阅读进度（`markOpened`），观察它的 `BookDetailView` / `ShelfView` 随即重绘 → 栈被弹掉。
苹果论坛同一现象：<https://developer.apple.com/forums/thread/665369>、<https://developer.apple.com/forums/thread/690069>（后者明确描述 3 层整栈弹回）。

**改法**：按「可见性」控制发布，而不是靠延时。

| 机制 | 位置 | 作用 |
|---|---|---|
| `visibleObservers` / `readingDepth` / `canPublish` | `ReadingProgress.swift` | 有人看且没阅读页压着才允许发布 |
| `needsRefresh` 记账 + `flushIfPossible()` | 同上 | 闸门关着只记账，开闸后带上 0.4s 转场延迟补发一次 |
| `.tracksReadingProgress()` | `Views/ReadingProgressVisibility.swift` | 观察者用 `@State isRegistered` 配对登记/注销，挡住 `onAppear`/`onDisappear` 不成对导致的计数漂移 |
| 目录页去掉 `store` | `ChapterListView.swift` | 它本就不读 `store`，而 `ShelfStore` 有 4 个 `@Published`——挂着它等于在深栈上开一条无用的重绘通道 |

三处观察者（`ShelfView` / `BookDetailView` / `MeView`）都换成 `.tracksReadingProgress()`；
`ReaderView` 用 `readingAppeared()` / `readingDisappeared()` 声明「阅读中」。

两个刻意的取舍：

1. **延时保留但不单独依赖**。0.4s 只解决「转场中那一帧」，栈深 ≥3 时延时只是把弹回推迟到你眼前——所以必须有闸门。
2. **写盘始终同步**。`mostRecentDocId` 直接读 `UserDefaults`，「打开后立即退出」不丢记录；闸门只影响统计数字何时刷新，而用户看不到统计的那段时间本来也不需要它刷新。

---

### 12.8 阅读路径的四项收口（2026-12-15 补）

> ⚠️ **第 1、5 条已被 §12.9 推翻**：系统 tab bar 治不住，底部栏改为自绘。
> 下面保留当时的分析，因为「为什么 `transform` 方案时有时无」是自绘的直接理由。

1. **目录页、正文页不再显示底部 tab。**

   表面看是「`hidesTabBar` 没生效」，实际是 `TabBarHidden.swift` 里的**幂等性 bug**：
   判据写成了 `guard tabBar.isUserInteractionEnabled != hidden else { return }`。
   `isUserInteractionEnabled` 在**新建的 tab bar 实例**上初值就是 `true`，此时若 `hidden == true`，
   两值「不等」的假设不成立（`true != true` 为假）→ 直接 return，`transform` 从没被写过。
   切 tab、`TabView` 换实例、`BarAppearance` 重建之后都会拿到这样的新实例，
   于是「阅读页底部还顶着 tab」时有时无。**改为每帧照着目标状态幂等写入**，不再用残留值做判据。

   另外：**没有**改成 iOS 16 的 `.toolbar(.hidden, for: .tabBar)`。它让 tab bar 真正退出布局、
   bottom safe area 变化、`TabView` 重排子树——而 iOS 15 `NavigationView` 在 push 转场中
   遇到这次重排会弹回（正是 §12.7 的 bug）。本项目是 `NavigationView + .stack`，不是 `NavigationStack`。

2. **扉页目录显示全部章节**（原 `prefix(4)`）。原先只给 4 条 + 「全部 N 章」跳转，
   代价是「这本书有哪些章」必须再跳一层才知道；而省下的只是一点滚动。

3. **正文页底部「下一篇」条，支持点击与顶部下拉。**

   | 机制 | 位置 | 说明 |
   |---|---|---|
   | `ShelfStore.siblings(of:)` | `Model/ShelfModels.swift` | 从根逐层下探，返回含该文档的那一层节点数组 |
   | `nextEntry(after:)` | `Views/ReaderView.swift` | 同目录下**下一个非容器**节点；只读一次快照，不 `@ObservedObject` store |
   | `overlay(alignment: .bottom)` + `homeInset` | 同上 | 条浮在正文上，底部留白由 JS 让出（见下一行） |
   | `bottomInset` → `--bottom-inset` | `ReaderWebView.swift` ↔ `webassets/app.css` / `reader.js` | 原生算好 pt 值下发成 CSS 变量，`body { padding-bottom: calc(40px + var(--bottom-inset)) }` |
   | `onPullNext` / `touchmove` 阈值 84pt | `reader.js` | 手势必须做在 JS 里，`WKWebView` 的 scrollView 会吃掉 SwiftUI 手势 |

   **为什么留白走「原生算 → JS 设」而不是 `safeAreaInset`，也不是 `env(safe-area-inset-bottom)`：**
   `safeAreaInset` 会被 SwiftUI 用来收窄 `WKWebView` 的高度，而正文的滚动位置与「顶部下拉」判定都在 JS 里，
   高度一变就要重算，反而更容易错位；`env(safe-area-inset-bottom)` 在铺满屏的 webView 里实测拿到 **0**（
   webView 自己不看安全区）。所以这里只让 Swift 算一个数字，`body` 的 `padding-bottom` 承担「让位」，
   webView 本身仍然 `ignoresSafeArea(.bottom)` 铺到屏幕底——这样平色纸一直铺到家指示条下面，暗色下不会露黑边。

   **`homeInset` 的算法：** 直接读 **window 的屏幕级安全区**（`TabBarController.windowBottomInset`）。
   它等于家指示条高度（竖屏 34 / 横屏 21 / iPhone SE 0），**不含** tab bar 那一段——
   而本页的 `safeAreaInsets.bottom` 是 83pt（tab bar 49 + 家指示条 34，`UITabBarController`
   给子控制器加的）；若走「83 减去 tab bar 实测高度」那条路，还得额外处理 iPadOS 18 的顶部 tab bar。
   不用减、不需要知道 tab bar 多高、转屏自动对。
   也不写死 34：横屏 21、无指示条机型 0，硬编码在转屏后立刻错位。

   `GeometryReader` 本身只用来让 `geo.size` 随转屏刷新（安全区是每次 body 重算时重读的）。

   **只给「同目录」下一篇**，不跨目录：读完一本书最后一章跳到另一本书第一章会让「下一篇」变成不可预测的传送门。
   没有下一篇时整条不渲染、`contentInset` 也就只剩 `homeInset`。

   **`contentInset` 每次都发绝对值、不做增量累加**：条出现/消失、转屏、iPad 分屏恢复只会让这个数变成另一个绝对值，
   累加式更新在这些场景里会越积越多。页面 `ready` 之前到达的值会被暂存，`ready` 后补发一次。

4. **散篇不再是一张入口卡，而是直接铺进书架封面网格。**
   删除 `LooseDocsCard`、`LooseDocsView`、`ShelfRoute.looseDocs`、`ShelfStore.looseDocs(notebookId:)`、
   `ShelfSection.looseCount/totalCount`。区头按实际成分写「N 本 · M 篇散篇」。
   理由：散篇和书是同级内容，通栏卡把它们降格成「入口」，点进去还要在纯文字列表里再找一次。
   区分靠封面本身：`PaperCover`（白纸 + 稿纸线 + 装订线）vs `VolumeCover`（渐变 + 书脊）。

5. ~~**底部 tab 不再被滚动内容压住。**~~（已由 §12.9 的自绘栏取代）
   iOS 16+ 的 tab bar 默认半透明（iOS 26 是玻璃），内容会从底下穿过去。
   `MainView` 加 `OpaqueTabBarBackground`：`.toolbarBackground(Palette.tabBar, for: .tabBar)` +
   `.toolbarBackground(.visible, for: .tabBar)`。两行都要——`.visible` 让背景带存在（否则滚动边缘会隐去），
   上色那行把玻璃换成实色。iOS 15 走 `BarAppearance.apply()` 的旧路径，不需要这个。

---

### 12.9 底部 tab bar 改为自绘（2026-12-15 补，推翻 §12.8 第 1、5 条）

**症状**：上一版仍有两个问题，时有时无——① 目录页/正文页底部**还顶着 tab**；
② 书架滚动时 tab bar **变成半透明**，内容从底下穿过。

**根因（两条其实是同一个）**：系统的 tab bar 归 `UITabBarController` 所有，
是所有 tab 内容的**兄弟**节点，不是子节点。于是：

| 症状 | 为什么上一版治不了 |
|---|---|
| push 后不消失 | 只能用「让栏退出布局」或「`transform` 移出屏幕」。前者的 safe area 变化会让 iOS 15 `NavigationView` 在转场中弹回（§12.7）；后者一旦系统重建 tab bar 实例，写入就丢了——这就是「时有时无」 |
| 滚动后半透明 | `UITabBarAppearance` 对新建实例无效；`.toolbarBackground(…)` 在 `TabView` 上偶发被忽略。两套 API 各有各的不生效场景 |

**决定：不跟系统 tab bar 搏斗，自己画一条。**

| 机制 | 位置 | 说明 |
|---|---|---|
| `AppTabBar` | `Views/AppTabBar.swift` | 49pt 高 + 顶部发丝线，背景 `Palette.tabBar` 自己填；`.ignoresSafeArea(edges: .bottom)` 让家指示条那 34pt 也被铺满 |
| `MainTab` 枚举 | 同上 | 两个 tab：书架 / 我 |
| `.safeAreaInset(edge: .bottom, spacing: 0)` | `Views/MainView.swift` | 挂栏。用 inset 而不是 `overlay`，滚动的最后一行才会自动让出 49pt —— **已被 §12.11 推翻**：iOS 15 的 `NavigationView` 不保证把外层 inset 透传给内部滚动页，现在改为 `overlay` + 一级页各自补 `Metric.tabBarHeight` |
| `TabBarState` | `Theme/TabBarState.swift` | `@Published isHidden` + 计数 + 0.35s 恢复延迟。`hidesTabBar()` 只是往里增减计数，**不改任何布局** |
| `TabBarHost` | `Views/MainView.swift` | 把 `TabBarState` 的订阅关在这个小视图里，转场中不去重算 `MainView.body` |
| `WindowSafeArea.bottomInset` | `Theme/WindowSafeArea.swift` | 从原 `TabBarController.windowBottomInset` 摘出来——隐藏 tab bar 的逻辑搬走了，但「屏幕级底部安全区」这个能力阅读页还要用 |

**三个刻意的取舍**：

1. ~~**隐藏时只降不透明度，不撤销 `safeAreaInset`。**~~（§12.11 已改：栏改 `overlay`，这段死区不再存在）
   撤销会让 safe area 变化、子树重排，
   而 iOS 15 `NavigationView` 在转场中重排就会弹回。代价是被 push 的页面底部多留 49pt 空白——
   它们都是画布色的滚动页，看不出来；阅读页整页 `ignoresSafeArea(.bottom)`，完全不受影响。
2. **两个 tab 的内容都常驻**（`opacity` + `allowsHitTesting` 切换，而不是 `if`），
   与系统 `TabView` 行为对齐：切走再切回来，滚动位置和筛选状态都还在。
3. **因此新增环境键 `\.isTabActive`。** 看不见的那一页收不到 `onDisappear`，
   而 §12.7 的发布闸门靠「观察者是否可见」计数。`tracksReadingProgress()` 现在必须
   「在屏幕上 **且** 所在 tab 是当前 tab」才算观察者，否则「我」这一页会永远挂在名单上，
   计数永不归零，闸门失效 → 深栈弹回的老 bug 会复活。

**删掉的**：`Theme/TabBarHidden.swift`（`TabBarController`，用 `transform` 藏系统栏）、
`MainView` 里的 `OpaqueTabBarBackground`、`BarAppearance.apply()` 中的 `UITabBarAppearance` 部分。


---

### 12.10 返回书架时 tab 延迟、嵌套目录的呈现（2026-12-15 补）

**症状 A**：从阅读路径（扉页/目录/正文）返回书架后，底部 tab 要过几秒才出现。

**根因**：上一版用 `depth += 1 / -= 1` 计数 + 0.35s 延迟恢复，两个问题：

| 问题 | 机制 |
|---|---|
| 计数会漂 | `onAppear` / `onDisappear` 在 iOS 15 `NavigationView` 上并非严格成对（快速连点返回、转场被打断、被 sheet 盖住都会多算/少算）。漂高一次，栏就再也不回来，直到某次 pop 恰好补回 0 |
| 延迟在赌顺序 | 0.35s 内若又有页面 `hide()`，恢复被取消并重新计时；连 pop 几层就叠成肉眼可见的迟到 |

**修法（三层，`Theme/TabBarState.swift`）**：

| 层 | 做法 | 为什么 |
|---|---|---|
| 状态表示 | `Set<ObjectIdentifier> owners` 取代计数器 | 每个页面持有一个 `TabBarOwnerToken`（`@State` 持有，生命周期跟随视图实例）；登记/注销**幂等**，「回调不成对」在原理上不再能污染状态 |
| 恢复时机 | 保留 0.15s 延迟，但**可自我取消**：任何 `hide()` 取消它，触发时再检查集合是否仍为空 | 只为盖住「旧页注销 → 新页登记」的空窗（push 时两者紧邻，中间集合会短暂为空） |
| 确定性信号 | `ShelfView.onChange(of: route)` 变回 `nil` 时调 `TabBarState.shared.showAllImmediately()` | `route` 由 `PushDestination` 的 `isActive` set 闭包写入，**与转场动画无关**，也不依赖回调配对。回到根是可观测事实，不需要推断 |

**症状 B**：书籍介绍的「目录」里，有的条目下面还有子目录，有的就是一篇文档，呈现方式待定。

**决定**：扉页目录与目录页都改为**扁平阅读顺序 + 缩进**（用户选定），「下一篇」保持**同级连续**（用户选定）。

**根因**：思源的树是「文件夹 / 文件」两态，而书是线性的。旧代码三处各自在 `flatten()` 上做过滤，于是踩了同一个坑：

| 位置 | 旧实现 | 后果 |
|---|---|---|
| `BookDetailView.firstChapter` | `flatten().first { $0.id != book.id }` | 第一个子级若是容器（有子文档、自己无正文），点「开始阅读」打开空白页 |
| `BookDetailView.chapterIndex` | `flatten()` 的下标 | `flatten()` **包含容器**，第一版真实章节显示成「第 2 章」 |
| `ReaderView.nextEntry` | 同级兄弟里找非容器 | 正确（保留了），但「已是同目录最后一篇」在还有下一卷时会误导 |

**修法**：新增 `ShelfNode.toc() -> [(node: ShelfNode, depth: Int)]` 作为**唯一**的阅读顺序定义：

- 容器（`isContainer`）**不占行**，但它的子节点 `depth + 1` —— 「卷 → 节」的形状用缩进表达，不需要展开；
- 根（书自己）不进目录；无正文且无子文档的空文档跳过（否则编号凭空断一号）；
- 编号 = `toc()` 的 1-based 下标，所以「点第 3 行」与「读至第 3 章」永远是同一个数。

| 位置 | 改动 |
|---|---|
| `Model/ShelfModels.swift` | 新增 `toc()` / `private toc(startingAt:)`；新增 `ShelfStore.allRoots`（`trees.values.flatMap { $0 }`，只读快照） |
| `Views/BookDetailView.swift` | `firstChapter` / `lastChapter` / `chapterIndex` 全部改用 `toc()`；`chapterPreview` 铺全量扁平顺序（不再 `prefix`）；`ChapterRow` 新增 `depth` 参数，缩进只吃编号左侧空间、编号保持垂直对齐；去掉行内「N 篇」副标题（全量列表里子文档就在下面几行） |
| `Views/ChapterListView.swift` | 整体重写：从「可展开的树」改为同一个 `toc()` 的列表视图。点任意行直接进正文，不需要展开 |
| `Views/ReaderView.swift` | `goToNext()` 分两种提示：同级读完但全书还有 → 「本节已读完，下一章在目录里」；否则 → 「已是全书的最后一篇」。新增 `hasMoreAfterCurrent` |
| `Model/ShelfModels.swift` `Book.subtitle` | 「N 章」→「N 篇」。有卷的书里 `chapterCount` 是直接子节点数（含卷），会写出「1 章 · 共 12 篇」这种自相矛盾的副标题 |
| `Theme/Components.swift` | 封面角标「N 章」→「N 篇」（用 `descendantCount`）；格子副标题从「全书 N 篇」（与角标重复）改成「更新 YYYY-MM-DD」 |

**取舍说明**：扉页目录现在是全量列表，深目录的书会很长——但上一版已经是「全部显示」了（§12.8 第 2 条），所以这不是新引入的成本，换来的是「不用展开就知道全书结构」。

---

### 12.11 顶部与底部的让位必须是「补差额」，不能是「忽略 + 常数」（2026-12-15 补）

**症状**：① 扉页 / 目录 / 正文三层的**导航栏被压在状态栏下**；② 书架滚到底，最后一个「查看全部」按钮被底部 tab 栏盖住。

两个症状是同一类错误在顶、底两侧的两次犯：都在用「**断言** 安全区是某个值」代替「**读** 安全区是多少」。

#### 顶部：`ignoresSafeArea` 加在 `NavigationView` 根内容上

`24ab5fe` 用 `.ignoresSafeArea(.container, edges: .top)` 让出顶部，再用 `WindowSafeArea.topInset` 硬补一个常量。书架页自己导航栏隐藏，看起来无懈可击——但那条「忽略」是加在**导航栈的根内容**上的，它会跟着内容容器上传，整个栈都按 top = 0 摆放。于是同一个 `NavigationView` 里 push 出来的扉页 / 目录 / 正文，导航栏全钻到状态栏底下。

**修法**：不再触碰安全区，只补**实际缺口**——用几何量而不是 inset 语义量。

```swift
GeometryReader { geo in
  let topDeficit = max(0, WindowSafeArea.topInset - geo.safeAreaInsets.top)
  header.padding(.top, topDeficit + 8)
  ...
}
```

正常机型差额为 0（导航栈完好）；nav controller 报 0 时差额 = 状态栏高度。`max(0, …)` 是关键：**只补不叠**，将来系统修好了也不会变成双倍留白。

#### 底部：`safeAreaInset` 挂在 `NavigationView` 外面

`MainView` 的 `.safeAreaInset(edge: .bottom)` 本意是让滚动的最后一行自动让出 49pt。但栏挂在 `NavigationView` **外面**，而 iOS 15 的 `NavigationView`（UIKit 背书的）**不保证**把外层 inset 透传给内部滚动页——实测有页面只报 34（只算了家指示条），于是最后一个「查看全部」被栏压住。两种情形都真实存在，所以：

- 写死 0 让位：透传失败时按钮压在栏下；
- 无条件补 49：透传成功时底部凭空多一条空白。

**修法**：栏改为 `overlay`（彻底退出布局），让位量随之**退化成常量**。

```swift
.overlay(alignment: .bottom) { TabBarHost(selection: $selection) }   // MainView
let bottomDeficit = Metric.tabBarHeight                               // 一级页
.padding(.bottom, 24 + bottomDeficit)
```

这里**没有**再用 `TabBarMetrics.deficit(currentBottomInset:)` 那套「量差额」的写法
（本文档的上一版曾这么写、并确实实现过）。因为 `overlay` 不参与布局后，
内容区**恒**结束在安全区边界，缺的量恒等于栏体 49pt——家指示条那段安全区本身已经让出去了。
测量一个恒等式只会扩大出错面（页面自报的 inset 还会随转场、键盘、分屏跳变）。
顶部必须测量，底部不必：顶部那个 bug 的本质就是「位置真的被挪走了」，量才治得了。

**顺带修掉一个死区**：§12.9 取舍 1 里「栏隐藏时只降不透明度、不撤销 inset」的代价是——被 push 的页面（扉页 / 目录 / 正文 / 搜索）底部都白留 49pt。改成 `overlay` 之后这段死区自然消失，被 push 的页面一个字都不用改。

| 位置 | 改动 |
|---|---|
| `Views/ShelfView.swift` | 去掉 `.ignoresSafeArea(.container, edges: .top)`；内层包 `GeometryReader`，`let topDeficit = max(0, WindowSafeArea.topInset - geo.safeAreaInsets.top)`；`header.padding(.top, topDeficit + 8)`；内容 `padding(.bottom, 24 + Metric.tabBarHeight)` |
| `Views/MainView.swift` | `safeAreaInset` → `overlay(alignment: .bottom)`；`MeView` 内容 `padding(.bottom, 30 + Metric.tabBarHeight)` |
| `Theme/WindowSafeArea.swift` | `topInset` 注释改写为「真值」角色 + 明写「**不要**再拿它硬补常量」；无新增类型 |

**为什么还要留一个 `GeometryReader`**：顶部差额必须读**页面实际报的** inset，那是只有 `GeometryReader` 能给的值；`WindowSafeArea` 给的是屏幕级的真值，两者相减才是「这一页缺多少」。

> ⚠️ **本节的顶部修法已被 §12.12 推翻（2026-12-15）。** 「补差额」的推理是对的，但它假设「页面的安全区报得不准」。实测真正的原因在更下游：iOS 15 的导航控制器把 `UINavigationBar` 本身摆到了 y = 0，那不是任何 padding 能修正的。底部结论（`overlay` + 常量）仍然成立、未改动。

---

### 12.12 顶部改为自绘 `TopBar`，系统导航栏彻底退出布局（2026-12-15 补，推翻 §12.11 的顶部部分）

**症状**：扉页 / 目录 / 正文三层的导航栏仍然压在状态栏下。§12.11 的「补差额」修法上线后**依旧存在**。

#### 根因不在内容，在导航控制器

§12.11 假设「页面自报的安全区不准，补回来就好」。但那条假设没解释一件事：补差额的计算本身是对的（量出来的缺口确实是 44/59），补完栏还是压在状态栏下。

真正的原因是**根页`.navigationBarHidden(true)` + push 目标 `.navigationBarHidden(false)` 这套组合在 iOS 15 上的行为缺陷**：导航控制器在「隐藏 → 显示」的切换中把 `UINavigationBar` 摆到了 **y = 0**。栏里的标题和返回箭头就直接压在状态栏上，而**栏的背景色块也从屏幕顶边开始**。

这是 `UINavigationController` 内部子视图的位置，我们在 SwiftUI 层能做的只有 `additionalSafeAreaInsets` 这类侧面手段——而它们又会反过来影响布局（§12.11 的两轮连环 bug 就是这么来的）。

#### 决定：不用它了

书架页的头部（搜索框 + 设置按钮）**从一开始就是自绘的，从来没有出过这个问题**。把同一套做法推到阅读路径上，`UINavigationBar` 就彻底不参与布局：位置、背景、留白全归我们。也就不存在「系统把它摆在哪」这个变量了。

新增 `SiYuanReader/Views/TopBar.swift`，两个类型：

| 类型 | 职责 |
|---|---|
| `TopBar<Trailing>` | 一整条栏：返回箭头 + 居中标题 + 右侧自定义内容（阅读页是 `…` 菜单） |
| `TopBarArea<Content>` | 只负责「铺画布色 + 可选发丝线」。书架页顶行是搜索框而不是标题栏，但它需要的底部处理完全一样 |

两个开关按「内容与栏是否同色」而不是按页面分：

- `showsHairline`：栏底发丝线。阅读路径上正文纸色与 canvas 不同，必须画；「我」页栏下就是同色 canvas，画了反而是一条无源头的分割线。默认 `true`，需要的地方显式关。
- `title` 为空时依然保留 44pt 栏高：早先曾让空标题把整条栏压成 0（当时服务书架），但那样会把右侧操作按钮一起挤掉；书架现在走 `TopBarArea`，这个特例没有使用者了。

#### 顶部留白：一个像素都不补（这是第二次修正，2026-12-15 深夜）

上面那版用 `pageTop` / `measurePageTop` 补差额，上线后**每一页顶部都空出一行**。在 iPhone 17 模拟器上量出真数字才看清两个错：

**错误一：量错了对象。** 实测 `minY = 0`、`safeAreaInsets.top = 0`。原因是测量挂在 `.background(Palette.canvas.ignoresSafeArea())` 那个视图上，`ignoresSafeArea` 把它撑成了全屏，它自己的 `minY` 恒为 0——读不到页面内容的位置，读的是屏幕顶。

**错误二：前提本身不成立。** SwiftUI 早就把 `NavigationView` 里的内容正确摆到状态栏下方了。把 `topDeficit` 强制改成 0 后截图验证：搜索框老老实实落在状态栏下面，没有被压住。系统让位是默认行为，我们不需要、也不该再补。

于是 `62 - 0 = 62`，在系统已经让出的 62pt 上又补了一遍——这一行空白就是这么来的。

**最终规则：顶部留白由系统安全区负责，`TopBarArea` 一个像素都不补。** 它只剩两件事：铺画布色、可选发丝线。`pageTop` 参数、`measurePageTop`、`PageTopKey` 全部删除。

> 教训：**先量，再改**。这次连错两版都是因为拿「应该怎样」推「实际怎样」——如果第一版就先在模拟器里打一行数字出来，这个 bug 根本不会存在。iOS 15 那个「导航栏被摆到 y = 0」的旧结论在 iPhone 17 / iOS 27 上也不复现，它只对当时那台设备成立。

#### 顶部对位改成闭环（第三次修正，2026-12-16 凌晨）

删掉补差的那版真机反馈**还是位置异常**。模拟器上（iPhone 17 / iOS 27）已经量到是对的（扉页返回按钮 y = 62、状态栏高 62），所以差异只可能来自系统是否给子页让出 top safe area：iOS 15 的 `NavigationView` 有过「子页 top safe area 报 0」的记录，两边都是真实行为，**不能再赌系统一定对**。

现在的做法是闭环而不是拍板：`TopBarArea` 挂一个 `TopAlignProbe`（`.background(GeometryReader)`，**量的是不带 padding 的内容层**，所以读到的 `minY` = 系统让出的位置 + 已补的 `topPad`），把它收敛到 `WindowSafeArea.topInset`：

```swift
let needed = topPad + (target - minY)      // target = WindowSafeArea.topInset
let clamped = min(max(needed, 0), target)  // 下限 0：绝不往回拉；上限：状态栏高
```

减掉 `topPad` 是为了让它成为**不动点**而不是正反馈：补完之后 `minY` 已经等于 `target`，差额归零，不会越补越多。

- 系统已让位（模拟器 / iOS 17+）：`target - minY = 0`，`topPad` 保持 0，和上一版完全等价；
- 系统没让位（疑似用户的 iOS 15 真机）：`topPad = target`，栏顶正好压在状态栏下沿。

同时监听 `UIApplication.didChangeStatusBarFrameNotification` 与 `UIDevice.orientationDidChangeNotification`（延 0.4s）重算，处理状态栏高度变化与转屏（`topInset` 横屏为 0，此时不下手）。「我」页的头部也改走 `TopBarArea`，六页同一套对位。

#### 「我」页的大标题与主题按钮要对齐

原先是「`TopBar` 只放主题按钮（标题参数传空）+ 大标题作为内容随 `ScrollView` 滚」。两者归**两层布局**管，于是基线不在一条线上：大标题 34pt 粗体、按钮是 17pt 图标装在 44pt 方框里，两边的「行高中心」差好几像素，看上去一个偏高一个偏低。

改成**只留一层** `HStack(alignment: .center)`：`frame(height: 44)` 与其它页 `TopBar` 同高（切 tab 时内容不跳），两个元素因 `.center` 对齐而天然共用中轴。右侧少让 10pt（40pt 图标框有内白，同用 20pt 会让图标看上去往里缩）。

#### 侧滑返回必须自己接（第三次修正：自己挂手势）

导航栏隐藏后，`interactivePopGestureRecognizer` 的行为不可靠：iOS 15 实测两种都有——有时被关掉（手势丢失），有时留着 enabled 但在**根页**也会 begin（把导航栈拖成半开、界面卡死）。

第二版是「替换 `interactivePopGestureRecognizer.delegate` 并保证 `isEnabled = true`」——这是网上最流行的做法。但在真机（用户反馈）上侧滑依旧无效；模拟器上日志显示 delegate 确实换成了自己的、`isEnabled` 一直 `true`，XCUITest 边缘拖拽却也能通过（测量有噪声，不能全信）。

现在（第三版）**不再依赖系统那个手势**：`SwipeBackCoordinator` 关掉 `interactivePopGestureRecognizer`，自己在 `nav.view` 上挂一个 `UIScreenEdgePanGestureRecognizer(edges: .left)`，`.ended` 时若位移 > 60 或速度 > 500 就返回。协调器用 associated object 挂在 nav 上，每个导航控制器只挂一个手势。

它仍用 `UIViewRepresentable` + 零尺寸探针视图（`didMoveToWindow` → 延迟一拍 → 沿 responder 链找 nav controller），而不是 `UIViewControllerRepresentable`——往不属于我们的层级里塞一个 `UIViewController`，在 iOS 15 的 `NavigationView` 里是不必要且不可控的（它也会被参与导航栈查询）。

XCUITest 验证：模拟器（iPhone 17 / iOS 27.3）从扉页、阅读页各自边缘右拖都能 pop 回上一层，pop 之后 SwiftUI 路由状态同步正常。

#### 侧滑返回的第四次修正（2026-12-16）：从 UIKit pop 改为页面的 `dismiss`

真机（iOS 15.7）反馈：**侧滑完全没反应**，而且「切到『我』再回书架」之后更明显。

两个独立的错：

1. **动作错了。** `nav.popViewController(animated:)` 只改 UIKit 的栈，不改 `NavigationLink(isActive:)` 的绑定。iOS 15 的 `NavigationView` 下一轮核对时发现绑定仍是 `true`，就把页面又推了回去——用户看到的就是「拖了一下，什么都没发生」。顶栏返回按钮一直好用，因为它走的是 `@Environment(\.dismiss)`。现在手势触发时也调**同一个** `dismiss`：沿 `nav.topViewController.view` 往下找那个零尺寸探针（`GestureHost`），取它携带的闭包。
2. **登记时机错了。** 上一版把「谁是当前页」存成 `currentHost`，由 `didMoveToWindow` 写入。但 push 时旧页视图可能还没从窗口拿掉、pop 回来时新页的 `didMoveToWindow` 又未必再走一次，于是登记经常是错的或空的，手势就落到 fallback 的 `popViewController`（回到错 1）。现在**不登记**：手势触发的瞬间再沿视图树找，时机永远对。

同时 `SwipeBlocker` 那个「根页也要 begin」的问题由 `gestureRecognizerShouldBegin` 守住（`viewControllers.count > 1`）。

#### 顶部留白的第四次修正（2026-12-16）：不再相信系统报告的 top safe area

真机反馈（m06670）：**只要点一下「我」tab 再回书架，顶部内容就钻进状态栏**，冷启动时是好的。

§12.12 的闭环对位（量 `minY` → 回写 `topPad`）在真机上依旧无效，原因有两个，都在同一处：

- `MainView` 的 `ZStack` 里**同时挂着两个 `NavigationView`**（书架 / 我，用 `opacity` 切换，为的是保住滚动位置）。iOS 15 的导航容器（UIKit 背书的）在这种叠放里会把子页的 top safe area 算成 0，且随 tab 切换变化——冷启动对、切回来错。
- 闭环探针的写回发生在 `onPreferenceChange` 里，那是在**视图更新期间**改 `@State`；iOS 15 会静默丢弃这次更新，于是补差永远是 0。所以「闭环」在真机上其实从未真正合上。

**决定：不再问系统「你让了多少」，改为自己接管。**

- 新增 `View.ignoresTopSafeAreaForTopBar()`（`ignoresSafeArea(.container, edges: .top)`），加在**每个页面的根内容**上：`ShelfView` / `MeView` / `BookDetailView` / `ChapterListView` / `ReaderView` / `SearchView` 全部写上。
- `TopBarArea` 自己补 `WindowSafeArea.topInset`（屏幕级真值，不受任何容器状态影响），初值直接取真值，冷启动第一帧就是对的；只在 `didChangeStatusBarFrameNotification` / 转屏时才重读，且值没变就不写状态。
- 删掉 `TopAlignProbe` / `TopMinYPreferenceKey`。

「忽略 + 常量」在 §12.11 曾是个坑（那条忽略加在 `NavigationView` 根内容上，会顺着内容容器上传，把整栈的 `UINavigationBar` 顶到 y = 0）。现在前提已变：每一页都是 `.navigationBarHidden(true)` + 自绘栏，系统导航栏根本不在布局里，副作用不再存在；而忽略加在**页面根内容**上，影响范围也只是这一页。

#### 顺带：主题切换移到「我」tab 右上角

原来的入口在 `SettingsView`（「我」→ 设置 → 外观 → 三选一），两层进去。现在「我」页右上角一个图标点开就是三选一 `Menu`。

用 `Menu` 而不是「点一下循环切」：循环切换无法表达「当前是哪个」，而这是个持久偏好，用户需要知道自己在哪一档。

`SettingsView` 的 `themeSection` 已删除（连带 `/siyuan-reader-ios/SiYuanReader/Views/SettingsView.swift` 里的 `appearance` 属性）。

| 文件 | 改动 |
|---|---|
| `Views/TopBar.swift` | **新增**。`TopBar` / `TopBarArea` / `SwipeBackEnabler` / `enablesSwipeBack()` |
| `Views/ShelfView.swift` | 头部改用 `TopBarArea`；去掉 `GeometryReader { geo in }` 的 inset 计算 |
| `Views/BookDetailView.swift` | `VStack { TopBar; ScrollView }`；去掉 `.navigationTitle` / `.navigationBarHidden(false)` |
| `Views/ChapterListView.swift` | 同上 |
| `Views/ReaderView.swift` | 同上；`ToolbarItem` 菜单抽成 `private var menu` |
| `Views/SearchView.swift` | 同上 |
| `Views/MainView.swift` | `MeView` 大标题与 `themeMenu` 同一层 `HStack(alignment: .center)` 排 |
| `Views/SettingsView.swift` | 删 `themeSection` 与 `appearance` |
| `scripts/typecheck/UIKit.swift` | 补 `UIResponder` / `UINavigationController` / `UIGestureRecognizer` / `UIGestureRecognizerDelegate` / `UIView.window` / `didMoveToWindow` |

#### 一条规则取代两条

改完之后全 App 只有一句话：**页面内容从状态栏下面开始——那是系统安全区给的，我们不补也不抢**。

「系统导航栏该不该显示」这个开关不再存在，所以也不会再出现「根页隐藏把隐藏态带给 push 目标」「某一层忘了写 `.navigationBarHidden(false)`」这类问题。

#### 侧滑返回的第五次修正（2026-12-16）：放弃 UIKit 手势，回到纯 SwiftUI

真机（iOS 15.7）反馈：**顶部修好了，但侧滑依然完全没反应**。

第四次修正把「动作」换对了（`dismiss` 而不是 `popViewController`），但**手势本身从未被识别**。三次尝试依次失败：

| 版本 | 做法 | 真机结果 |
|---|---|---|
| 第二版 | 替换 `interactivePopGestureRecognizer.delegate` + 保持 `isEnabled` | 无效 |
| 第三版 | 自己往 `nav.view` 挂 `UIScreenEdgePanGestureRecognizer` | 无效 |
| 第四版 | 同上 + 手势触发时沿视图树找探针取 `dismiss` | 仍无效（动作对了，但根本没触发） |

而**顶栏返回按钮（同一个 `dismiss`）一直正常**。这条对照把问题钉死了：不是「返回动作不对」，而是「那个手势在我们的环境里根本收不到触摸」。

失败原因都在同一处：`UIScreenEdgePanGestureRecognizer` 需要和页面里的 `UIScrollView` / `WebView` 的 pan 竞争，还要和 iOS 15 的 `NavigationView`（UIKit 背书、内部结构不公开）共存。这些竞争规则没有文档、随系统版本变化，**在我们的代码里既无法验证也无法保证**——继续调它就是在赌。

**决定：不再碰 UIKit 的手势系统。**

- 新增 `SwipeBackModifier`（`Views/TopBar.swift`）：`content.simultaneousGesture(DragGesture(minimumDistance: 20, coordinateSpace: .global))`，判据三条——起点 `x <= 28`（左边缘）、`dx > 0 && dx > dy`（横向压过纵向）、`dx >= 60 || predictedEndTranslation.width >= 120`（够远或甩得快）。命中就调同一个 `@Environment(\.dismiss)`。
- 用 `simultaneousGesture` 而不是 `.gesture`：前者不抢事件，页面里的滚动、点击、文字选择全部照旧；后者会把起点落在该区域的点击一并吃掉。
- 删除 `SwipeBackEnabler` / `GestureHost` / `GestureHostView` / `SwipeBackCoordinator` / `associated object` 登记 / 响应链查找，共约 130 行。
- `enablesSwipeBack()` 改为 `modifier(SwipeBackModifier())`（不再 `background(...)`）。

**阅读页是唯一例外**：整页是 `WKWebView`，触摸先被它的 scrollView 吃掉，SwiftUI 收不到。这一页改为 JS 判断（`reader.js` 的「侧滑返回」段，与原生同一套判据）后 `postNative({type:'swipeBack'})`，原生侧 `ReaderWebView` 新增 `onSwipeBack` 回调，接到 `ReaderView.dismissReader()`。

`dismissReader()` 有一处产品判断：就地跳转（文档内链接 / 「下一篇」）会让同一个 `ReaderView` 换正文而不改导航栈，此时侧滑的直觉是「回到刚才那篇」而不是「退出阅读页」，所以 `history` 非空时先 `goBackInHistory()`，与右上角菜单的「返回上一篇」一致。

#### 「今日」不能复用「为你推荐」的目录页判据（2026-12-16）

用户新建的「杭钢国贸交流会」当天在「今日」里**完全不显示**。

实测该文档：`own=38, total=510, maxp=18`——全篇都是短句提纲（「以现货为主，期货服务现货」「追求稳定，确定性高的业务利润」），**没有任何一段超过 80 字**。

而 `todayRows` 当时写的是 `.filter { $0.ownBlockCount > 0 && !$0.isIndexDocument }`，`SiYuanDocument.isIndexDocument` 的判据是 `childDocCount > 0 || totalTextLength < 100 || maxParagraphLength < 80`。第三条直接把它误杀。

问题在于**范畴错误**：`isIndexDocument` 是为「为你推荐」设计的——推荐要的是「一篇文章」，把只有标题链接堆叠的目录页推给用户没意义，所以「最长段落不够长」约等于「这不是一篇文章」。但「今日」回答的是完全不同的问题：**「我今天动过哪些文档」**。今天新写的大纲、待办、会议纪要本来就都是短句，用「像不像一篇文章」去筛「今天做过什么」必然漏。

修法：`todayRows` 只保留 `.filter { $0.ownBlockCount > 0 }`。容器文档（只装子文档的「书」）已被这条自然排除——容器的定义就是「有子文档但自己没正文」。今日页宁可多显示几篇，也不该静默漏掉用户刚写的东西。

#### 「下一篇」放进正文流末尾，与「相关内容」共用一套样式（2026-12-16）

原来是原生 `overlay(alignment: .bottom)` 悬浮条 + `nextBarHeight = 52`，再由 `ReaderView` 把这段高度加进 `contentInset` 交给 JS 当 `body { padding-bottom }`。

三个问题：

1. **两个数必须一致**（Swift 的条高、JS 的留白），任一处改动忘同步就是「最后一行被遮」或「文末多一截空白」——这是纯自找的耦合。
2. **固定条一直盖着正文**，读到一半就有一个常驻元素占着屏幕底部。
3. 和「相关内容」视觉上是两套东西，而它们回答的是同一个问题：读完这篇之后看什么。

改法：`reader.js` 新增「文末模块」段，`renderTail()` 在正文末尾按固定顺序追加两块 DOM：`#next-block`（标题「下一篇」，一条）与 `#related-block`（标题「相关内容」）。两块**完全共用** `.related-block` / `.related-item` / `.related-head` / `.related-reason` 这套类，只有标题文案不同；`app.css` 补一条 `.related-block + .related-block` 收窄相邻间距（26px/18px，而非默认 40px/20px），让它们读起来是「接着读什么」的同一段收尾。

原生侧随之简化：`ReaderWebView` 的 `nextDoc: RelatedDoc?` 与 `related: [RelatedDoc]` 由**一次** `applyTail(next:related:force:)` 下发（JS 侧对应单一入口 `setTail(next, related)`——分两次调就是清两次建两次，中间那一帧 DOM 是空的，列表会闪）；`ReaderView` 删掉 `nextBarHeight` / `nextDocBar(_:)` / `overlay`，`contentInset` 只剩家指示条。**「条高算错」这一整类问题从此不存在**，因为高度由 JS 自己算，原生不再参与。

---

#### 文档切换被建模成了「刷新当前页」（2026-12-16 分析，**已由 §12.13 解决**）

真机反馈：「从相关内容返回原文档时，没有返回动效」。

**这不是兼容性 bug，是架构选择的结果。**

「相关内容」/「下一篇」/`siyuan://` 链接走的都是同一条链：

```
reader.js:431  postNative({type:'siyuanLink', href})
→ ReaderWebView.swift:275  case "siyuanLink"
→ ReaderView.swift:386   handleSiYuanLink
→ ReaderView.swift:315   await load(docId:recordHistory:true)  → payload = loaded
```

同一个 `ReaderView`、**导航栈一步没动**。所以没有 push/pop 转场；返回时 `goBackInHistory()`（`ReaderView.swift:390`）也只是再 `load` 一次。同一个建模错误还顺带吃掉了**滚动位置**（`render()` 里 `window.scrollTo(0,0)`，`reader.js:545`）——真 push 的话 UIKit 会自动恢复。

一句话：**「跳到另一篇文档」被当成了「刷新当前页面」，而它其实是导航。** 动效和滚动位置是同一个根因的两个症状。

**旧版本只做了淡入止血**：`app.css` 的 `.content.doc-enter`（`docIn .18s ease-out`，仅动 opacity；带位移会在重排时抖动）+ `reader.js:542` 每次 `render` 先摘类、`void ROOT.offsetWidth` 强制重排、再挂回去（否则类名没变不会重触发）；`prefers-reduced-motion` 退让在 CSS 里做。

##### 五轮返工不是兼容性问题，是自绘顶栏的连带债

真正来自 iOS 15 的原生退化只有四条，但它们逼出了一整套 workaround：

| 原生行为（iOS 15） | 付出 |
|---|---|
| 栈深 ≥3 时任意层 `@Published` 重绘 → 上面几层被弹掉 | `ReadingProgressVisibility.swift` 105 行 + `ReadingProgress` 发布闸门 |
| 同栈两个 `NavigationView` → 子页 top safe area 报 0 | `WindowSafeArea.swift` 61 行 + 每页 `.ignoresTopSafeAreaForTopBar()` |
| `NavigationLink` 在懒容器里身份漂移 → 闪回 | `PushDestination.swift` 99 行（`PushContent` 类型恒定） |
| `onAppear`/`onDisappear` 不成对 | `TabBarState` 身份集合 + 延迟恢复（约 80 行） |

侧滑那条链的因果更直白：`.navigationBarHidden(true)` 会连带废掉系统的 `interactivePopGestureRecognizer`（稳定行为，不是玄学）→ 自挂 `UIScreenEdgePanGestureRecognizer` → 与 `WKWebView` 的 scrollView pan 竞争失败 → 移到 JS 里判手势。**五次返工一次都不是在调手势，都是在偿还「自绘顶栏」这笔债。**

纯 workaround 代码约 **550 行**，解释注释还有七八百行，占 7286 行的 18%。数值不算灾难，但它们全是**承重墙**，且无法用外部文档验证。

##### 三条路线（已拍板：选 A，见 §12.13）

| | A 自绘导航栈 | B 迁 Flutter | C 提最低版本到 iOS 16 换 `NavigationStack` |
|---|---|---|---|
| 做法 | `[Page]` 数组 + ZStack + 自己的 push/pop 转场，删掉 4 处 `NavigationView` | 全部重写 | `project.yml` 改 `deploymentTarget` |
| 净代码量 | 加 ~250 / 删 ~450 → 约 −200 | 7286 行 Swift 重写；1020 行 JS/CSS **可原样保留**（`webview_flutter`） | 删 ~400 / 加 ~80 |
| 顺带解决 | 深栈弹回、safe area 报 0、链接身份漂移、`onAppear` 成对、**文档切换动效** | 同上 + 一次解决两个平台 | 上述四条 iOS 15 坑全部消失 |
| 新风险 | 要自己实现可打断转场、速度交接、VoiceOver 双指擦除返回 | 引擎让 ipa 从 2MB 涨到 ~20MB；工具链与 CI 全换；**丢掉全部踩坑知识** | 老设备（6s/7/SE1）装不上 |
| 工作量 | 1–2 天 | 1–2 周，且前期无法验证 | 半天 |

**倾向 A**：理由不是「代码更少」，而是它把「系统容器在本机上怎么表现」这个变量彻底删掉。真正贵的也不是那 550 行，而是**这台开发机是 Linux，没有 Xcode 也没有模拟器**——任何验证都是 push → CI 1.5 分钟 → 下 ipa → 装机 → 人肉手测。「时灵时不灵」的问题在这里最贵。

**Flutter 的实话**：它确实从根上解决（没有 iOS 15 遗留容器，`CupertinoPageRoute` 的侧滑可覆盖任意内容含 WebView），但为了一个能跑、单用途、7k 行的只读阅读器重写一遍，用的是「换掉整个平台」去避免「不用 `NavigationView`」——而后者只要 250 行。

**决定权在「真机能不能升到 iOS 16+」**：能升则 C 最便宜（半天），不能升则 A。

---

### 12.13 选定 A：自绘导航栈（2026-12-16 落地）

**触发条件已经明确**：真机是 iOS 15.7，升不到 16。C（`NavigationStack`）出局，B（Flutter）为一个 7k 行只读客户端换平台不划算，于是选 A。

#### 改了什么

新增 `SiYuanReader/Views/NavStack.swift`（409 行），删掉三个 workaround 文件共 362 行：`Theme/TabBarState.swift`（158）、`Views/PushDestination.swift`（99）、`Views/ReadingProgressVisibility.swift`（105）。净减约 110 行代码，**外加约 700 行解释注释**。

| 组件 | 职责 |
|---|---|
| `enum AppRoute` | 全 App 唯一的导航目标：`.search` / `.detail(Book)` / `.chapters(bookId:notebookName:)` / `.reader(ReaderEntry)` |
| `struct NavPage` | 栈里的一页，带独立 `UUID` 身份。**不能**用 `route` 做 `id`：同一篇文档可以 push 两次（A→B→又点回 A），按 route 去重会把两页并成一页，「返回」跳两层 |
| `final class NavRouter` | `@Published pages: [NavPage]` + `push/pop/popWithoutAnimation/popToRoot`。`maxDepth = 6`，超了丢**最老的**一页（根页保留）：每次 push 阅读页都是一个新 `WKWebView`，而「相关内容 → 相关内容」天然无界 |
| `struct NavActions` + `EnvironmentValues.nav` | 只暴露三个动词，不暴露 `pages`——页面读不到栈的形状，就不可能写出「按深度做布局」这种逻辑 |
| `EnvironmentValues.isTopPage` | 自绘栈的代价：被盖住的页面**收不到 `onDisappear`**。凡是以「用户真的在看」为前提的逻辑（阅读计时、统计刷新）都要多问这一句 |
| `NavStackHost<Destination, Root>` | 根页 + `overlay` 里的页面层。`overlay` 不参与根页尺寸计算，所以页面即使 `.ignoresSafeArea()` 铺满屏，也不会把书架/我撑成全屏框（§12.11 那个连环坑） |

转场：插入/移除用 `.transition(.offset(x: 宽))`（新页从右边缘滑入、出栈滑回），下层位移由 `.animation(_:value: pages.count)` 带动（`parallax = 0.22`）。曲线一律 `easeOut` 不用 `spring`：iOS 15 的弹簧被打断会留下没收敛的尾部偏移。侧滑是 `DragGesture` **实时跟手**（起点 ≤28pt、横向压过纵向），松手按「过 1/3 屏宽」或 `predictedEnd` 过 0.6 屏宽判定完成，完成时先动画滑到 1 再 `popWithoutAnimation()` 无动效出栈。

**页面不销毁**是关键：返回时上一页的 `WKWebView` 还在原地，滚动位置、Mermaid 已渲染的 SVG、KaTeX 字体度量全留着。§12.12 末尾那条「文档切换被建模成刷新当前页」就此消解——文档内链接 / 「下一篇」现在是 `nav.push(.reader(...))`，是真的导航。

#### 顺带删掉的东西

- `ReadingProgress` 的发布闸门（`visibleObservers` / `readingDepth` / `needsRefresh` / `publishDelay`）：栈深 ≥3 弹页的前提没了，`markOpened` / `addReadingTime` 直接 `refresh()`。
- `TabBarState` 身份集合：底部栏显隐只看 `router.isAtRoot`，不再有「谁申请隐藏了」和「被 pop 的页面 `onDisappear` 来不来得及」。
- `PushDestination` / `PushContent`：没有 `NavigationLink` 了，链接身份漂移无从谈起。
- 每页的 `.navigationBarHidden(true)` / `.navigationViewStyle(.stack)` / `.hidesTabBar()` / `.tracksReadingProgress()`：这些修饰符随 `NavigationView` 一起消失。

`LoginView` 与 `SettingsView` 里的 `NavigationView` **保留**：它们是 sheet 的独立展示上下文，不属于这条栈；`TopBar` 的 `onBack` 为 nil 时退回 `dismiss`，正好覆盖那两个场景。

#### 仍然保留的一处系统依赖

`WindowSafeArea` + 每页 `.ignoresTopSafeAreaForTopBar()` + `TopBarArea` 按屏幕真值补留白。理论上「同栈两个 `NavigationView` → 子页 top safe area 报 0」的前提也没了，但这条链路已经实测正确、且与导航容器无关（读的是 window），**不动它**：一次只改一个变量，否则真出问题分不清是谁的锅。

#### 验证状态

本机（Linux）没有 `swiftc`/`xcodegen`/`xcodebuild`，`scripts/typecheck.sh`（macOS only）跑不了。落地后做了静态核查：全仓无 `TabBarState|tracksReadingProgress|isTabActive|pushDestination|hidesTabBar|NavigationLink` 残留引用、花括号/圆括号配平、每个用 `nav` 的页面都声明了 `@Environment(\.nav)`。

**CI 已过**（run 49779637717，macos-15，commit `6ecd5a5`）：`xcodegen generate` + `xcodebuild archive` 均无错，产出 `build/SiYuanReader.ipa`（2.0MB，`MinimumOSVersion = 15.0`）。第一次运行因 macOS runner 排队超时被取消（“not acquired by Runner of type hosted”），重跑即过。

**真机待手测**（iOS 15.7）：
1. 书架 → 扉页 → 目录 → 正文（4 层深路径）不再弹回，这是原先的主症状；
2. 侧滑只退一层，且是跟手的；阅读页的侧滑仍走 JS；
3. 「相关内容」/「下一篇」/`siyuan://` 链接现在是真的 push——有转场，返回时上一页的滚动位置还在；
4. 切 tab（书架 ↔ 我）后顶部留白不错位；
5. 底部栏在栈空时显示、进任何一页就消失，返回后立即回来（不再有几秒延迟）。

---

### 12.14 进文档卡一下：正文缓存 + 渲染越过转场（2026-12-16 落地）

#### 症状与它的真实长度

§12.13 落地后的反馈：「这些问题都解决了，除了进入 markdown 文档会稍微卡一下」。

先把一次「点章节」拆清楚，卡顿必在其中一段：

| 步 | 动作 | 成本 |
|---|---|---|
| ① | `router.push` → `.transition(.offset(x: 宽))` | 0.30s 动画 |
| ② | `.task` → `state.loadDocument` → `api.exportMarkdown`（`POST /api/export/exportMdContent`） | 网络往返 |
| ③ | payload 到 → body 切到 `ReaderWebView` | — |
| ④ | `makeUIView`：`WKWebViewConfiguration()` + `WKWebView` | **新 WebContent 进程** |
| ⑤ | `loadFileURL(index.html)`：解析 markdown-it 125KB + katex 275KB + highlight 127KB | 首次解析 |
| ⑥ | JS `ready` → `render()`：`md.render` + `innerHTML` + KaTeX `renderToString` + `highlightAll` + `applyTaskList` + `rewriteAssets` | 全部同步 |
| ⑦ | `.doc-enter` 淡入 180ms | — |

三个可疑点，按可疑程度：

1. **每个 WebView 各自一个进程**。Apple 文档（`WKProcessPool.h`）写得很明白：*“Each web view is given its own web content process until an implementation-defined process limit is reached”*。本项目的建模是「一篇文档 = 一个页面 = 一个 `WKWebView`」，于是进每一篇都是一次进程冷启动 + 重新解析约 500KB JS。
2. **⑥ 恰好撞在 ① 的动画里**。`.task` 里 `load()` 立刻发起；局域网响应几十毫秒，于是最重的那段同步渲染正好落在滑入动画上，抢主线程 → 掉帧。
3. **`loadDocument` 完全没缓存**。返回上一页再点回来，网络 + 进程 + 渲染全套重来。

#### 这次选了哪两条

用户拍板采纳「零风险」的两条，另外两条（加计时日志、回收复用 `WKWebView`）本次**没做**：

**A. 正文缓存**（`Model/AppState.swift`）

```swift
private let documentCache: NSCache<NSString, CachedDocument> = { … countLimit = 50 … }()

func loadDocument(docId: String, fallbackTitle: String = "", forceReload: Bool = false) async throws -> ReaderPayload
```

- `NSCache` 而不是字典：自己响应内存警告、后台可压缩。
- `signOut()` 里 `documentCache.removeAllObjects()`：换服务器后 docId 可能撞名。
- 菜单的「重新加载」现在传 `forceReload: true`——那是用户明确要最新内容，不能还他旧正文。
- **它省的是网络往返，不是 WebView 的启动成本**。注释与文档都写在这一点上，避免将来被误读成「缓存了就没进程开销」。

**B. 渲染越过转场**（`Views/ReaderView.swift`）

```swift
@State private var revealBody = false

// onAppear：
if isTopPage { Task { await revealAfterTransition() } } else { revealBody = true }

private func revealAfterTransition(seconds: Double = NavMotion.pushSeconds + 0.04) async {
  guard !revealBody else { return }
  try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
  revealBody = true
}
```

- 时长与 `NavMotion.push` **同源**：`NavStack.swift` 里拆出 `static let pushSeconds: Double = 0.30`，`push` 由它构造。两处各写一个 0.30 迟早会飘。
- **缓存命中时也等**：要避开的是「WebView 首次创建 + 首次合成」这一大块主线程开销落在动画里，不是网络。
- **被盖住的页不等**（`isTopPage == false` → 立刻 `true`）：不在屏幕上，等是白拖。
- 那段等待由骨架填（见 C），所以「等 0.34 秒」不会被感知成空白。

#### C. 骨架替掉转圈（附带）

两处：

| 位置 | 原来 | 现在 |
|---|---|---|
| 原生（`ReaderView` 的 else 分支 / `revealBody == false`） | `ProgressView("加载文档…")` 居中 | `ReaderSkeleton`：纸色 + 灰条，边距 20/18、行高 13、行间 11、段间 22——与 `app.css` 的 `body { padding: 18px 20px }`、`line-height: 1.75` 同一套节奏 |
| WebView 首帧（`index.html` 的 `#root`） | `.placeholder` + `.spinner`（转了 26px） | `.skeleton` + 9 根 `<i>`，同一套纸色与灰条 |

`.placeholder` / `.spinner` 两条 CSS 随之删除（无引用）。骨架**不做闪烁动画**：iOS 15 上转场 + WebView 首次合成已经吃满主线程，任何额外动画都在抢帧。

#### 验证状态

- `npm run verify:render` 11/11、`npm run verify:langs` 22/22 通过（渲染回归、语言包）。
- 本机（Linux）无 `swiftc`，Swift 侧只做了静态核查（见 §12.13 同样限制）；待 CI `xcodebuild` 确认。
- 真机待看：① 首次进文档时，转场顺滑、骨架→正文的切换不跳；② 返回再进同一篇（缓存命中）明显更快；③ 菜单「重新加载」确实拿到新内容；④ 暗色下骨架颜色不发灰白。

#### 还没做的两条（留给下一轮）

1. **计时日志**：在 ①推页 / ②接口返回 / ④WebView 就绪 / ⑥render 完成 四处打时间戳（Debug 才编译），先量再改。这次跳过它直接改，是用户明确只要两条零风险项——但下次再来性能问题，**先量**仍然是纪律（§12.12 已为跳过它交过两次学费）。
2. **回收复用 `WKWebView`**：出栈的阅读页把 WebView 还给静态池，下次 `makeUIView` 直接取用，避开进程启动 + JS 重新编译。收益最大，但要写生命周期管理（谁在用、何时回收、`teardown` 顺序），风险也最高。

---

## 13. 已删除的写能力（存档，供将来参考）

2026-12-15 删除了三个文件共 601 行：

| 文件 | 行数 | 内容 |
|---|---|---|
| `Net/SiYuanAPI+Write.swift` | 258 | 新建/编辑/重命名/打标签/删除/移动/追加块 |
| `Net/SiYuanAPI+Cards.swift` | 196 | 卡片流分页查询 + 标签/筛选/笔记本计数 |
| `Model/CardModels.swift` | 147 | `Card` / `CardFilter` / `SiYuanTime` / `RelativeTime` / `NewNoteDraft` |

**为什么删**：它们服务的是「笔记列表 + 可写编辑器」方案，该方案被 §12 的书架方案取代，
三个文件没有任何 View 引用（逐符号 grep 确认），却已编译进产物。
而 README 声明「不存在任何写入路径」——代码在打脸文档。两个不能同时留着，留文档。

**删除前必须保留的部分：下面是它们在真实内核 3.6.1 上逐条实测出的行为。
这些结论没法从接口文档看出来，但每一条都直接决定 UI 是否写对。将来若要加写入，先读这节。**

### 13.1 新建文档 `createDocWithMd`

- 返回的 `data` 就是新文档 id。
- **同一 path 重复调用不会覆盖，而是静默建出第二篇同名文档**（id 不同）。所以调用方必须在保存前
  查一遍同级已有标题做消歧，不能指望服务端去重。
- `path` 里的 `/` 是层级分隔符，**标题中真的斜杠必须替换成全角 `／`(U+FF0F)**，否则会被当成多级路径。
  这个替换会改变标题文本，所以只对斜杠做，不能顺手做其他清洗。
- 上级路径从 `blocks.hpath` 取（`select hpath from blocks where id = ? and type = 'd'`），
  不要在客户端逐层拼接。
- 重复标题消歧时 `hpath like 'prefix%'` 的 **`_` 必须是通配符转义**：思源文档路径带时间戳下划线，
  不转义会把 `/_ab` 误当成 `/_a` 的子级，消歧直接失效。配合 `escape '\'` 使用。

### 13.2 编辑正文 `updateBlock`

- 传**文档 id** 可以把文档下所有子块替换成新内容，**文档标题（`content`）不受影响**，
  文档级 ial（标签、自定义属性）保留。
- 内部是先删旧子块再插新块，所以**块 id 全部会变**——任何缓存了块 id 的地方都要失效。
- **会丢掉块级 ial 属性**（自定义属性、书签、备注）。要保留必须改用逐块 update。

### 13.3 重命名 / 删除 的索引延迟（最容易写错的一处）

| 操作 | `code == 0` 后 SQL 可见所需时间 | UI 后果 |
|---|---|---|
| `renameDocByID` | **2–3 秒** | 改完立刻重拉列表会看到**旧标题回弹**。必须先用本地新标题立即渲染 |
| `removeDocByID` | **3–4 秒** | 删完立刻重拉列表**还能看到它**。必须立刻从本地列表移除，不能靠重拉验证成功 |

两条都是「乐观更新不是优化，是正确性要求」。

### 13.4 其他

- `appendBlock`：不动已有块，块 id 保持稳定（与 `updateBlock` 的关键差异）。
- `moveDocsByID`：`toID` **同时接受父文档 id 和笔记本 id**，内核自己判断。
- `setBlockAttrs(tags: ["a","b"])`：写 ial 的 `tags`（逗号分隔），内核自动生成
  `blocks.tag = "#a# #b#"`；传 `tags: ""` 可清空。**标签名里不能再有 `#`**，否则破坏解析。
- `blocks.tag` 是内核派生列，**不能直接写**，只能通过 ial 的 `tags` 属性。
- 写接口普遍返回 `{"code":0,"msg":"","data":null}`，用要求 `data` 存在的严格信封解码器
  会把成功当失败。这个「宽松信封」解码器已随本次删除一并移除（`SiYuanAPI.swift` 里
  `envelopeIgnoringData` 已删）；若重新加写入，需要一并恢复。
- `exportMdContent` 带 frontmatter 并**自动插入一个等于文档标题的 H1**。直接回填编辑器会让用户看到
  凭空多出的标题，保存时又写回去，每编辑一次多一层。要剥掉 frontmatter 与首个 H1（仅当它等于标题时）。

---

## 附录：本次实测记录（SiYuan 3.6.1）

| 操作 | 结果 |
|---|---|
| `createDocWithMd` 同 path 两次 | 建出两篇同名文档，id 不同 ✅ |
| `appendBlock` | code 0，返回新块 id ✅ |
| `updateBlock`（id=文档 id） | 子块全替换，文档 title 不变，**文档级 ial 保留** ✅，`updated` 更新 ✅ |
| `renameDocByID` | code 0，SQL 可见延迟 2–3s ✅ |
| `removeDocByID` | code 0，SQL 消失延迟 3–4s ✅ |
| `moveDocsByID` | code 0，`toID` 接受父文档或笔记本 ✅ |
| `setBlockAttrs tags` | `blocks.tag` → `#a# #b#`，空串可清空 ✅ |
| `custom-pin` 写入 + `ial like` 查询 | 命中 ✅ |
| `assets.root_id` | 存在，可直接按文档过滤图片 ✅ |
| `blocks` 表列 | id/parent_id/root_id/hash/box/path/hpath/name/alias/memo/**tag**/content/fcontent/markdown/length/type/subtype/**ial**/sort/created/updated |
| `sort` 列 | **叶子块不可靠**（段落全 10、标题全 5），必须用 `rowid` ✅ |
| `exportMdContent` | 带 frontmatter + 自动插入等于标题的 H1 ✅ |
| `substr(updated,1,8)` 分组 | 可用，日期聚合正确 ✅ |

所有探针文档已在测试后 `removeDocByID` 清理。
