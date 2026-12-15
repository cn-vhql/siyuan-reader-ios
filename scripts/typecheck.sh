#!/usr/bin/env bash
#
# 在 macOS 上对全部 Swift 源文件做 `swiftc -typecheck`。
#
# 为什么需要这个脚本：项目只能在 macOS 上编译，CI 一次往返要几分钟。
# 本机若只装了 Command Line Tools（没有 Xcode），依然可以做**真类型检查**，
# 只要补两个缺口：
#   1. UIKit —— CLT 只有 macOS SDK，没有 UIKit。用 `scripts/typecheck/UIKit.swift`
#      这个最小桩模块顶上（只声明本项目实际用到的符号，签名与真 UIKit 一致）。
#   2. SwiftUI 宏 —— `@State` / `@Binding` 等是宏，编译它们需要 SwiftUIMacros
#      插件，而插件只在 Xcode 里。脚本把这些属性包装器替换成类型兼容的
#      propertyWrapper 桩，于是宏不再被需要。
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
    -e 's/@State(\([^)]*\))? +private +var/@StubState var/' \
    -e 's/@State(\([^)]*\))? +var/@StubState var/' \
    -e 's/@StateObject +private +var/@StubState var/' \
    -e 's/@StateObject +var/@StubState var/' \
    -e 's/@Binding +var/@StubBinding var/' \
    -e 's/@ObservedObject +private +var/@StubObserved var/' \
    -e 's/@ObservedObject +var/@StubObserved var/' \
    -e 's/@EnvironmentObject +private +var/@StubEnvObject var/' \
    -e 's/@EnvironmentObject +var/@StubEnvObject var/' \
    -e 's/@Environment\(([^)]*)\) +private +var/@StubEnv(\1) var/' \
    -e 's/@Environment\(([^)]*)\) +var/@StubEnv(\1) var/' \
    -e 's/@FocusState +private +var/@StubFocus var/' \
    -e 's/@FocusState +var/@StubFocus var/' \
    -e 's/@AppStorage\(([^)]*)\) +private +var/@StubAppStorage(\1) var/' \
    -e 's/@AppStorage\(([^)]*)\) +var/@StubAppStorage(\1) var/' \
    -e 's/StateObject\(wrappedValue:/StubState(wrappedValue:/g' \
    -e 's/ObservedObject\(wrappedValue:/StubObserved(wrappedValue:/g' \
    "$1"
}

for f in $(find SiYuanReader -name '*.swift' | sort); do
  # 用路径展平成文件名，避免子目录重名
  rewrite_macros "$f" > "$WORK/src/$(echo "$f" | tr '/' '_')"
done

cp "$SHIM_DIR/Shims.swift" "$WORK/src/AA_Shims.swift"

# ---------- 3. 类型检查 ----------
FILES=$(find "$WORK/src" -name '*.swift' | sort | tr '\n' ' ')

# shellcheck disable=SC2086
swiftc -typecheck -sdk "$SDK" \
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
        continue
    kept.append(b)

out = '\n'.join('\n'.join(b).rstrip() for b in kept)
print(out, end='')
if dropped:
    print(f'\n（已忽略 {dropped} 条 macOS-only 的 unavailable 提示：UIKit-only 修饰符，iOS 上合法）')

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
