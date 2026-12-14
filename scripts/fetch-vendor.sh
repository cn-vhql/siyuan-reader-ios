#!/usr/bin/env bash
# 拉取 WebView 渲染所需的第三方前端静态资源到 Resources/webassets/vendor。
# 默认使用 npm registry（jsdelivr 在部分网络下不可达）。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VENDOR="$ROOT/SiYuanReader/Resources/webassets/vendor"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

REGISTRY="${NPM_REGISTRY:-https://registry.npmjs.org}"
KATEX_VER="${KATEX_VER:-0.16.11}"
MARKDOWN_IT_VER="${MARKDOWN_IT_VER:-14.3.3}"
MERMAID_VER="${MERMAID_VER:-10.9.1}"
HLJS_VER="${HLJS_VER:-11.11.1}"

fetch() { # fetch <pkg> <version>
  local pkg="$1" ver="$2" base
  base="$(echo "$pkg" | tr '/@' '__')"
  ( cd "$TMP" && npm pack "$pkg@$ver" --registry "$REGISTRY" --silent >/dev/null )
  mkdir -p "$TMP/$base"
  tar xzf "$TMP/${pkg##*/}-$ver.tgz" -C "$TMP/$base" --strip-components=1
  echo "$TMP/$base"
}

mkdir -p "$VENDOR/fonts" "$VENDOR/css" "$VENDOR/langs"

KATEX="$(fetch katex "$KATEX_VER")"
cp "$KATEX/dist/katex.min.js" "$KATEX/dist/katex.min.css" "$VENDOR/"
cp "$KATEX"/dist/fonts/*.woff2 "$VENDOR/fonts/"

MDIT="$(fetch markdown-it "$MARKDOWN_IT_VER")"
cp "$MDIT/dist/markdown-it.min.js" "$VENDOR/"

MERMAID="$(fetch mermaid "$MERMAID_VER")"
cp "$MERMAID/dist/mermaid.min.js" "$VENDOR/"

HLJS="$(fetch @highlightjs/cdn-assets "$HLJS_VER")"
cp "$HLJS/highlight.min.js" "$VENDOR/"
cp "$HLJS/styles/github.min.css" "$HLJS/styles/github-dark.min.css" "$VENDOR/css/"

for lang in python javascript typescript bash json yaml go rust java sql xml css markdown \
            c cpp shell dockerfile ini nginx swift kotlin; do
  [ -f "$HLJS/languages/$lang.min.js" ] && cp "$HLJS/languages/$lang.min.js" "$VENDOR/langs/"
done

echo "vendor ready: $(du -sh "$VENDOR" | cut -f1) -> $VENDOR"
