#!/usr/bin/env node
/**
 * 渲染回归测试：把 Markdown 喂给 reader.js，断言生成的 DOM。
 *
 * 用途：改动 `SiYuanReader/Resources/webassets/reader.js` 后跑一遍，
 * 确认公式、图片、任务列表、代码高亮、Mermaid、表格、思源链接都没坏。
 *
 * 用法:
 *   npm install jsdom                 # 只需一次
 *   node tools/verify-render.js       # 用内置样例
 *   node tools/verify-render.js doc.md
 */
const fs = require('fs');
const path = require('path');
const { JSDOM, VirtualConsole } = require('jsdom');

const ROOT = path.resolve(__dirname, '..', 'SiYuanReader/Resources/webassets');

const SAMPLE = `---
title: 测试
---

# 测试

行内公式 $a^2+b^2=c^2$ 和 $E=mc^2$，中文夹在中间不能被吃进公式。

$$
\\int_0^\\infty e^{-x^2} dx = \\frac{\\sqrt{\\pi}}{2}
$$

- [ ] 未完成
- [x] 已完成

![图片](assets/image-demo.png)

[内部链接](siyuan://blocks/20251213151005-j9ssiwt)

[外部链接](https://example.com)

\`\`\`python
def hello():
    print("hi")
\`\`\`

\`\`\`mermaid
graph TD
  A[开始] --> B{判断}
  B -->|是| C[结束]
\`\`\`

| a | b |
|---|---|
| 1 | 2 |

![](assets/demo.svg){: style="width: 1116px;"}
`;

function load(markdownFile) {
  const html = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
  const errors = [];
  const vc = new VirtualConsole();
  vc.on('jsdomError', (e) => errors.push('jsdomError: ' + e.message));

  const dom = new JSDOM(html, {
    runScripts: 'dangerously',
    pretendToBeVisual: true,
    virtualConsole: vc,
    url: 'file://' + ROOT + '/index.html',
  });

  const { window } = dom;
  // index.html 的 <script src> 在 jsdom 里不会自动加载，按原顺序手工注入
  for (const file of ['vendor/markdown-it.min.js', 'vendor/katex.min.js', 'vendor/highlight.min.js', 'reader.js']) {
    const full = path.join(ROOT, file);
    if (!fs.existsSync(full)) {
      console.error('缺少 vendor 资源:', file, '（先跑 ./scripts/fetch-vendor.sh）');
      process.exit(2);
    }
    const el = window.document.createElement('script');
    el.textContent = fs.readFileSync(full, 'utf8');
    window.document.head.appendChild(el);
  }

  return { window, errors };
}

const markdown = fs.existsSync(process.argv[2] || '')
  ? fs.readFileSync(process.argv[2], 'utf8')
  : SAMPLE;

const { window, errors } = load(process.argv[2]);
const d = window.document;

setTimeout(() => {
  try {
    window.ReaderApp.render(markdown);
  } catch (e) {
    console.log('RENDER THREW:', e.message);
  }

  const root = d.getElementById('root') || d.body;
  const q = (sel) => root.querySelectorAll(sel);
  const checks = [];
  const ck = (name, cond, extra = '') => checks.push([cond ? 'PASS' : 'FAIL', name, extra]);

  ck('行内公式渲染', q('.katex').length >= 2, `katex=${q('.katex').length}`);
  ck('块级公式渲染', q('.katex-display').length >= 1, '');

  const imgs = Array.from(q('img'));
  ck('图片走自定义 scheme', imgs.length > 0 && imgs.every((i) => (i.getAttribute('src') || '').startsWith('siyuan-asset://')),
    imgs.map((i) => i.getAttribute('src')).join(','));

  const text = root.textContent || '';
  ck('IAL 未泄漏到正文', !text.includes('{: '), '');
  ck('图片语法未当正文', !/!\[[^\]]*\]\(/.test(text), '');

  const tasks = Array.from(q('li')).filter((li) => li.querySelector('input[type=checkbox]'));
  ck('任务列表', tasks.length >= 2 && tasks.some((li) => li.querySelector('input[type=checkbox]').checked),
    `tasks=${tasks.length}`);

  const codes = Array.from(q('pre code'));
  ck('代码块高亮', codes.some((c) => (c.className || '').includes('hljs')), `blocks=${codes.length}`);
  ck('mermaid 未被 hljs 处理', codes.every((c) => !/lang(uage)?-mermaid/.test(c.className || '')));

  ck('表格渲染', q('table').length >= 1, '');
  ck('思源链接交给原生', Array.from(q('a')).some((a) => a.hasAttribute('data-siyuan-href')), '');
  ck('无 JS 错误', errors.length === 0, errors.slice(0, 3).join(' | '));

  for (const [status, name, extra] of checks) {
    console.log(`${status}  ${name}${extra ? '  (' + extra + ')' : ''}`);
  }
  const failed = checks.filter((c) => c[0] === 'FAIL').length;
  console.log(`\n结果: ${checks.length - failed}/${checks.length} 通过`);
  window.close();
  process.exit(failed ? 1 : 0);
}, 400);
