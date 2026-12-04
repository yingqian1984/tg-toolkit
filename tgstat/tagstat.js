#!/usr/bin/env node
/**
 * tagstat.js —— 统计 Telegram 频道里某个 hashtag 对应帖子的文件数量
 *
 * 用法：
 *   node tagstat.js <频道> <标签> [选项]
 *
 * 例：
 *   node tagstat.js example_channel MyTag
 *   node tagstat.js https://t.me/example_channel 汉化 --links out.txt
 *
 * 选项：
 *   --from=<file>     直接复用已导出的 JSON，不再联网
 *   --links=<file>    把命中的文件写成一行一个 t.me 链接
 *   --list            打印每个命中帖的明细
 *   --all-tags        额外输出频道里出现最多的 20 个标签
 *   --proxy=<url>     默认 http://127.0.0.1:7890，传 "" 表示不用代理
 *   --ntp=<host>      默认 ntp.aliyun.com
 *   --json            以 JSON 输出统计结果
 *   --keep            保留导出的原始 JSON（默认删除）
 */
'use strict';

const fs = require('fs');
const path = require('path');
const os = require('os');
const cp = require('child_process');

const BASE = path.resolve(__dirname, '..');
const TDL = path.join(BASE, 'tdl', 'tdl.exe');

function die(msg) {
  console.error('错误：' + msg);
  process.exit(1);
}

// ---------- 参数 ----------
const argv = process.argv.slice(2);
const pos = [];
const opt = {
  proxy: 'http://127.0.0.1:7890',
  ntp: 'ntp.aliyun.com',
  from: '',
  links: '',
  list: false,
  allTags: false,
  json: false,
  keep: false,
};
for (const a of argv) {
  if (a.startsWith('--from=')) opt.from = a.slice(7);
  else if (a.startsWith('--links=')) opt.links = a.slice(8);
  else if (a.startsWith('--proxy=')) opt.proxy = a.slice(8);
  else if (a.startsWith('--ntp=')) opt.ntp = a.slice(6);
  else if (a === '--list') opt.list = true;
  else if (a === '--all-tags') opt.allTags = true;
  else if (a === '--json') opt.json = true;
  else if (a === '--keep') opt.keep = true;
  else if (a === '--author-only') opt.authorOnly = true;
  else if (a.startsWith('--')) die('未知参数 ' + a);
  else pos.push(a);
}

