// 书摊（桌面端，侧栏伪装为「资料库」）：把本地 txt / md 小说挂到房间里，同房间在线的人能看到并借阅。
// 协议与手机端 mobile/lib/shelf/shelf_hub.dart 一致，全部走现有加密中继，服务器不存任何东西：
//   shelf {books:[meta]}  广播目录（不含正文）      bget  {book, rid}          定向索取正文
//   bpart {rid, book, i, n, d}  正文 gzip→base64 后分块回传   bnak  {rid, book}  已下架 / 正忙
//   brevoke {books:[id]}  书主收回：借过的人删掉本机正文，只留「已收回」的封面
// 书 ID = sha256(规范化正文的 UTF-8) 前 16 位十六进制，接收方据此校验。
// 本机存储：IndexedDB（挂载的书、借过的书），只存在这台电脑上。
import { getLang } from './i18n.js';
import { randomId } from './crypto.js';
import { gzipSync, gunzipSync } from 'fflate';

export const COVER_COUNT = 12;
const MAX_BOOKS = 30;
const MAX_TITLE = 40;
const MAX_FILE = 20 * 1024 * 1024;
// 文章：单篇、不分章，显示在资料库的文章列表里；限制篇幅
const MAX_ARTICLE_CHARS = 30000;
const MAX_ARTICLE_BYTES = 256 * 1024;
const PIECE = 48 * 1024;
const PACE = 140;
const STALL = 25000;
const ID_RE = /^[a-f0-9]{16}$/;

const L = (zh, en) => (getLang() === 'en' ? en : zh);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
export const coverUrl = (i) => `/shelf/cover-${String((i % COVER_COUNT) + 1).padStart(2, '0')}.jpg`;

/* ---------------- 正文处理（与手机端 book.dart 一致） ---------------- */

export const normalizeText = (s) => s.replace(/^﻿/, '').replace(/\r\n?/g, '\n').trim();

