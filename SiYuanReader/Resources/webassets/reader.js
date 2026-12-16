/* SiYuan Reader — WebView 侧渲染器
 * 职责：
 *  1. 把导出得到的 Markdown 渲染成 HTML（markdown-it + KaTeX + Mermaid + highlight.js）
 *  2. 重写图片路径为 siyuan-asset:// 自定义 scheme（内核资源需鉴权）
 *  3. 把 siyuan:// 链接点击回传给原生，由原生决定跳转
 * 约束：全部资源本地内置，不发起任何外网请求。
 */
(function () {
  'use strict';

  var ROOT = document.getElementById('root');
  var mermaidLoading = null;

  // ---------------------------------------------------------------- KaTeX 插件

  /**
   * 判断 `$` 能否开启/闭合行内公式。
   *
   * 中文排版里常见 `公式 $x$ 和后文`，因此不能照搬 markdown-it-katex 的
   * "闭合 $ 后不能是空格" 规则，否则中英文混排会全部解析失败。
   * 这里只做最小必要的约束：
   *   - 不能开启：`$` 后紧跟空白或数字（`$5`、`$ x`）
   *   - 不能闭合：`$` 前是空白（`x $`），或后紧跟数字（`$x$5`）
   */
  function canOpenMath(state, pos) {
    var next = pos + 1 <= state.posMax ? state.src.charCodeAt(pos + 1) : -1;
    if (next === -1) { return false; }
    if (next === 0x20 || next === 0x09 || next === 0x0a) { return false; }
    if (next >= 0x30 && next <= 0x39) { return false; }
    return true;
  }

  function canCloseMath(state, pos) {
    var prev = pos > 0 ? state.src.charCodeAt(pos - 1) : -1;
    var next = pos + 1 <= state.posMax ? state.src.charCodeAt(pos + 1) : -1;
    if (prev === -1) { return false; }
    if (prev === 0x20 || prev === 0x09 || prev === 0x0a) { return false; }
    if (next >= 0x30 && next <= 0x39) { return false; }
    return true;
  }

  function mathInline(state, silent) {
    if (state.src[state.pos] !== '$') { return false; }
    // 不满足开启条件时返回 false，让默认 text 规则把 `$` 当普通字符处理；
    // 直接改 state.pending 会绕过 markdown-it 的 token 边界，容易吞字符。
    if (!canOpenMath(state, state.pos)) { return false; }

    var start = state.pos + 1;
    var match = start;
    var found = -1;

    while ((match = state.src.indexOf('$', match)) !== -1) {
      // 跳过被转义的 \$
      var slashCount = 0;
      var probe = match - 1;
      while (probe >= start && state.src[probe] === '\\') { slashCount += 1; probe -= 1; }
      if (slashCount % 2 === 1) { match += 1; continue; }
      if (canCloseMath(state, match)) { found = match; break; }
      match += 1;
    }

    if (found === -1 || found === start) { return false; }

    if (!silent) {
      var token = state.push('math_inline', 'math', 0);
      token.markup = '$';
      token.content = state.src.slice(start, found);
    }
    state.pos = found + 1;
    return true;
  }

  function mathBlock(state, startLine, endLine, silent) {
    var start = state.bMarks[startLine] + state.tShift[startLine];
    var max = state.eMarks[startLine];

    if (start + 2 > max) { return false; }
    if (state.src.slice(start, start + 2) !== '$$') { return false; }

    var pos = start + 2;
    var firstLine = state.src.slice(pos, max);
    var found = false;
    var lastLine = '';

    if (firstLine.trim().slice(-2) === '$$') {
      firstLine = firstLine.trim().slice(0, -2);
      found = true;
    }

    var next = startLine;

    // 单行形式 `$$x$$` 已在上面闭合，不能再向下扫描，
    // 否则会把后面若干行一起吞进来（state.line 也会跳过头）。
    if (!found) {
      for (;;) {
        next += 1;
        if (next >= endLine) { break; }
        pos = state.bMarks[next] + state.tShift[next];
        max = state.eMarks[next];

        if (pos < max && state.tShift[next] < state.blkIndent) { break; }
        if (state.src.slice(pos, max).trim().slice(-2) === '$$') {
          var lastPos = state.src.slice(0, max).lastIndexOf('$$');
          lastLine = state.src.slice(pos, lastPos);
          found = true;
          break;
        }
      }
    }

    // 没有闭合的 `$$` 必须交回给 paragraph 规则，
    // 否则整个 `$$` 会一路吃到文末，把后面的正文全当公式内容。
    if (!found) { return false; }

    state.line = next + 1;
    var token = state.push('math_block', 'math', 0);
    token.block = true;
    token.content =
      (firstLine && firstLine.trim() ? firstLine + '\n' : '') +
      state.getLines(startLine + 1, next, state.tShift[startLine], true) +
      (lastLine && lastLine.trim() ? lastLine : '');
    token.map = [startLine, state.line];
    token.markup = '$$';
    return true;
  }

  function katexPlugin(md, options) {
    options = options || {};

    function renderMath(src, displayMode) {
      if (typeof katex === 'undefined') { return escapeHtml(src); }
      try {
        return katex.renderToString(src, {
          displayMode: displayMode,
          throwOnError: options.throwOnError !== false ? false : true,
          errorColor: '#cc0000',
          strict: 'ignore',
          trust: false,
          macros: options.macros || {}
        });
      } catch (err) {
        return '<span class="katex-error">' + escapeHtml(String(err)) + '</span>';
      }
    }

    md.inline.ruler.after('escape', 'math_inline', mathInline);
    md.block.ruler.after('blockquote', 'math_block', mathBlock, {
      alt: ['paragraph', 'reference', 'blockquote', 'list']
    });
    md.renderer.rules.math_inline = function (tokens, idx) {
      return renderMath(tokens[idx].content, false);
    };
    md.renderer.rules.math_block = function (tokens, idx) {
      return '<div class="math-block">' + renderMath(tokens[idx].content, true) + '</div>\n';
    };
  }

  // ---------------------------------------------------------------- 工具函数

  function escapeHtml(str) {
    return String(str)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  /** 去掉导出时附带的 YAML frontmatter，避免被渲染成表格或分隔线 */
  function stripFrontMatter(markdown) {
    var text = markdown.replace(/^\uFEFF/, '');
    var match = text.match(/^---\r?\n([\s\S]*?)\r?\n---\r?\n?/);
    if (match) { return text.slice(match[0].length); }
    return text;
  }

  /** 思源导出偶尔带零宽字符段落占位，清理掉 */
  function normalizeZeros(text) {
    return text
      .replace(/^[\u200b\u200c\u200d\ufeff]+$/gm, '')
      .replace(/\u00a0/g, ' ');
  }

  /**
   * 思源把块属性写成 IAL：`...{: style="width: 1116px;"}`。
   * 导出 Markdown 会带上它，markdown-it 不认识会当正文输出，
   * 这里统一剥掉，并把 width 抽出来留给图片渲染使用。
   */
  function stripIAL(markdown) {
    return markdown.replace(/\{:[^{}]*\}/g, '');
  }

  /** 相对资源路径 → siyuan-asset:// 自定义 scheme */
  function toAssetURL(raw) {
    if (!raw) { return raw; }
    var src = String(raw).trim();
    if (/^(https?:|data:|blob:|siyuan-asset:)/i.test(src)) { return src; }
    var cleaned = src.replace(/^\.\//, '').replace(/^\//, '');
    if (cleaned.indexOf('assets/') !== 0) { cleaned = 'assets/' + cleaned; }
    return 'siyuan-asset://' + cleaned;
  }

  /** 给容器内所有相对图片/视频路径加自定义 scheme */
  function rewriteAssets(container) {
    container.querySelectorAll('img, video, audio, source').forEach(function (el) {
      ['src', 'data-src', 'poster'].forEach(function (attr) {
        var value = el.getAttribute(attr);
        if (value) { el.setAttribute(attr, toAssetURL(value)); }
      });
      el.removeAttribute('srcset');
      var link = el.closest('a');
      if (link) { link.removeAttribute('href'); }
      el.setAttribute('loading', 'lazy');
      el.setAttribute('decoding', 'async');
    });
  }

  /** markdown-it 默认把 `[ ]` 渲染成纯文本，这里补成任务列表 */
  /**
   * 任务列表。
   *
   * 思源的任务标记除 `[ ]` / `[x]` 外还有：
   *   `[/]` 进行中、`[-]` 已取消、`[>]` 顺延、`[?]` 待定
   * 原生导出会把它们归一化成 `[X]`，所以调用 exportMdContent 时传了
   * preserveTaskMarkers: true 来保留原标记，这里把它们转成对应样式。
   */
  function applyTaskList(container) {
    container.querySelectorAll('li').forEach(function (li) {
      var first = li.firstElementChild;
      var target = first && first.tagName === 'P' ? first : li;
      var node = target.firstChild;
      if (!node || node.nodeType !== 3) { return; }

      // 思源还会写成 [/] [- ] 等带空格的变体，统一宽松匹配
      var match = node.nodeValue.match(/^\[([ xX/\->?])\]\s+/);
      if (!match) { return; }

      var mark = match[1].toLowerCase();
      node.nodeValue = node.nodeValue.slice(match[0].length);
      var box = document.createElement('input');
      box.type = 'checkbox';
      box.disabled = true;
      box.checked = mark === 'x';
      target.insertBefore(box, target.firstChild);
      li.classList.add('task-item');

      if (mark !== 'x' && mark !== ' ') {
        // 非二态标记：标上 data-task 让 CSS 画成对应颜色的小方块
        box.dataset.task = mark;
        li.classList.add('task-item--' + (mark === '-' ? 'cancelled' : mark === '/' ? 'doing' : 'other'));
      }
    });
  }

  /// 已尝试加载过的扩展语言，避免重复插入 script
  var extraLangs = {};

  /// highlight.js 的 common bundle 不含 dockerfile / nginx 等，
  /// 按需从 vendor/langs/ 补载一次（全部离线，位于 App bundle 内）
  function ensureLanguage(lang, done) {
    if (typeof hljs === 'undefined' || !lang) { done(); return; }
    if (hljs.getLanguage(lang)) { done(); return; }
    if (extraLangs[lang]) { extraLangs[lang].push(done); return; }

    extraLangs[lang] = [done];
    var script = document.createElement('script');
    script.src = 'vendor/langs/' + lang + '.min.js';
    script.onload = function () { flush(lang); };
    script.onerror = function () { flush(lang); };
    document.head.appendChild(script);
  }

  function flush(lang) {
    var waiting = extraLangs[lang] || [];
    extraLangs[lang] = [];
    waiting.forEach(function (fn) { try { fn(); } catch (_) {} });
  }

  /// 从 class 名里取语言：markdown-it 输出 language-python / lang-python
  function langOf(code) {
    var match = /(?:^|\s)(?:language|lang)-([\w+#-]+)/.exec(code.className || '');
    return match ? match[1].toLowerCase() : '';
  }

  function highlightAll(container) {
    if (typeof hljs === 'undefined') { return; }
    container.querySelectorAll('pre > code').forEach(function (code) {
      if (code.dataset.highlighted === 'yes') { return; }
      if (code.parentElement.classList.contains('mermaid-source')) { return; }
      var lang = langOf(code);
      if (lang === 'mermaid') { return; }

      var run = function () {
        if (code.dataset.highlighted === 'yes') { return; }
        try {
          hljs.highlightElement(code);
        } catch (_) { /* 语言仍不可用时保持纯文本 */ }
      };

      if (lang) { ensureLanguage(lang, run); } else { run(); }
    });
  }

  // ---------------------------------------------------------------- Mermaid

  function loadMermaid() {
    if (window.mermaid) { return Promise.resolve(window.mermaid); }
    if (mermaidLoading) { return mermaidLoading; }

    mermaidLoading = new Promise(function (resolve, reject) {
      var script = document.createElement('script');
      script.src = 'vendor/mermaid.min.js';
      script.onload = function () {
        try {
          var dark = window.matchMedia('(prefers-color-scheme: dark)').matches;
          window.mermaid.initialize({
            startOnLoad: false,
            securityLevel: 'loose',
            theme: dark ? 'dark' : 'default',
            fontFamily: '-apple-system, "PingFang SC", sans-serif'
          });
          resolve(window.mermaid);
        } catch (err) {
          reject(err);
        }
      };
      script.onerror = function () { reject(new Error('mermaid 载入失败')); };
      document.head.appendChild(script);
    });
    return mermaidLoading;
  }

  function renderMermaid(container) {
    var blocks = Array.prototype.slice.call(
      container.querySelectorAll('pre > code.language-mermaid, pre > code.lang-mermaid')
    );
    if (!blocks.length) { return Promise.resolve(); }

    blocks.forEach(function (code) {
      var pre = code.parentElement;
      var wrap = document.createElement('div');
      wrap.className = 'mermaid-wrap';
      var holder = document.createElement('pre');
      holder.className = 'mermaid';
      holder.textContent = code.textContent;
      wrap.appendChild(holder);
      pre.replaceWith(wrap);
    });

    var nodes = container.querySelectorAll('.mermaid');
    if (!nodes.length) { return Promise.resolve(); }

    return loadMermaid().then(function (mermaid) {
      if (typeof mermaid.run === 'function') {
        return mermaid.run({ nodes: nodes });
      }
      return Promise.all(Array.prototype.map.call(nodes, function (node, index) {
        return mermaid.render('mermaid-' + Date.now() + '-' + index, node.textContent)
          .then(function (result) { node.innerHTML = result.svg; });
      }));
    }).catch(function () {
      nodes.forEach(function (node) {
        node.className = 'mermaid-source';
        node.textContent = node.textContent;
      });
    });
  }

  // ---------------------------------------------------------------- 配置与实例

  var md = window.markdownit({
    html: true,
    linkify: false,
    typographer: false,
    breaks: false,
    highlight: null
  });

  md.use(katexPlugin, {});

  md.renderer.rules.image = function (tokens, idx, options, env, self) {
    var token = tokens[idx];
    var src = token.attrGet('src') || '';
    var alt = self.renderInlineAsText(token.children || [], options, env);
    var title = token.attrGet('title');

    var attrs = ' src="' + escapeHtml(toAssetURL(src)) + '"';
    attrs += ' alt="' + escapeHtml(alt) + '"';
    if (title) { attrs += ' title="' + escapeHtml(title) + '"'; }
    attrs += ' loading="lazy" decoding="async"';

    // markdown-it 不会给 image token 写 meta.inline；用 level 判断是否在段落内
    var inline = token.level > 0;
    if (inline) { return '<img' + attrs + ' class="inline-img">'; }
    return '<img' + attrs + '>';
  };

  // 链接：思源内部链接交给原生处理
  var defaultLinkOpen = md.renderer.rules.link_open ||
    function (tokens, idx, options, env, self) { return self.renderToken(tokens, idx, options); };

  md.renderer.rules.link_open = function (tokens, idx, options, env, self) {
    var href = tokens[idx].attrGet('href') || '';
    if (/^siyuan:\/\//i.test(href)) {
      tokens[idx].attrSet('data-siyuan-href', href);
      tokens[idx].attrSet('href', '#');
    } else if (/^(https?:)?\/\//i.test(href)) {
      tokens[idx].attrSet('rel', 'noopener noreferrer');
    }
    return defaultLinkOpen(tokens, idx, options, env, self);
  };

  // ---------------------------------------------------------------- 与原生交互

  function postNative(payload) {
    try {
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.reader) {
        window.webkit.messageHandlers.reader.postMessage(payload);
      }
    } catch (_) { /* 非 WKWebView 环境忽略 */ }
  }

  document.addEventListener('click', function (event) {
    var anchor = event.target && event.target.closest ? event.target.closest('a') : null;
    if (!anchor) { return; }

    var siyuanHref = anchor.getAttribute('data-siyuan-href');
    if (siyuanHref) {
      event.preventDefault();
      postNative({ type: 'siyuanLink', href: siyuanHref });
      return;
    }

    var href = anchor.getAttribute('href');
    if (!href || href.charAt(0) === '#') { return; }
    if (/^(https?:)?\/\//i.test(href)) {
      event.preventDefault();
      postNative({ type: 'externalLink', href: href });
    }
  }, true);

  // ---------------------------------------------------------------- 下拉手势

  // 在文档**顶部**继续下拉（overscroll）时通知原生「下一篇」。
  //
  // 为什么做在 JS 里而不是 SwiftUI 的 `DragGesture`：
  // 正文在 `WKWebView` 里，触摸事件先被它的 scrollView 吃掉，
  // SwiftUI 挂在 representable 上的手势拿不到稳定的事件序列（时灵时不灵）。
  // JS 里只监听一件很具体的事：已经滚到 0 还在往下拖——这与
  // 「下拉刷新」是同一个手势习惯，不会和正常翻页混淆。
  //
  // 阈值 84pt 刻意偏大：在顶部误拖一点就开始跳文档比少一个入口更打扰。
  var pullStartY = null;
  var pullFired = false;

  document.addEventListener('touchstart', function (event) {
    if (event.touches.length !== 1) { pullStartY = null; return; }
    if ((window.scrollY || document.documentElement.scrollTop || 0) > 0) {
      pullStartY = null;
      return;
    }
    pullStartY = event.touches[0].clientY;
    pullFired = false;
  }, { passive: true });

  document.addEventListener('touchmove', function (event) {
    if (pullStartY === null || pullFired) { return; }
    var delta = event.touches[0].clientY - pullStartY;
    if (delta > 84) {
      pullFired = true;
      pullStartY = null;
      postNative({ type: 'nextDoc' });
    }
  }, { passive: true });

  document.addEventListener('touchend', function () { pullStartY = null; }, { passive: true });

  // ---------------------------------------------------------------- 侧滑返回

  // 从屏幕左边缘右拖返回上一页。
  //
  // 为什么这条要做在 JS 里：阅读页整页是 `WKWebView`，触摸事件全部落在它的
  // scrollView 上，SwiftUI 挂在外面的手势收不到（阅读页是唯一这样的页面，
  // 其余页面走 `SwipeBackModifier`）。
  //
  // 只认两种轨迹，和原生那套判据保持一致：
  //   - 起点在左边缘 28pt 内，且水平右拖超过 60pt（或甩得快）；
  //   - 横向位移必须大于纵向，否则上下滚动会被误判。
  //
  // 命中后 `preventDefault` 掉这次 touchend 后续的点击，避免松手时
  // 恰好点到左边缘的链接。
  var backStartX = null;
  var backStartY = null;
  var backFired = false;

  document.addEventListener('touchstart', function (event) {
    if (event.touches.length !== 1) { backStartX = null; return; }
    backStartX = event.touches[0].clientX;
    backStartY = event.touches[0].clientY;
    backFired = false;
  }, { passive: true });

  document.addEventListener('touchmove', function (event) {
    if (backStartX === null || backFired) { return; }
    if (backStartX > 28) { backStartX = null; return; }
    var dx = event.touches[0].clientX - backStartX;
    var dy = Math.abs(event.touches[0].clientY - backStartY);
    if (dx < 60 || dx <= dy) { return; }
    backFired = true;
    backStartX = null;
    postNative({ type: 'swipeBack' });
  }, { passive: true });

  document.addEventListener('touchend', function () {
    backStartX = null;
    backStartY = null;
  }, { passive: true });

  // ---------------------------------------------------------------- 渲染入口

  function renderError(message) {
    ROOT.innerHTML = '<div class="error-box">' + escapeHtml(message) + '</div>';
  }

  function render(markdown, options) {
    options = options || {};
    try {
      if (!markdown) {
        renderError('文档内容为空');
        return;
      }

      var text = normalizeZeros(stripIAL(stripFrontMatter(markdown)));
      var html = md.render(text);
      ROOT.innerHTML = html;

      // 换篇淡入：极短的一次透明度过渡，给「内容换了」一个视觉上的段落感。
      //
      // 先摘掉旧类、强制一次重排、再挂回去——否则连续两次 render 时
      // 类名没变，浏览器认为动画已经在跑/跑完了，不会重新触发。
      // `prefers-reduced-motion` 的退让在 app.css 里处理，这里不做分支。
      ROOT.classList.remove('doc-enter');
      void ROOT.offsetWidth;
      ROOT.classList.add('doc-enter');

      applyTaskList(ROOT);
      rewriteAssets(ROOT);
      highlightAll(ROOT);

      renderMermaid(ROOT);

      // 文末两块由原生算好后单独下发（`setTail`）：
      // 它们是**异步**的（一个要等书架树、一个要在全库上算相似度），
      // 不能卡住正文渲染。重渲染时状态归零，等原生重新下发——
      // 顺手也保证不会把上一篇的「下一篇」留在新正文下面。
      tailState.next = null;
      tailState.related = [];
      clearTail();

      // 恢复滚动位置（同文档重渲染时）
      if (typeof options.scrollY === 'number' && options.scrollY > 0) {
        window.scrollTo(0, options.scrollY);
      }
    } catch (err) {
      renderError('渲染失败：' + (err && err.message ? err.message : String(err)));
    }
  }

  function setTheme(isDark) {
    var dark = document.getElementById('hljs-dark');
    var light = document.getElementById('hljs-light');
    if (dark) { dark.disabled = !isDark; }
    if (light) { light.disabled = isDark; }
    document.documentElement.style.colorScheme = isDark ? 'dark' : 'light';
  }

  // 底部留白由原生算（见 ReaderWebView.applyBottomInset）。
  // 走 CSS 变量而不是直接改 body.style.paddingBottom：
  // app.css 里的那条 padding 还包含左右和顶部的值，直接覆盖会把它们一起冲掉。
  function setBottomInset(px) {
    document.documentElement.style.setProperty('--bottom-inset', px + 'px');
  }

  // ---------------------------------------------------------------- 文末模块

  // 「下一篇」与「相关内容」都是正文流**末尾**的块，样式完全一致
  // （同一套 `.related-block` / `.related-item` 类，标题文案不同）。
  //
  // 为什么放在流里而不是原生 overlay 悬浮条：读到文章最后一自然段时
  // 「接下来读什么」才有意义；固定条会一直盖着正文，还得让原生算一段
  // 底部留白去躲它。做成流里的块之后，那一整类「留白算多了/算少了」的问题
  // 直接消失，滚动到底自然出现。
  //
  // 两块要按固定顺序叠放（下一篇在前、相关内容在后），所以状态存在这里、
  // 由 `renderTail()` 统一重建：原生一次 `setTail` 把两份数据一起交过来，
  // 顺序不取决于谁先到。
  var tailState = { next: null, related: [] };

  /** 移除文末的两块（没有就什么都不做） */
  function clearTail() {
    ['next-block', 'related-block'].forEach(function (id) {
      var old = document.getElementById(id);
      if (old && old.parentNode) { old.parentNode.removeChild(old); }
    });
  }

  /**
   * 造一个文末块。items 为空则返回 null（整块不显示，也就不占高度）。
   *
   * item: { id, title, reason }，reason 可缺省。
   *
   * 点击不直接用 `<a href>`：这些是思源文档 id，不是 URL，WebView 无法自行跳转，
   * 必须回传原生（复用既有的 `siyuanLink` 通道，原生那条路径已经处理了
   * 「当前文档内跳转」等边界情况）。
   */
  function buildTailBlock(id, titleText, items) {
    if (!items || !items.length) { return null; }

    var wrap = document.createElement('div');
    wrap.id = id;
    wrap.className = 'related-block';

    var title = document.createElement('div');
    title.className = 'related-title';
    title.textContent = titleText;
    wrap.appendChild(title);

    items.forEach(function (item) {
      var row = document.createElement('a');
      row.className = 'related-item';
      // 保留真实 href 以便长按/辅助功能识别为链接，但点击被上面的
      // 全局 capture 监听器拦下（data-siyuan-href 优先）。
      row.setAttribute('data-siyuan-href', 'siyuan://blocks/' + item.id);
      row.setAttribute('href', '#');

      var head = document.createElement('div');
      head.className = 'related-head';
      head.textContent = item.title;
      row.appendChild(head);

      if (item.reason) {
        var reason = document.createElement('div');
        reason.className = 'related-reason';
        reason.textContent = item.reason;
        row.appendChild(reason);
      }

      wrap.appendChild(row);
    });

    return wrap;
  }

  /** 按固定顺序重建文末两块。任一为空就整块不显示。 */
  function renderTail() {
    clearTail();
    var next = buildTailBlock('next-block', '下一篇', tailState.next ? [tailState.next] : []);
    if (next) { ROOT.appendChild(next); }
    var related = buildTailBlock('related-block', '相关内容', tailState.related);
    if (related) { ROOT.appendChild(related); }
  }

  /**
   * 一次性下发文末两块。`next` 为 null、`related` 为空数组时对应那块不显示。
   *
   * 做成一个方法而不是 `setNextDoc` + `setRelated`：两块在 JS 侧是**一起**
   * 重建的（`renderTail` 会先清后建），分两次调就是清两次建两次，
   * 中间那一帧 DOM 是空的（列表会闪）。
   */
  function setTail(next, related) {
    tailState.next = next || null;
    tailState.related = related || [];
    renderTail();
  }

  window.ReaderApp = {
    render: render,
    setTheme: setTheme,
    setBottomInset: setBottomInset,
    setTail: setTail,
    error: renderError
  };

  postNative({ type: 'ready' });
})();