if (pos.length < 2 && !opt.from) {
  die('用法: node tagstat.js <频道> <标签> [--links=out.txt] [--list] [--from=file.json]');
}
let channel = pos[0] || '';
const rawTag = pos[1] || '';
const tag = rawTag.replace(/^#+/, '').trim();
if (!tag && !opt.allTags) die('标签不能为空');

// 频道：允许直接粘 t.me 链接
channel = channel.replace(/^https?:\/\/t\.me\//i, '').replace(/\/.*$/, '').replace(/^@/, '').trim();

// ---------- 0. 代理端口自愈 ----------
// Clash / mihomo 的混合端口会变，默认值写死迟早失效。端口没在听时调
// tdl/proxy_detect.ps1 自动探测（mihomo 管道 → Verge 配置 → 扫常见端口，
// 每个候选都对 t.me 做真实 CONNECT 校验）。
const DETECT = path.join(BASE, 'tdl', 'proxy_detect.ps1');

function runDetect(args) {
  if (!fs.existsSync(DETECT)) return '';
  try {
    const out = cp.execFileSync(
      'powershell.exe',
      ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', DETECT].concat(args),
      { encoding: 'utf8', timeout: 40000, windowsHide: true, stdio: ['ignore', 'pipe', 'ignore'] }
    );
    return (out || '').trim();
  } catch (e) {
    return '';
  }
}

function healProxy(cur) {
  if (!cur) return cur;                 // 空 = 用户明确走直连
  const ok = runDetect(['-Test', cur]);
  if (ok) return ok;                    // 端口可用，尊重用户设置
  const found = runDetect([]);
  if (found) {
    process.stderr.write('代理 ' + cur + ' 无响应，已自动探测到 ' + found + '\n');
    return found;
  }
  process.stderr.write('代理 ' + cur + ' 无响应，也没探测到可用代理；请检查代理软件是否在跑\n');
  return cur;
}

opt.proxy = healProxy(opt.proxy);

// ---------- 1. 导出 ----------
function copyStorage() {
  const src = path.join(os.homedir(), '.tdl', 'data');
  if (!fs.existsSync(src)) die('找不到 tdl 会话目录：' + src + '\n请先登录：tdl.exe login -T qr --ntp ntp.aliyun.com --proxy http://127.0.0.1:7890');
  const dst = path.join(os.tmpdir(), 'tgstat-storage');
  fs.rmSync(dst, { recursive: true, force: true });
  fs.cpSync(src, dst, { recursive: true });
  return dst.replace(/\\/g, '/');
}

function runExport(outFile, storage) {
  const a = ['chat', 'export', '-c', channel, '--all', '--with-content', '-o', outFile];
  if (opt.proxy) a.push('--proxy', opt.proxy);
  if (opt.ntp) a.push('--ntp', opt.ntp);
  if (storage) a.push('--storage', 'type=bolt,path=' + storage);
  const r = cp.spawnSync(TDL, a, { encoding: 'utf8', maxBuffer: 256 * 1024 * 1024 });
  return ((r.stdout || '') + (r.stderr || '')).replace(/\r/g, '\n');
}

function exportChannel() {
  if (!fs.existsSync(TDL)) die('找不到 tdl.exe：' + TDL);
  const tmp = path.join(os.tmpdir(), 'tagstat-' + Date.now() + '.json');
  process.stderr.write('正在拉取频道消息…\n');
  let log = runExport(tmp, null);

  if (/used by another process|another process/i.test(log) || !fs.existsSync(tmp)) {
    // 有别的 tdl 在跑，复制一份会话库，用独立实例读
    process.stderr.write('会话库被占用，改用独立副本…\n');
    const storage = copyStorage();
    log = runExport(tmp, storage);
  }
  if (!fs.existsSync(tmp)) die('导出失败：\n' + log.slice(-800));

  let data;
  try {
    data = JSON.parse(fs.readFileSync(tmp, 'utf8'));
  } catch (e) {
    die('导出的 JSON 无法解析：' + e.message);
  }
  if (!opt.keep) { try { fs.unlinkSync(tmp); } catch (_) {} }
  else process.stderr.write('已保留导出：' + tmp + '\n');
  return data;
}

// ---------- 2. 相册归组 ----------
// Telegram 一个相册（album）里的消息：id 连续、Date 完全相同（同一秒）。
// 相册上限 10 条，这里放宽到 12 防止个别边界。
function groupAlbums(messages) {
  const msgs = messages.slice().sort((a, b) => a.id - b.id);
  const groups = [];
  let cur = null;
  for (const m of msgs) {
    if (cur && m.date === cur.date && m.id - cur.lastId <= 12) {
      cur.items.push(m); cur.lastId = m.id;
    } else {
      cur = { date: m.date, lastId: m.id, items: [m] };
      groups.push(cur);
    }
  }
  return groups;
}

const EXT = {
  img: /\.(jpg|jpeg|png|webp|gif|bmp|avif)$/i,
  vid: /\.(mp4|mov|mkv|webm|avi|m4v)$/i,
  zip: /\.(zip|rar|7z|tar|gz)$/i,
};
function kind(f) {
  if (!f) return 'none';
  if (EXT.img.test(f)) return 'img';
  if (EXT.vid.test(f)) return 'vid';
  if (EXT.zip.test(f)) return 'zip';
  return 'other';
}

function fmtTime(sec) {
  return new Date((sec + 8 * 3600) * 1000).toISOString().replace('T', ' ').slice(0, 16);
}

// ---------- 3. 统计 ----------
const data = opt.from ? JSON.parse(fs.readFileSync(opt.from, 'utf8')) : exportChannel();
const msgs = data.messages || [];
if (!msgs.length) die('该频道没有导出到任何消息（可能无法访问，或不是频道）');

const groups = groupAlbums(msgs);
const esc = tag.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const re = tag ? new RegExp('#\\s*' + esc + '(?![0-9A-Za-z_])', 'i') : null;
const hit = (m) => !!re && m.text && re.test(m.text);

// 标签可能出现在两种位置：
//   "Author: #MyTag"         → 这条帖子就是该作者的作品
//   "Authors represented ... #MyTag ..." → 合集公告，只是被列名，不是作者本人发的
function roleOf(text, t) {
  if (!text) return '';
  const reTag = new RegExp('#\\s*' + t.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '(?![0-9A-Za-z_])', 'i');
  const m = text.match(/Author[s]?\s*:\s*([^\n]*)/i);
  if (m && reTag.test(m[1])) return 'author';
  return m ? 'mention' : 'plain';
}

const hits = [];
for (const g of groups) {
  const cap = g.items.find(hit);
  if (cap) hits.push({ g, cap });
}

const files = [];
const authorFiles = [];
const detail = [];
let textOnly = 0;
const byRole = { author: { posts: 0, files: 0 }, mention: { posts: 0, files: 0 }, plain: { posts: 0, files: 0 } };
for (const { g, cap } of hits) {
  const f = g.items.filter((m) => m.file);
  if (!f.length) textOnly++;
  for (const m of f) files.push(m);
  const role = roleOf(cap.text, tag);
  byRole[role].posts++;
  byRole[role].files += f.length;
  if (role === 'author') for (const m of f) authorFiles.push(m);
  const cLine = (cap.text.match(/Characters?:([^\n]*)/i) || [])[1] || '';
  const chars = (cLine.match(/#[^\s#]+/g) || []).length;
  detail.push({
    id: g.items[0].id,
    lastId: g.items[g.items.length - 1].id,
    time: fmtTime(g.date),
    files: f.length,
    chars: chars,
    role: role,
    imgs: f.filter((m) => kind(m.file) === 'img').length,
    vids: f.filter((m) => kind(m.file) === 'vid').length,
    sample: (cap.text || '').replace(/\s+/g, ' ').slice(0, 60),
  });
}

const stat = {
  channel: channel,
  tag: tag,
  messages: msgs.length,
  albums: groups.length,
  posts: hits.length,
  textOnlyPosts: textOnly,
  files: files.length,
  images: files.filter((m) => kind(m.file) === 'img').length,
  videos: files.filter((m) => kind(m.file) === 'vid').length,
  archives: files.filter((m) => kind(m.file) === 'zip').length,
  others: files.filter((m) => kind(m.file) === 'other').length,
  from: hits.length ? fmtTime(hits[0].g.date) : '',
  to: hits.length ? fmtTime(hits[hits.length - 1].g.date) : '',
  byRole: byRole,
  idRange: files.length ? [files[0].id, files[files.length - 1].id] : [],
};

// 交叉校验：caption 里 Characters 标签数 与 组内文件数 是否一致
const checkable = detail.filter((d) => d.chars > 0);
const matched = checkable.filter((d) => d.chars === d.files).length;

if (opt.json) {
  console.log(JSON.stringify({ stat, detail }, null, 2));
} else {
  const P = (k, v) => console.log('  ' + k.padEnd(14, ' ') + v);
  console.log('');
  console.log('频道 @' + stat.channel + '  标签 #' + tag);
  console.log('─'.repeat(46));
  P('导出消息', stat.messages + ' 条');
  P('其中相册', stat.albums + ' 组');
  P('带该标签的帖', stat.posts + ' 条');
  P('纯文字公告', stat.textOnlyPosts + ' 条');
  P('文件合计', stat.files + ' 个');
  P('视频', stat.videos + ' 个');
  P('图片', stat.images + ' 个');
  if (stat.archives) P('压缩包', stat.archives + ' 个');
  if (stat.others) P('其他', stat.others + ' 个');
  P('时间跨度', stat.from + ' ~ ' + stat.to);
  if (stat.idRange.length) P('消息 ID', stat.idRange[0] + ' ~ ' + stat.idRange[1]);
  if (byRole.mention.posts || byRole.plain.posts) {
    P('标签身份', '作者本人 ' + byRole.author.posts + ' 帖 / ' + byRole.author.files + ' 个文件');
    if (byRole.mention.posts) P('', '仅被列名 ' + byRole.mention.posts + ' 帖 / ' + byRole.mention.files + ' 个文件');
    if (byRole.plain.posts) P('', '无 Author 行 ' + byRole.plain.posts + ' 帖 / ' + byRole.plain.files + ' 个文件');
  }
  if (checkable.length) {
    P('一致性校验', matched + '/' + checkable.length + ' 帖「角色标签数=文件数」吻合');
  }
  if (!stat.posts) {
    console.log('\n没有匹配到 #' + tag + '。可能有三种原因：');
    console.log('  1. 标签写法不同（繁简、大小写、下划线），加 --all-tags 看实际写法');
    console.log('  2. 标签在评论区而不是帖子正文里，本工具只读正文');
    console.log('  3. 帖子是纯图片无 caption');
  }

  if (opt.allTags) {
    const freq = new Map();
    for (const m of msgs) {
      if (!m.text) continue;
      for (const t of m.text.match(/#[^\s#]+/g) || []) {
        const k = t.slice(1);
        freq.set(k, (freq.get(k) || 0) + 1);
      }
    }
    const top = [...freq.entries()].sort((a, b) => b[1] - a[1]).slice(0, 20);
    console.log('\n出现最多的标签：');
    top.forEach(([k, v]) => console.log('  #' + k.padEnd(22) + v + ' 条'));
  }

  if (opt.list) {
    console.log('\n命中明细：');
    console.log('  ' + 'ID'.padEnd(7) + '文件'.padEnd(6) + '角色'.padEnd(9) + '时间'.padEnd(18) + '摘要');
    for (const d of detail) {
      const r = d.role === 'author' ? '作者' : (d.role === 'mention' ? '被列名' : '-');
      console.log('  ' + String(d.id).padEnd(7) + String(d.files).padEnd(6) + r.padEnd(9) + d.time.padEnd(18) + d.sample);
    }
  }
}

if (opt.links) {
  const src = opt.authorOnly ? authorFiles : files;
  const lines = src.slice().sort((a, b) => a.id - b.id)
    .map((m) => 'https://t.me/' + stat.channel + '/' + m.id);
  fs.writeFileSync(opt.links, lines.join('\r\n') + '\r\n', 'utf8');
  console.log('\n链接清单已写入 ' + opt.links + '（' + lines.length + ' 行' +
    (opt.authorOnly ? '，仅作者本人帖子' : '') + '）');
}
