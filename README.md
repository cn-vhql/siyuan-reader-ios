# 思源阅读 · SiYuan Reader for iOS

思源笔记（SiYuan）**只读** iOS 阅读器，最低支持 **iOS 15.0**。

- 原生 SwiftUI 外壳：**书架（3 列封面网格）** → 扉页 → 目录树 → 正文，顶部搜索框进全文搜索
- 首页风格对齐微信读书：统计卡横滑、按笔记本 chip 筛选、暗色模式同一套 token
- `WKWebView` 渲染 Markdown（markdown-it + KaTeX + Mermaid + highlight.js，全部内置离线，不依赖 CDN）
- 图片经自定义 scheme `siyuan-asset://` 由原生代理，自动注入 `Authorization` 头（思源 `/assets/*` 需要鉴权）
- 文档内 `siyuan://` 引用**就地替换正文**并维护阅读历史，长文连续跳转不会堆爆导航栈
- **不存在任何写入路径**：客户端只调用只读 API，无创建/更新/删除代码

## 只读保证

这条不是承诺，是**代码结构上的事实**：`SiYuanAPI` 全部只有 5 个端点，没有任何
创建 / 更新 / 删除 / 移动 / 打标签的方法。所有请求只能经由 `envelope(_:body:)`
与 `runReadOnlySQL(_:)` 两个出口发出，后者还额外带 `mode: "readonly"`。

> 历史说明：2026-12-15 删除了 `SiYuanAPI+Write.swift` / `SiYuanAPI+Cards.swift` /
> `CardModels.swift` 共 601 行（已编译进产物但无调用方）。它们服务的是已废弃的
> 「可写笔记编辑器」方案。其中的内核实测结论（索引延迟、`createDocWithMd` 重名行为等）
> 已完整存档到 `docs/DESIGN.md` §13，将来若要加写入不必重跑验证。

`SiYuanReader/Net/SiYuanAPI*.swift` 只使用以下 5 个接口：

| 用途 | 接口 | 只读依据 |
|---|---|---|
| 连通性校验 | `POST /api/system/version` | 无参只读 |
| 笔记本列表 | `POST /api/notebook/lsNotebooks` | 无参只读 |
| 目录树 / 书架 | `POST /api/query/sql` **带 `mode: "readonly"`** | 内核强制只读（一次查询拿全库文档树） |
| 全文搜索 | `POST /api/search/fullTextSearchBlock` | 内部接口，实测只读（见下） |
| 文档正文（Markdown） | `POST /api/export/exportMdContent` | 文档列为导出，不修改源文档 |

> 早期版本用 `/api/filetree/listDocsByPath` 逐层展开目录，现已全部换成 SQL 全树查询：
> 一次请求拿到整棵文档树（5 层深目录不用点 5 次），且能拿到 `ial` 里的 `title-img` / `icon`
> 用于生成封面。旧接口是内部接口、不返回 `ial`，两个好处都拿不到。

### `/api/query/sql` 必须显式传 `mode: "readonly"`

这是本项目最容易搞错的一点。官方 `docs/API.zh-CN.md` 明确写着：

> `mode`：可选模式，**省略、`null` 或 `""` 允许单条读写语句**；`"readonly"` 仅允许单条只读 `SELECT` 或 `WITH` 查询；`"multiple"` 按顺序执行多条语句并返回最后一条的结果

也就是说，**不传 `mode` 时内核允许 `INSERT`/`UPDATE`/`DELETE`/DDL 并真的执行**。客户端里的 `hasPrefix("select")` 只是本地栅栏，真正的保证必须来自内核的 `readonly` 模式。代码中两者都做了。

### 一个接口不在公开 API 文档中

`/api/search/fullTextSearchBlock` 只出现在 `kernel/api/router.go`，官方文档的「行为语义」段对这类接口的说明是：

> 只有在本文档中设有独立接口说明的接口属于公开 API。其他内核路由和 `/api/transactions` 操作属于内部实现，除非另有说明，否则**不承诺兼容性和行为稳定性**

因此这里的响应模型全部用可选类型解码（`content: String?` 等），字段消失时退化而不是崩溃。

> 若要彻底防误写，可在网关层按路径白名单拦截，或给 API token 单独部署只读代理。

## 目录结构

