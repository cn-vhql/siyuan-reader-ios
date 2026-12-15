#!/usr/bin/env bash
#
# 在 macOS 上对全部 Swift 源文件做 `swiftc -typecheck`。
#
# 为什么需要这个脚本：项目只能在 macOS 上编译，CI 一次往返要几分钟。
# 本机若只装了 Command Line Tools（没有 Xcode），依然可以做**真类型检查**，
# 只要补两个缺口：
#   1. UIKit —— CLT 只有 macOS SDK，没有 UIKit。用 `scripts/typecheck/UIKit.swift`
#      这个最小桩模块顶上（只声明本项目实际用到的符号，签名与真 UIKit 一致）。
#   2. SwiftUI 宏 —— `@State` / `@StateObject` / `@ObservedObject` /
#      `@EnvironmentObject` / `@Environment` / `@FocusState` / `@AppStorage`
#      是宏，编译它们需要 SwiftUIMacros
#      插件，而插件只在 Xcode 里。脚本把这些属性包装器替换成类型兼容的
#      propertyWrapper 桩，于是宏不再被需要。
#      **`@Binding` 不在其列**：它是 SwiftUI 里真正的 property wrapper（不是宏），
#      不换也能编译。反而一旦替成桩，桩的初始化器签名与真 `Binding` 不同
#      （少了 `init(projectedValue:)` 这个唯一的来源），
#      `AppTabBar(selection: $selection)` 这类调用就会全线误报
#      「期望 MainTab，得到 Binding<MainTab>」。
#   3. iOS-only API 的可用性标注 —— `navigationBarHidden`、`navigationBarTrailing`、
#      `textInputAutocapitalization`、`UIViewRepresentable` 等在 macOS SDK 里要么
#      被标 unavailable、要么根本不存在。这类差异**不能靠「从输出里过滤掉」解决**：
#      swiftc 一旦产出 unavailable 诊断就会**停止后续类型检查**，其余文件里的
#      真实错误一条都不会报。
#
#      正确解法是 `-Xfrontend -disable-availability-checking`：让可用性诊断根本
#      不产生，检查就能跑完全部文件。实测（`a.swift` 用 navigationBarHidden +
#      `b.swift` 有 `item.doc`）：加这个 flag 后 b 的真实错误正常报出、退出码 1；
#      不加则只报 a 的 unavailable，b 被静默跳过。
#
#      这一条是 ae32cb3 那次 CI 失败（`RecommendItem has no member 'doc'`）的根因：
#      本地 typecheck 一路「通过」，因为真实错误被一个 unavailable 诊断挡在后面。
#      历史上这里曾用 sed 逐个把 iOS-only 修饰符换掉（stubNav* / stubIOSOnly），
#      但那是打地鼠——每出现一个新符号就漏一次。flag 才是对症的。
#
# 两个替身都不改变被检查代码，所以能抓出真正的类型错误——这正是
# `ShelfModels.swift:305` 那次 CI 失败的教训：「类型检查器超时」的背后
# 往往是一个真错误（那次是 mutating 的 `sort` 用在了 `let` 参数上）。
#
# 用法：
#   ./scripts/typecheck.sh
#
# 退出码非 0 表示有错。

set -uo pipefail

cd "$(dirname "$0")/.." || exit 1

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "typecheck.sh 需要 macOS（swiftc + macOS SDK）" >&2
  exit 2
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

SDK="$(xcrun --show-sdk-path)"
SHIM_DIR="scripts/typecheck"

# ---------- 1. UIKit 桩 ----------
swiftc -emit-module -emit-library -module-name UIKit -sdk "$SDK" \
  "$SHIM_DIR/UIKit.swift" -o "$WORK/libUIKit.dylib" || {
  echo "UIKit 桩模块构建失败" >&2
  exit 1
}

# ---------- 2. 把 SwiftUI 宏换成 propertyWrapper 桩 ----------
mkdir -p "$WORK/src"