async function bookId(text) {
  const h = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text)));
  return [...h.slice(0, 8)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

/** BOM → UTF-8（严格）→ GB18030（兼容 GBK / GB2312） */
/* ---------------- 只收纯文本：扩展名白名单 + 文件头 + 内容检查 ----------------
 * 文件选择框的 accept 只是建议，用户可以切到「所有文件」；GB18030 解码又从不失败，
 * 所以必须自己判断：可执行文件、压缩包、图片、PDF、Office 文档等一律拒绝。 */
export const TEXT_EXT_RE = /\.(txt|md|markdown)$/i;
const MAGIC = [
  [0x4d, 0x5a],                   // MZ：Windows exe / dll
  [0x7f, 0x45, 0x4c, 0x46],       // ELF
  [0xcf, 0xfa, 0xed, 0xfe], [0xce, 0xfa, 0xed, 0xfe], [0xfe, 0xed, 0xfa, 0xcf], [0xfe, 0xed, 0xfa, 0xce], // Mach-O
  [0xca, 0xfe, 0xba, 0xbe],       // Mach-O 通用二进制 / Java class
  [0x50, 0x4b, 0x03, 0x04],       // zip / docx / apk / jar
  [0x52, 0x61, 0x72, 0x21],       // rar
  [0x37, 0x7a, 0xbc, 0xaf],       // 7z
  [0x1f, 0x8b],                   // gzip
  [0x25, 0x50, 0x44, 0x46],       // %PDF
  [0x89, 0x50, 0x4e, 0x47],       // png
  [0xff, 0xd8, 0xff],             // jpeg
  [0x47, 0x49, 0x46, 0x38],       // gif
  [0xd0, 0xcf, 0x11, 0xe0],       // 旧版 Office / msi
  [0x23, 0x21],                   // #! 脚本
];
/** 字节层面像不像文本：已知二进制文件头、或前 64KB 里有 NUL 字节（UTF-16 有 BOM 的除外）都算二进制 */
export function isBinaryBytes(b) {
  if (MAGIC.some((m) => m.every((v, i) => b[i] === v))) return true;
  const utf16 = (b[0] === 0xff && b[1] === 0xfe) || (b[0] === 0xfe && b[1] === 0xff);
  if (!utf16) for (let i = 0, n = Math.min(b.length, 65536); i < n; i++) if (b[i] === 0) return true;
  return false;
}
/** 解码后的文字像不像正文：控制字符和无法识别的字符（U+FFFD）超过 1% 视为乱码 */
export function looksLikeText(text) {
  const sample = text.length > 200000 ? text.slice(0, 200000) : text;
  if (!sample) return false;
  let bad = 0;
  for (const ch of sample) {
    const c = ch.codePointAt(0);
    if (c === 0xfffd || (c < 32 && c !== 9 && c !== 10 && c !== 13) || (c >= 0x7f && c < 0xa0)) bad++;
  }
  return bad / sample.length < 0.01;
}

export function decodeBytes(buf) {
  const b = new Uint8Array(buf);
  if (b[0] === 0xef && b[1] === 0xbb && b[2] === 0xbf) return new TextDecoder('utf-8').decode(b.subarray(3));
  if (b[0] === 0xff && b[1] === 0xfe) return new TextDecoder('utf-16le').decode(b.subarray(2));
  if (b[0] === 0xfe && b[1] === 0xff) return new TextDecoder('utf-16be').decode(b.subarray(2));
  try { return new TextDecoder('utf-8', { fatal: true }).decode(b); } catch { /* 不是 UTF-8 */ }
  try { return new TextDecoder('gb18030').decode(b); } catch { return new TextDecoder('gbk').decode(b); }
}

const clampTitle = (t) => t.replace(/\s+/g, ' ').trim().slice(0, MAX_TITLE);
const titleFromFile = (n) => clampTitle(n.replace(/\.(txt|md|markdown)$/i, '').replace(/_+/g, ' ').replace(/^[《\s]+|[》\s]+$/g, '')) || L('未命名', 'Untitled');
const coverFor = (title) => [...title].reduce((h, c) => (h * 31 + c.charCodeAt(0)) & 0x7fffffff, 7) % COVER_COUNT;
const countWords = (s) => (s.match(/[㐀-鿿豈-﫿]/g)?.length || 0) + (s.match(/[A-Za-z0-9]+/g)?.length || 0);
export const fmtWords = (n) => (getLang() === 'en'
  ? (n >= 1000 ? `${(n / 1000).toFixed(n >= 100000 ? 0 : 1)}k words` : `${n} words`)
  : (n >= 10000 ? `${(n / 10000).toFixed(n >= 100000 ? 0 : 1)} 万字` : `${n} 字`));

const CHAPTER_RE = /^\s*(第\s*[0-9零〇一二两三四五六七八九十百千万]+\s*[章节回卷集部篇幕话].{0,30}|序章.{0,20}|序言|楔子.{0,20}|引子|尾声.{0,20}|后记|番外.{0,24}|Chapter\s+\d+.{0,30}|CHAPTER\s+\d+.{0,30})$/;

export const stripInline = (s) => s
  .replace(/!\[[^\]]*\]\([^)]*\)/g, '')
  .replace(/\[([^\]]*)\]\([^)]*\)/g, '$1')
  .replace(/(\*\*|__)(.+?)\1/g, '$2')
  .replace(/(\*|_)(.+?)\1/g, '$2')
  .replace(/`([^`]*)`/g, '$1')
  .replace(/^\s*>\s?/, '')
  .trim();

export function splitChapters(text, fmt) {
  const out = [];
  let title = null;
  let buf = [];
  const flush = () => {
    const body = buf.join('\n').trim();
    if (title !== null || body) out.push({ title: title ?? L('开篇', 'Opening'), body });
    buf = [];
  };
  const isHead = fmt === 'md' ? (l) => /^#{1,2}\s+\S/.test(l) : (l) => l.trim().length <= 40 && CHAPTER_RE.test(l);
  for (const l of text.split('\n')) {
    if (isHead(l)) { flush(); title = fmt === 'md' ? stripInline(l.replace(/^#+\s*/, '')) : l.trim(); }
    else buf.push(l);
  }
  flush();
  if (out.length <= 1 && text.length > 9000) {
    const parts = [];
    let b = '';
    for (const p of text.split('\n')) {
      b += p + '\n';
      if (b.length >= 6000) { parts.push({ title: L(`第 ${parts.length + 1} 部分`, `Part ${parts.length + 1}`), body: b.trim() }); b = ''; }
    }
    if (b.trim()) parts.push({ title: L(`第 ${parts.length + 1} 部分`, `Part ${parts.length + 1}`), body: b.trim() });
    return parts;
  }
  return out.length ? out : [{ title: L('正文', 'Text'), body: '' }];
}

function makeIntro(text, fmt) {
  let s = '';
  for (const raw of text.split('\n')) {
    const l = raw.trim();
    if (!l || CHAPTER_RE.test(l) || (fmt === 'md' && l.startsWith('#'))) continue;
    s += fmt === 'md' ? stripInline(l.replace(/^([-*+]|\d+[.)])\s+/, '')) : l;
    if (s.length >= 60) break;
  }
  return s.length > 60 ? s.slice(0, 60) + '…' : s;
}

/** 阅读用的分章：文章整篇一章，标题用文章名 */
export const chaptersFor = (meta, text) => (meta.kind === 'article' ? [{ title: meta.title, body: text }] : splitChapters(text, meta.fmt));

async function buildMeta(text, title, fmt, kind = 'book') {
  const t = clampTitle(title);
  return {
    kind,
    id: await bookId(text), title: t, intro: makeIntro(text, fmt), words: countWords(text),
    ch: kind === 'article' ? 1 : splitChapters(text, fmt).length, cover: coverFor(t), fmt, size: new TextEncoder().encode(text).length,
  };
}

/** 收到的元数据一律当作不可信输入 */
export function sanitizeMeta(o) { return sanitize(o); }
function sanitize(o) {
  if (!o || typeof o !== 'object' || typeof o.id !== 'string' || !ID_RE.test(o.id) || typeof o.title !== 'string' || !o.title.trim()) return null;
  const n = (v, max) => (typeof v === 'number' && isFinite(v) ? Math.max(0, Math.min(max, Math.floor(v))) : 0);
  return {
    id: o.id, title: clampTitle(o.title), intro: typeof o.intro === 'string' ? o.intro.slice(0, 120) : '',
    words: n(o.words, 2 ** 30), ch: n(o.ch, 100000), cover: n(o.cover, COVER_COUNT - 1), fmt: o.fmt === 'md' ? 'md' : 'txt', size: n(o.size, 2 ** 30), kind: o.kind === 'article' ? 'article' : 'book',
  };
}

/* ---------------- gzip / base64 ---------------- */

// 用 fflate 而不是 CompressionStream：macOS 11 的 WebView 没有 CompressionStream
const deflate = async (text) => gzipSync(new TextEncoder().encode(text), { level: 6 });
const inflate = async (bytes) => new TextDecoder().decode(gunzipSync(bytes));
function toB64(bytes) {
  let s = '';
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
  return btoa(s);
}
const fromB64 = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));

/* ---------------- IndexedDB ---------------- */

let dbp = null;
function db() {
  dbp ||= new Promise((res, rej) => {
    const r = indexedDB.open('shelf', 1);
    r.onupgradeneeded = () => { r.result.createObjectStore('texts'); r.result.createObjectStore('kv'); };
    r.onsuccess = () => res(r.result);
    r.onerror = () => rej(r.error);
  });
  return dbp;
}
async function idb(store, mode, fn) {
  const d = await db();
  return new Promise((res, rej) => {
    const tx = d.transaction(store, mode);
    const req = fn(tx.objectStore(store));
    tx.oncomplete = () => res(req?.result);
    tx.onerror = () => rej(tx.error);
  });
}
const getKV = (k) => idb('kv', 'readonly', (s) => s.get(k));
const setKV = (k, v) => idb('kv', 'readwrite', (s) => s.put(v, k));
const getText = (id) => idb('texts', 'readonly', (s) => s.get(id));
const setText = (id, t) => idb('texts', 'readwrite', (s) => s.put(t, id));
const delText = (id) => idb('texts', 'readwrite', (s) => s.delete(id));

/* ================================================================
 *  书摊
 * ================================================================ */

/**
 * @param {{ send: (obj: object, to?: string) => boolean, members: () => Map<string, any>, entered: () => boolean,
 *           esc: (s: string) => string, toast: (s: string) => void, beforePick: () => void, onChange: () => void }} o
 */
export function createShelf(o) {
  const mine = [];
  const saved = []; // {meta, owner, at, revoked}
  const revoked = []; // 我收回过的书 ID：之后对方上线时补发收回通知
  const peers = new Map(); // cid → [meta]
  const transfers = new Map(); // 书 ID → {rid, meta, parts, got, resolve, reject, timer, onProgress}
  const queue = [];
  let serving = false;

  // 多圈子时同一个 IndexedDB 被多个圈子窗口共用：切到哪个圈子，就在那里重新读一遍
  const load = async () => {
    mine.length = 0; saved.length = 0; revoked.length = 0;
    try {
      for (const m of (await getKV('mine')) || []) { const s = sanitize(m); if (s) mine.push(s); }
      for (const x of (await getKV('saved')) || []) { const s = sanitize(x?.meta); if (s) saved.push({ meta: s, owner: String(x.owner || ''), at: x.at || 0, revoked: x.revoked === true }); }
      for (const id of (await getKV('revoked')) || []) if (typeof id === 'string') revoked.push(id);
    } catch { /* IndexedDB 不可用时只在内存里 */ }
    o.onChange();
  };
  const ready = load();
  const persist = () => Promise.all([setKV('mine', mine), setKV('saved', saved), setKV('revoked', revoked)]).catch(() => {});

  const catalog = () => mine.map((m) => ({ ...m }));
  const broadcast = () => { if (o.entered()) o.send({ t: 'shelf', books: catalog() }); };

  function peerShelves() {
    if (!o.entered()) return [];
    const out = [];
    for (const [cid, books] of peers) {
      const p = o.members().get(cid);
      if (p?.online && p.conn && books.length) out.push({ member: p, books });
    }
    return out.sort((a, b) => a.member.seq - b.member.seq);
  }

  const hasLocal = (id) => mine.some((m) => m.id === id) || saved.some((s) => s.meta.id === id && !s.revoked);

  /* ---------- 挂载 ---------- */

  async function mountFiles(files, { article = false } = {}) {
    let added = 0, skipped = 0, big = 0, long = 0, notText = 0;
    for (const f of files) {
      if (mine.length >= MAX_BOOKS) { skipped++; continue; }
      if (f.bad || !TEXT_EXT_RE.test(f.name)) { notText++; continue; }
      if (f.size > MAX_FILE) { big++; continue; }
      let bytes;
      try { bytes = new Uint8Array(await f.arrayBuffer()); } catch (e) { String(e).includes('tooLarge') ? big++ : skipped++; continue; }
      if (isBinaryBytes(bytes)) { notText++; continue; }
      const text = normalizeText(decodeBytes(bytes));
      if (!text) { skipped++; continue; }
      if (!looksLikeText(text)) { notText++; continue; }
      if (article && (text.length > MAX_ARTICLE_CHARS || new TextEncoder().encode(text).length > MAX_ARTICLE_BYTES)) { long++; continue; }
      const fmt = /\.(md|markdown)$/i.test(f.name) ? 'md' : 'txt';
      const meta = await buildMeta(text, titleFromFile(f.name), fmt, article ? 'article' : 'book');
      if (mine.some((m) => m.id === meta.id)) { skipped++; continue; }
      await setText(meta.id, text).catch(() => {});
      const r = revoked.indexOf(meta.id);
      if (r >= 0) revoked.splice(r, 1);
      mine.push(meta);
      added++;
    }
    await persist();
    broadcast();
    o.onChange();
    const parts = [
      added && (article ? L(`已发布 ${added} 篇文章`, `${added} article(s) published`) : L(`已挂上 ${added} 本`, `${added} added`)),
      long && L(`${long} 篇超过 3 万字，可以挂成书籍`, `${long} over 30k chars — share as a book instead`),
      skipped && L(`${skipped} 本重复或为空`, `${skipped} duplicate or empty`),
      big && L(`${big} 本超过 20MB`, `${big} over 20MB`),
      notText && L(`${notText} 个不是 txt / md 纯文本，已忽略`, `${notText} not plain txt / md — ignored`),
    ].filter(Boolean);
    if (parts.length) o.toast(parts.join(L('，', ', ')));
  }

  async function unmount(id) {
    const i = mine.findIndex((m) => m.id === id);
    if (i < 0) return;
    mine.splice(i, 1);
    // 下架 = 收回：借过的人本机正文会被删除
    if (!revoked.includes(id)) revoked.push(id);
    if (revoked.length > 200) revoked.shift();
    if (o.entered()) o.send({ t: 'brevoke', books: [id] });
    if (!saved.some((s) => s.meta.id === id)) await delText(id).catch(() => {});
    await persist(); broadcast(); o.onChange();
  }

  async function edit(id, { title, cover }) {
    const m = mine.find((x) => x.id === id);
    if (!m) return;
    if (title && title.trim()) m.title = clampTitle(title);
    if (cover !== undefined) m.cover = ((cover % COVER_COUNT) + COVER_COUNT) % COVER_COUNT;
    await persist(); broadcast(); o.onChange();
  }

  async function removeSaved(id) {
    const i = saved.findIndex((s) => s.meta.id === id);
    if (i < 0) return;
    saved.splice(i, 1);
    if (!mine.some((m) => m.id === id)) await delText(id).catch(() => {});
    await persist(); o.onChange();
  }

  /* ---------- 借阅 ---------- */

  async function fetchBook(member, meta, onProgress) {
    const local = await getText(meta.id).catch(() => null);
    if (local) return local;
    if (transfers.has(meta.id)) { transfers.get(meta.id).onProgress = onProgress; return transfers.get(meta.id).promise; }
    if (!member?.online || !member.conn) throw new Error(L('对方已离线', 'Owner is offline'));
    const t = { rid: randomId(), meta, owner: member.cid, parts: [], got: 0, onProgress };
    t.promise = new Promise((res, rej) => { t.resolve = res; t.reject = rej; });
    transfers.set(meta.id, t);
    arm(t);
    if (!o.send({ t: 'bget', book: meta.id, rid: t.rid }, member.conn)) fail(t, L('连接已断开', 'Disconnected'));
    try {
      const text = await t.promise;
      const i = saved.findIndex((s) => s.meta.id === meta.id);
      if (i >= 0) saved.splice(i, 1);
      saved.unshift({ meta, owner: member.name, at: Date.now() });
      await setText(meta.id, text).catch(() => {});
      await persist();
      return text;
    } finally {
      clearTimeout(t.timer);
      transfers.delete(meta.id);
      o.onChange();
    }
  }
  const arm = (t) => { clearTimeout(t.timer); t.timer = setTimeout(() => fail(t, L('传输超时，对方可能网络不佳', 'Transfer timed out')), STALL); };
  const fail = (t, why) => { clearTimeout(t.timer); t.reject(new Error(why)); };

  async function finish(t) {
    clearTimeout(t.timer);
    try {
      const text = await inflate(fromB64(t.parts.join('')));
      if ((await bookId(text)) !== t.meta.id) throw new Error('hash');
      if (!looksLikeText(text)) throw new Error('binary'); // 对方改过的客户端也不能塞二进制进来
      t.resolve(text);
    } catch {
      fail(t, L('正文校验失败，请重试', 'Verification failed, please retry'));
    }
  }

  async function pump() {
    if (serving) return;
    serving = true;
    try {
      while (queue.length && o.entered()) {
        const q = queue.shift();
        const text = await getText(q.book).catch(() => null);
        if (!text) { o.send({ t: 'bnak', book: q.book, rid: q.rid }, q.to); continue; }
        const b64 = toB64(await deflate(text));
        const n = Math.max(1, Math.ceil(b64.length / PIECE));
        for (let i = 0; i < n; i++) {
          if (!o.entered() || ![...o.members().values()].some((p) => p.conn === q.to && p.online)) break;
          o.send({ t: 'bpart', book: q.book, rid: q.rid, i, n, d: b64.slice(i * PIECE, (i + 1) * PIECE) }, q.to);
          await sleep(PACE);
        }
      }
    } finally {
      serving = false;
    }
  }

  /* ---------- 协议入口（main.js 调用） ---------- */

  function onMessage(p, conn, m) {
    switch (m.t) {
      case 'shelf':
        peers.set(p.cid, Array.isArray(m.books) ? m.books.slice(0, MAX_BOOKS).map(sanitize).filter(Boolean) : []);
        o.onChange();
        break;
      case 'bget': {
        if (typeof m.book !== 'string' || typeof m.rid !== 'string' || m.rid.length > 32) return;
        if (!mine.some((b) => b.id === m.book) || queue.length > 20) { o.send({ t: 'bnak', book: m.book, rid: m.rid }, conn); return; }
        const i = queue.findIndex((q) => q.to === conn && q.book === m.book);
        if (i >= 0) queue.splice(i, 1);
        queue.push({ to: conn, rid: m.rid, book: m.book });
        pump();
        break;
      }
      case 'bpart': {
        const t = transfers.get(m.book);
        if (!t || m.rid !== t.rid) return;
        const { i, n, d } = m;
        if (!Number.isInteger(i) || !Number.isInteger(n) || typeof d !== 'string' || n <= 0 || n > 400 || i < 0 || i >= n) return;
        if (!t.parts.length) t.parts = new Array(n).fill(null);
        if (t.parts.length !== n || t.parts[i] !== null) return;
        t.parts[i] = d;
        t.got++;
        arm(t);
        t.onProgress?.(t.got / n);
        if (t.got === n) finish(t);
        break;
      }
      case 'brevoke': {
        // 只认借书时记下的书主昵称，别人不能删我的副本
        if (!Array.isArray(m.books)) return;
        const ids = new Set(m.books.slice(0, 200));
        let hit = false;
        for (const s of saved) {
          if (!ids.has(s.meta.id) || s.revoked || s.owner !== p.name) continue;
          s.revoked = true;
          hit = true;
          if (!mine.some((x) => x.id === s.meta.id)) delText(s.meta.id).catch(() => {});
        }
        if (hit) { persist(); o.onChange(); }
        break;
      }
      case 'bnak': {
        const t = transfers.get(m.book);
        if (t && m.rid === t.rid) fail(t, L('对方已下架这本书', 'The owner removed this book'));
        break;
      }
    }
  }

  /** 有人下线：他的书从列表消失，进行中的下载立即失败 */
  function onPeerGone(p) {
    for (const t of transfers.values()) if (t.owner === p.cid) fail(t, L('对方已离线', 'Owner went offline'));
    o.onChange();
  }

  function onLeave() {
    peers.clear();
    queue.length = 0;
    for (const t of transfers.values()) fail(t, L('已退出', 'Left the room'));
    o.onChange();
  }

  return {
    ready, reload: load, mine, saved, peerShelves, hasLocal, mountFiles, unmount, edit, removeSaved, fetchBook, getText,
    onMessage, onPeerGone, onLeave,
    onJoined: () => { broadcast(); if (revoked.length) o.send({ t: 'brevoke', books: revoked }); },
    onHello: (conn) => {
      if (mine.length) o.send({ t: 'shelf', books: catalog() }, conn);
      if (revoked.length) o.send({ t: 'brevoke', books: revoked }, conn);
    },
    count: () => peerShelves().reduce((n, s) => n + s.books.length, 0),
  };
}