```
SiYuanReader/
  App/            入口 SiYuanReaderApp + 根视图（登录 / 主界面切换）
  Model/          DTO（Models.swift）、AppState、ShelfModels（书架树）、ReadingProgress
  Net/            SiYuanAPI（基类 + +Tree SQL 全树）、siyuan-asset:// 代理、Keychain
  Theme/          Palette / Metric / Typo / CoverPalette / BarAppearance + 通用组件
  Views/          LoginView / MainView / ShelfView / BookDetailView / ChapterListView /
                  SearchView / ReaderView / SettingsView / ReaderWebView
  Resources/
    Info.plist
    Assets.xcassets/   AppIcon 全尺寸 + AccentColor
    webassets/         index.html + reader.js + app.css + vendor（离线内置，整体作为 folder 引用打包）
project.yml       XcodeGen 工程定义（不提交 .xcodeproj）
scripts/
  build-ipa.sh    本机 Mac 出未签名 ipa
  fetch-vendor.sh 重新拉取 vendor 前端资源
tools/
  verify-render.js  reader.js 渲染回归测试（jsdom，11 项断言）
  verify-langs.js   核对代码块语言高亮是否都可用
.github/workflows/ios.yml   macOS runner 上构建并上传未签名 ipa
```

## 构建

仓库**不含** `.xcodeproj`（避免易冲突的 pbxproj），工程由 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 从 `project.yml` 生成。

### 方式 A：GitHub Actions 出 ipa（无需 Mac）

1. push 到 GitHub。
2. `Actions → iOS Build → Run workflow`。
3. 下载 artifact `SiYuanReader-unsigned-ipa`，得到 `SiYuanReader.ipa`（未签名）。
4. 用 Sideloadly / AltStore / TrollStore 自签安装（免费 Apple ID 签名有效期 7 天，需定期重签）。

### 方式 B：本地 Mac

```bash
brew install xcodegen
./scripts/build-ipa.sh            # Release 未签名 ipa → build/SiYuanReader.ipa

# 或直接在 Xcode 里跑
xcodegen generate
open SiYuanReader.xcodeproj       # Signing & Capabilities 选自己的 Team 后 Run
```

不需要 Apple ID、证书、描述文件——脚本走的是 `CODE_SIGNING_ALLOWED=NO`，
出来的是**未签名 ipa**，安装靠 Sideloadly / AltStore 现场签。

#### 依赖

- **Xcode**（不是只有 Command Line Tools）。`xcode-select -p` 必须指向
  `/Applications/Xcode.app/Contents/Developer`。只装 CLT 时 `scripts/typecheck.sh`
  能跑，但出不了 ipa。
- **XcodeGen**。没装 brew 的话可以直接用预编译包，不必装 brew：

```bash
curl -fsSL -o /tmp/xcodegen.zip \
  https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip
unzip -q -o /tmp/xcodegen.zip -d /tmp/xcodegen-dist
mkdir -p ~/bin && cp /tmp/xcodegen-dist/xcodegen/bin/xcodegen ~/bin/ \
  && chmod +x ~/bin/xcodegen && xattr -d com.apple.quarantine ~/bin/xcodegen
```

#### 已知坑：`PRODUCT_NAME` 在 Xcode 27 上不会自动兜底

`project.yml` 早先只写了 `PRODUCT_BUNDLE_IDENTIFIER`，没写 `PRODUCT_NAME`。
旧版 Xcode 会用 `$(TARGET_NAME)` 自动填上，**Xcode 27 上解析为空字符串**，
产物名于是变成 `.app`，`xcodebuild archive` 报：

```
error: Multiple commands produce '…/InstallationBuildProductsLocation/Applications/.app'
    note: Target 'SiYuanReader' has create directory command with output '…/.app'
    note: Target 'SiYuanReader' has link command with output '…/.app'
```

已在 `project.yml` 显式写上 `PRODUCT_NAME: SiYuanReader`。改完可以用这条确认：

```bash
xcodebuild -project SiYuanReader.xcodeproj -scheme SiYuanReader \
  -configuration Release -sdk iphoneos -showBuildSettings \
  | grep -E "FULL_PRODUCT_NAME|PRODUCT_NAME"
# 期望: FULL_PRODUCT_NAME = SiYuanReader.app
```

## 首次使用