# 只改属性声明行与 `StateObject(wrappedValue:)` 这类构造，不碰任何逻辑。
# 顺序有讲究：先匹配 `private var`，再匹配裸 `var`，避免误伤。
rewrite_macros() {
  sed -E \
    -e 's/@State(\([^)]*\))? +private +var/@StubState private var/' \
    -e 's/@State(\([^)]*\))? +var/@StubState var/' \
    -e 's/@StateObject +private +var/@StubState private var/' \
    -e 's/@StateObject +var/@StubState var/' \
    -e 's/@ObservedObject +private +var/@StubObserved private var/' \
    -e 's/@ObservedObject +var/@StubObserved var/' \
    -e 's/@EnvironmentObject +private +var/@StubEnvObject private var/' \
    -e 's/@EnvironmentObject +var/@StubEnvObject var/' \
    -e 's/@Environment\(([^)]*)\) +private +var/@StubEnv(\1) private var/' \
    -e 's/@Environment\(([^)]*)\) +var/@StubEnv(\1) var/' \
    -e 's/@FocusState +private +var/@StubFocus private var/' \
    -e 's/@FocusState +var/@StubFocus var/' \
    -e 's/@AppStorage\(([^)]*)\) +private +var/@StubAppStorage(\1) private var/' \
    -e 's/@AppStorage\(([^)]*)\) +var/@StubAppStorage(\1) var/' \
    -e 's/StateObject\(wrappedValue:/StubState(wrappedValue:/g' \
    -e 's/ObservedObject\(wrappedValue:/StubObserved(wrappedValue:/g' \
    -e 's/: UIViewRepresentable *{/: StubUIViewRepresentable {/g' \
    -e 's/\.isOpaque *= *([a-z]+)/.setOpaque(\1)/g' \
    "$1" || return 1
}

for f in $(find SiYuanReader -name '*.swift' | sort); do
  # 用路径展平成文件名，避免子目录重名
  out="$WORK/src/$(echo "$f" | tr '/' '_')"
  rewrite_macros "$f" > "$out" || {
    echo "转换失败：$f（sed 报错，见上）" >&2
    exit 1
  }

  # **守卫：转换失败绝不允许静默通过。**
  #
  # 这里出过一次代价很大的事故：某条 sed 表达式写错（BSD sed 不认 `\b`、
  # `-E` 模式里捕获组不能带反斜杠），sed 对每个文件都报错退出，
  # 于是生成一堆 0 字节的 .swift。swiftc 拿到一批空文件「顺利通过」，
  # 脚本打出“✓ 类型检查通过（N 个文件）”——而实际上一个文件都没检查。
  # 表现同样是「本地通过、CI 报错」。
  #
  # 所以：源文件非空、产物却为空 → 直接失败；sed 的退出码也一并检查。
  if [ ! -s "$out" ] && [ -s "$f" ]; then
    echo "转换失败：$f → $out 为空（sed 表达式有误？）" >&2
    exit 1
  fi
done

cp "$SHIM_DIR/Shims.swift" "$WORK/src/AA_Shims.swift"
# macOS SDK 里完全不存在的 iOS-only 成员（不是 unavailable，flag 治不了它们）
cp "$SHIM_DIR/iOSOnly.swift" "$WORK/src/AB_iOSOnly.swift"

# ---------- 3. 类型检查 ----------
FILES=$(find "$WORK/src" -name '*.swift' | sort | tr '\n' ' ')

# shellcheck disable=SC2086
# `-disable-availability-checking` 是这套检查能「看见真错误」的前提，见文件头第 3 条。
# 没有它，任一处 iOS-only 调用都会让 swiftc 提前收工，后面的错误全部看不见。
swiftc -typecheck -sdk "$SDK" \
  -Xfrontend -disable-availability-checking \
  -I "$WORK" -L "$WORK" -lUIKit \
  $FILES > "$WORK/raw.txt" 2>&1

# 诊断是多行块：首行 `path:line:col: severity: message`，后面跟源码行与 note。
# 按块过滤（不能按行 grep）：只丢掉「因 macOS SDK 缺 UIKit 而被标 unavailable」
# 的那几条，它们是 iOS-only 的合法用法（navigationBarHidden 等）。
python3 - "$WORK/raw.txt" <<'PY'
import re
import sys

path = sys.argv[1]
lines = open(path, encoding='utf-8', errors='replace').read().split('\n')

blocks, cur = [], []
for line in lines:
    if re.match(r'^/.*:\d+:\d+: (error|warning|note): ', line):
        if cur:
            blocks.append(cur)
        cur = [line]
    elif cur:
        cur.append(line)
if cur:
    blocks.append(cur)

dropped = 0
kept = []
for b in blocks:
    if 'is unavailable in macOS' in b[0]:
        dropped += 1
        kept.append(b)
        continue
    kept.append(b)

out = '\n'.join('\n'.join(b).rstrip() for b in kept)
print(out, end='')
if dropped:
    print(f'\n（注意：{dropped} 条 unavailable 诊断本应被 -disable-availability-checking 消掉，'
          f'说明该符号在 macOS SDK 里完全不存在，检查会在此中断——请往 typecheck/UIKit.swift 补声明）')

has_error = any(re.search(r': error: ', b[0]) for b in kept)
sys.exit(1 if has_error else 0)
PY

status=$?
if [ $status -ne 0 ]; then
  echo ""
  echo "✗ 类型检查失败"
  exit 1
fi

echo "✓ 类型检查通过（$(echo "$FILES" | wc -w | tr -d ' ') 个文件）"
exit 0
