# 思源阅读 · SiYuan Reader for iOS

思源笔记（SiYuan）**只读** iOS 阅读器，最低支持 **iOS 15.0**。

- 原生 SwiftUI 外壳：笔记本 → 目录树 → 正文 → 全文搜索
- `WKWebView` 渲染 Markdown（markdown-it + KaTeX + Mermaid + highlight.js，全部内置离线，不依赖 CDN）
- 图片经自定义 scheme `siyuan-asset://` 由原生代理，自动注入 `Authorization` 头（思源 `/assets/*` 需要鉴权）
- 文档内 `siyuan://` 引用**就地替换正文**并维护阅读历史，长文连续跳转不会堆爆导航栈
- **不存在任何写入路径**：客户端只调用只读 API，无创建/更新/删除代码

## 只读保证

`SiYuanReader/Net/SiYuanAPI.swift` 只使用以下 6 个接口：

| 用途 | 接口 | 只读依据 |
|---|---|---|
| 连通性校验 | `POST /api/system/version` | 无参只读 |
| 笔记本列表 | `POST /api/notebook/lsNotebooks` | 无参只读 |
| 目录树 | `POST /api/filetree/listDocsByPath` | 内部接口，实测只读（见下） |
| 全文搜索 | `POST /api/search/fullTextSearchBlock` | 内部接口，实测只读（见下） |
| 文档正文（Markdown） | `POST /api/export/exportMdContent` | 文档列出为导出，不修改源文档 |
| 链接跳转解析 | `POST /api/query/sql` **带 `mode: "readonly"`** | 内核强制只读 |

### `/api/query/sql` 必须显式传 `mode: "readonly"`

这是本项目最容易搞错的一点。官方 `docs/API.zh-CN.md` 明确写着：

> `mode`：可选模式，**省略、`null` 或 `""` 允许单条读写语句**；`"readonly"` 仅允许单条只读 `SELECT` 或 `WITH` 查询；`"multiple"` 按顺序执行多条语句并返回最后一条的结果

也就是说，**不传 `mode` 时内核允许 `INSERT`/`UPDATE`/`DELETE`/DDL 并真的执行**。客户端里的 `hasPrefix("select")` 只是本地栅栏，真正的保证必须来自内核的 `readonly` 模式。代码中两者都做了。

### 两个接口不在公开 API 文档中

`/api/filetree/listDocsByPath` 与 `/api/search/fullTextSearchBlock` 只出现在 `kernel/api/router.go`，官方文档的「行为语义」段对这类接口的说明是：

> 只有在本文档中设有独立接口说明的接口属于公开 API。其他内核路由和 `/api/transactions` 操作属于内部实现，除非另有说明，否则**不承诺兼容性和行为稳定性**

因此这两处的响应模型全部用可选类型解码（`name: String?` 等），字段消失时退化而不是崩溃。

> 若要彻底防误写，可在网关层按路径白名单拦截，或给 API token 单独部署只读代理。

## 目录结构

```
SiYuanReader/
  App/            入口 SiYuanReaderApp + 根视图（登录 / 主界面切换）
  Model/          DTO（Models.swift）与 AppState
  Net/            SiYuanAPI、siyuan-asset:// 代理、Keychain
  Views/          LoginView / MainView / DocListView / SearchView / ReaderView / SettingsView / ReaderWebView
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
- **`listDocsByPath` 会静默截断**：默认 `maxListCount` 取配置文件里的值，超出不报错只少返回；传 `maxListCount: 0` 才是不限制。
- **`WKURLSchemeTask` 回调线程**：WebKit 内部通过 `callOnMainRunLoopAndWait` 执行协议方法，所有 `didReceive`/`didFinish`/`didFail` 必须在主线程、且与 `stopURLSchemeTask:` 串行；否则抛 `NSInternalInconsistencyException`（"This task has already been stopped"）。本项目用锁内「原子摘盒 + 判定」达成，参见 `AssetSchemeHandler.claim(_:)`。

## 已知限制

- 文档内 `((块引用))` 若指向非文档块，只能跳到其所属文档，不做块级定位与高亮。
- 无离线正文缓存；断网后仅能看已打开过的文档（WKWebView 自身缓存不可靠）。
- 目录树按需展开（`listDocsByPath` 逐层请求），超大笔记本首层会慢一点。