1. 填写思源地址（如 `http://192.168.3.56:6806`）与 API token（思源 `设置 → 关于 → API token`）。
2. 若使用 http 明文地址，`Info.plist` 已开启 `NSAllowsArbitraryLoads`；建议仅内网使用，或改成 https 并收窄 ATS 例外。
3. Token 保存在 iOS Keychain（`kSecAttrAccessibleAfterFirstUnlock`），不写入 `UserDefaults`。

## vendor 资源

`SiYuanReader/Resources/webassets/vendor/` 直接随仓库提供（约 4.2 MB，其中 Mermaid 占 3.3 MB），开箱可编译。

如需升级或重新拉取：

```bash
./scripts/fetch-vendor.sh
```

脚本从 npm registry 取包（jsdelivr 在部分网络下不可达），可用 `NPM_REGISTRY` 环境变量覆盖源。

## 开发

改 `reader.js` 后跑渲染回归（不需要 Xcode，只要 Node）：

```bash
npm install
node tools/verify-render.js            # 内置样例，11 项 DOM 断言
node tools/verify-render.js my.md      # 用真实导出的文档
node tools/verify-langs.js             # 核对代码块语言高亮
```

纯 Swift 部分可以在 Linux 容器里做语法检查（无法解析 SwiftUI/WebKit，但能抓语法错误）：

```bash
docker run --rm -v "$PWD":/src -w /src swift:5.10-jammy \
  sh -c 'for f in $(find SiYuanReader -name "*.swift"); do swiftc -parse "$f"; done'
```

## 渲染细节（踩过的坑）

- **行内公式**：markdown-it-katex 的 `isValidMathDelim` 会导致 `$a^2+b^2=c^2$ 和 $E=mc^2$` 这类中英混排把「 和 」吃进公式；改用自定义 `canOpenMath` / `canCloseMath`，并跳过转义的 `\$`。
- **思源 IAL**：`![](assets/x.svg){: style="width: 1116px;"}` 的 `{: … }` 必须先 `stripIAL()` 剥掉，否则会当正文输出。
- **图片**：段落内的相对 `assets/...` 换成 `siyuan-asset://assets/...`；链接 `siyuan://blocks/<id>` 换成 `href="#"` + `data-siyuan-href` 再交给原生。
- **Mermaid**：代码块不做 hljs 高亮，渲染后包一层 `.mermaid-wrap` 以便横向滚动。
- **打包方式**：`webassets` 必须以 *folder reference* 进 resources，否则 `vendor/fonts`、`vendor/css` 会被拍平，KaTeX 字体与 hljs 主题失效。
- **代码高亮语言**：`highlight.min.js` 是 common bundle，不含 dockerfile/nginx 等；`reader.js` 遇到未知语言时按需从 `vendor/langs/` 补载一次，全部离线。
- **✅ 语言 alias**：`html` 由 `xml` 提供，`shell` 由 `bash` 提供，`verify-langs.js` 会一并核对。
- **任务列表标记**：思源除 `[ ]`/`[x]` 还有 `[/]` 进行中、`[-]` 已取消、`[>]` 顺延、`[?]` 待定。`exportMdContent` **默认会把这些全归一化成 `[X]`**，必须传 `preserveTaskMarkers: true`；`reader.js` 再按标记画对应样式。
- **目录条目 `name` 是标题不是文件名**：内核 `newDocTreeFile` 里 `ret.Name = ial["title"]`，且空标题文档会是空串（配合 `titleEmpty`），要用 `path` 末段去 `.sy` 做回退。
- **文档块的 `parent_id` 恒为空串**：`select count(*) from blocks where type='d' and parent_id != ''` 实测为 0。文档父子关系只存在于 `path` 里，建树**必须用 `path` 连边**。
- **`WKURLSchemeTask` 回调线程**：WebKit 内部通过 `callOnMainRunLoopAndWait` 执行协议方法，所有 `didReceive`/`didFinish`/`didFail` 必须在主线程、且与 `stopURLSchemeTask:` 串行；否则抛 `NSInternalInconsistencyException`（"This task has already been stopped"）。本项目用锁内「原子摘盒 + 判定」达成，参见 `AssetSchemeHandler.claim(_:)`。

## 已知限制

- 文档内 `((块引用))` 若指向非文档块，只能跳到其所属文档，不做块级定位与高亮。
- 无离线正文缓存；断网后仅能看已打开过的文档（WKWebView 自身缓存不可靠）。
- 目录树整本一次拉取（`/api/query/sql` 全库文档树）；超大笔记本首次加载约 1–2s，之后进书零请求。
