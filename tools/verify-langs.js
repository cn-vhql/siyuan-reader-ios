#!/usr/bin/env node
/**
 * 核对 highlight.js 的语言可用性。
 *
 * `vendor/highlight.min.js` 是 common bundle，只含常用语言；
 * `vendor/langs/*.min.js` 是 reader.js 按需补载的扩展语言。
 * 本脚本检查「思源里常出现的代码块语言」是否都能高亮。
 */
const fs = require('fs');
const path = require('path');
const { JSDOM } = require('jsdom');

const ROOT = path.resolve(__dirname, '..', 'SiYuanReader/Resources/webassets');
const VENDOR = path.join(ROOT, 'vendor');

// 思源笔记里最常见的代码块语言
const WANTED = [
  'python', 'javascript', 'typescript', 'bash', 'json', 'yaml', 'go', 'rust',
  'java', 'sql', 'xml', 'html', 'css', 'markdown', 'c', 'cpp', 'shell',
  'dockerfile', 'ini', 'nginx', 'swift', 'kotlin',
];

const dom = new JSDOM('<html><body></body></html>', { runScripts: 'dangerously', url: 'file:///' });
const { window } = dom;
const inject = (full) => {
  const el = window.document.createElement('script');
  el.textContent = fs.readFileSync(full, 'utf8');
  window.document.head.appendChild(el);
};

inject(path.join(VENDOR, 'highlight.min.js'));
const hljs = window.hljs;
if (!hljs) {
  console.error('vendor/highlight.min.js 载入失败');
  process.exit(2);
}

const extDir = path.join(VENDOR, 'langs');
const extensions = fs.existsSync(extDir)
  ? fs.readdirSync(extDir).filter((f) => f.endsWith('.min.js')).map((f) => f.replace(/\.min\.js$/, ''))
  : [];

console.log(`highlight.js ${hljs.versionString} · 扩展语言 ${extensions.length} 个\n`);

// 把扩展语言也注册进来，模拟 reader.js 运行后的最终状态
for (const name of extensions) {
  inject(path.join(extDir, name + '.min.js'));
}

let missing = 0;
for (const lang of WANTED) {
  const registered = !!hljs.getLanguage(lang);
  const aliasOk = registered || !!hljs.getLanguage(lang === 'html' ? 'xml' : lang);
  if (!aliasOk) {
    missing += 1;
    console.log(`MISS  ${lang.padEnd(12)} 未注册（common bundle 与 vendor/langs 都没有）`);
  } else {
    console.log(`OK    ${lang.padEnd(12)}${registered ? '' : '（用别名解析）'}`);
  }
}

console.log(`\n结果: ${WANTED.length - missing}/${WANTED.length} 可用`);
process.exit(missing ? 1 : 0);
