// 圈子共享的大模型服务（兼容 OpenAI 接口）+ 本机的真实对话记录。只有桌面端有，手机端收到这类消息直接忽略。
//
// 共享配置走现有的加密中继，服务器只看到密文，不需要任何服务端改动：
//   llm {cfg, ver, by}   有人改了配置时广播；新人进来时，在线的人定向发给他
// 版本号大的生效（同版本按成员 ID 决出），收到比自己旧的就把自己的回给对方，最后全圈收敛到同一份。
// 圈子里任何人都可以改；清除配置也是一个版本（base 为空）。
//
// 对话记录只存在自己电脑上（本机密钥加密），所以每个人的历史都不一样。
import { sha256 } from '@noble/hashes/sha2.js';
import { bytesToHex } from '@noble/hashes/utils.js';
import { randomId } from './crypto.js';
import { getLang } from './i18n.js';

const CID_RE = /^[a-f0-9]{16}$/;
const MAX_MODELS = 300;
const MAX_CONVS = 200;
const CTX_CHARS = 60000; // 发给模型的历史上限（字符）
const MAX_INPUT = 20000;

const str = (v, n) => (typeof v === 'string' ? v.trim().slice(0, n) : '');

/** 收到的配置先清洗一遍；不合法返回 null */
export function sanitizeCfg(c) {
  if (!c || typeof c !== 'object') return null;
  const base = str(c.base, 300).replace(/\/+$/, '');
  if (base && !/^https?:\/\/[^\s"\\]+$/.test(base)) return null;
  const key = str(c.key, 500);
  if (/["\\\s]/.test(key)) return null;
  const models = Array.isArray(c.models)
    ? [...new Set(c.models.map((m) => str(m, 120)).filter(Boolean))].slice(0, MAX_MODELS)
    : [];
  const pick = (m) => { const v = str(m, 120); return models.includes(v) ? v : ''; };
  return { base, key, models, def: pick(c.def) || models[0] || '', title: pick(c.title) };
}

/** 界面上只露出 key 的头尾 */
export function keyHint(key) {
  if (!key) return '';
  return key.length > 12 ? `${key.slice(0, 3)}…${key.slice(-4)}` : '••••';
}

const newer = (a, b) => a.ver !== b.ver ? a.ver > b.ver : a.by > b.by;

/**
 * @param {{ send: (obj: object, to?: string) => boolean, native: object, myCid: () => string,
 *           nameOf: (cid: string) => string, onChange: (why: string, extra?: object) => void }} o
 */
export function createLlm(o) {
  const { native } = o;
  let scope = '';      // 本机存储名：哈希(口令指纹 + 我的成员 ID)，看文件名看不出是哪个圈子
  let shared = null;   // { cfg, ver, by, byName, at }
  let convs = [];      // [{ id, title, model, at, msgs: [{ r: 'u'|'a', t, think?, err?, at }] }]
  let loaded = false;
  const busy = new Map(); // 对话 ID → 请求 ID
  let saveTimer = null;

  /* ---------------- 本地存储 ---------------- */
  async function load(fingerprint, cid) {
    const s = bytesToHex(sha256(new TextEncoder().encode(`llm\n${fingerprint}\n${cid}`))).slice(0, 32);
    if (s === scope && loaded) return;
    reset();
    scope = s;
    const [c, h] = await Promise.all([native.storeGet(`cfg-${scope}`), native.storeGet(`chat-${scope}`)]);
    if (s !== scope) return;
    try {
      const v = c && JSON.parse(c);
      const cfg = v && sanitizeCfg(v.cfg);
      if (cfg && typeof v.ver === 'number' && typeof v.by === 'string') shared = { cfg, ver: v.ver, by: v.by, byName: str(v.byName, 40), at: v.at || v.ver };
    } catch { /* 损坏就当没有 */ }
    try {
      const v = h && JSON.parse(h);
      if (Array.isArray(v)) convs = v.filter((x) => x && typeof x.id === 'string' && Array.isArray(x.msgs)).slice(0, MAX_CONVS);
    } catch { /* ignore */ }
    for (const c of convs) for (const m of c.msgs) if (m.r === 'a' && m.pending) { delete m.pending; m.err ||= 'interrupted'; }
    loaded = true;
    o.onChange('load');
  }

  function saveCfg() {
    if (!scope) return;
    if (shared) native.storeSet(`cfg-${scope}`, JSON.stringify(shared)).catch(() => {});
    else native.storeDelete(`cfg-${scope}`);
  }

  function saveConvs(now = false) {
    clearTimeout(saveTimer);
    if (!scope) return;
    const run = () => native.storeSet(`chat-${scope}`, JSON.stringify(convs)).catch(() => {});
    if (now) run(); else saveTimer = setTimeout(run, 600);
  }

  function reset() {
    for (const [, rid] of busy) native.llmCancel(rid);
    busy.clear();
    if (saveTimer) { clearTimeout(saveTimer); saveConvs(true); }
    scope = ''; shared = null; convs = []; loaded = false;
  }

  /* ---------------- 共享配置 ---------------- */
  const wire = () => ({ t: 'llm', cfg: shared.cfg, ver: shared.ver, by: shared.by, byName: shared.byName });

  /** 我改了配置（cfg 为 null = 清除）：版本号比现有的大，然后广播 */
  function setConfig(cfg, myName) {
    const clean = cfg ? sanitizeCfg(cfg) : { base: '', key: '', models: [], def: '', title: '' };
    if (!clean) return false;
    const ver = Math.max(Date.now(), (shared?.ver || 0) + 1);
    shared = { cfg: clean, ver, by: o.myCid(), byName: myName, at: Date.now() };
    saveCfg();
    o.send(wire());
    o.onChange('cfg');
    return true;
  }

  function onMessage(p, from, m) {
    const cfg = sanitizeCfg(m.cfg);
    if (!cfg || typeof m.ver !== 'number' || !Number.isFinite(m.ver) || typeof m.by !== 'string' || !CID_RE.test(m.by)) return;
    if (m.ver > Date.now() + 24 * 3600e3) return; // 时间离谱的版本不收，免得一次误操作永远压住后面的修改
    const theirs = { cfg, ver: m.ver, by: m.by };
    if (!shared || newer(theirs, shared)) {
      const by = m.by === p.cid ? p.name : (o.nameOf(m.by) || m.byName);
      shared = { ...theirs, byName: str(by, 40), at: Date.now() };
      saveCfg();
      o.onChange('cfg', { from: p, cleared: !cfg.base });
    } else if (newer(shared, theirs)) {
      o.send(wire(), from); // 对方的旧了：把我的这份给他
    }
  }

  const onHello = (from) => { if (shared) o.send(wire(), from); };
  const onJoined = () => { if (shared) o.send(wire()); };

  /* ---------------- 对话 ---------------- */
  const conv = (id) => convs.find((c) => c.id === id) || null;
  const configured = () => !!(shared?.cfg.base && shared.cfg.models.length);

  function touch(c) {
    c.at = Date.now();
    convs.sort((a, b) => b.at - a.at);
  }

  function contextOf(c) {
    const out = [];
    let n = 0;
    for (let i = c.msgs.length - 1; i >= 0; i--) {
      const m = c.msgs[i];
      if (m.pending || (m.r === 'a' && (m.err || !m.t))) continue;
      if (n + m.t.length > CTX_CHARS && out.length) break;
      n += m.t.length;
      out.unshift({ role: m.r === 'u' ? 'user' : 'assistant', content: m.t });
    }
    // 去掉开头孤立的 assistant，保证以 user 开头
    while (out.length && out[0].role !== 'user') out.shift();
    return out;
  }

  /** 发送一条：id 为空就新建对话；返回对话 ID */
  function send(id, text, model) {
    if (!configured()) return null;
    text = String(text).slice(0, MAX_INPUT);
    let c = id && conv(id);
    if (!c) {
      c = { id: randomId(), title: '', model: '', at: Date.now(), msgs: [] };
      convs.unshift(c);
      if (convs.length > MAX_CONVS) convs.length = MAX_CONVS;
    }
    if (busy.has(c.id)) return c.id;
    const cfg = shared.cfg;
    c.model = cfg.models.includes(model) ? model : (cfg.models.includes(c.model) ? c.model : cfg.def);
    c.msgs.push({ r: 'u', t: text, at: Date.now() });
    const a = { r: 'a', t: '', at: Date.now(), model: c.model, pending: true };
    c.msgs.push(a);
    touch(c);
    saveConvs();
    o.onChange('convs');
    run(c, a, cfg);
    return c.id;
  }

  /** 最后一条回复出错 / 被打断时重新生成 */
  function retry(id) {
    const c = conv(id);
    if (!c || busy.has(id) || !configured()) return;
    const last = c.msgs[c.msgs.length - 1];
    if (last?.r === 'a') c.msgs.pop();
    if (c.msgs[c.msgs.length - 1]?.r !== 'u') return;
    const cfg = shared.cfg;
    if (!cfg.models.includes(c.model)) c.model = cfg.def;
    const a = { r: 'a', t: '', at: Date.now(), model: c.model, pending: true };
    c.msgs.push(a);
    touch(c);
    o.onChange('convs');
    run(c, a, cfg);
  }

  async function run(c, a, cfg) {
    const rid = randomId();
    busy.set(c.id, rid);
    const body = { model: c.model, messages: contextOf(c) };
    let last = 0;
    try {
      await native.llmChat(rid, cfg.base, cfg.key, body, (ev) => {
        if (ev.k === 'd') a.t += ev.t;
        else if (ev.k === 'r') a.think = (a.think || '') + ev.t;
        const now = performance.now();
        if (now - last > 50) { last = now; o.onChange('stream', { id: c.id, msg: a }); }
      });
    } catch (e) {
      a.err = e === 'cancelled' ? (a.t ? '' : 'stopped') : String(e || 'error').slice(0, 300);
      if (e === 'cancelled') a.stopped = true;
    } finally {
      delete a.pending;
      busy.delete(c.id);
      c.at = Date.now();
      saveConvs();
      o.onChange('stream', { id: c.id, msg: a, done: true });
      o.onChange('convs');
    }
    if (!c.title && !a.err && a.t && conv(c.id)) makeTitle(c);
  }

  function stop(id) {
    const rid = busy.get(id);
    if (rid) native.llmCancel(rid);
  }

  async function makeTitle(c) {
    const cfg = shared?.cfg;
    const firstU = c.msgs.find((m) => m.r === 'u')?.t || '';
    const fallback = firstU.replace(/\s+/g, ' ').trim().slice(0, 18);
    if (!cfg) return;
    const model = cfg.title || c.model;
    const firstA = c.msgs.find((m) => m.r === 'a' && m.t)?.t || '';
    const en = getLang() === 'en';
    const sys = en
      ? 'Summarize the topic of the conversation below as a short title (at most 6 words). Output only the title, no quotes or punctuation.'
      : '用不超过 12 个字概括下面这段对话的主题，作为对话标题。只输出标题本身，不要引号、不要句号。';
    const rid = randomId();
    let out = '';
    try {
      await native.llmChat(rid, cfg.base, cfg.key, {
        model,
        messages: [
          { role: 'system', content: sys },
          { role: 'user', content: `${firstU.slice(0, 2000)}\n\n---\n\n${firstA.slice(0, 1500)}` },
        ],
        max_tokens: 60,
      }, (ev) => { if (ev.k === 'd') out += ev.t; });
    } catch { /* 用兜底标题 */ }
    const title = out.replace(/<think>[\s\S]*?<\/think>/g, '').split('\n').map((s) => s.trim()).find(Boolean)
      ?.replace(/^(标题|Title)\s*[:：]\s*/i, '').replace(/^["'“”‘’《「#*\s]+|["'“”‘’》」。.*\s]+$/g, '').slice(0, 40);
    const cur = conv(c.id);
    if (!cur || cur.title) return;
    cur.title = title || fallback;
    saveConvs();
    o.onChange('convs');
  }

  function rename(id, title) {
    const c = conv(id);
    if (!c) return;
    c.title = str(title, 60);
    saveConvs();
    o.onChange('convs');
  }

  function remove(id) {
    stop(id);
    convs = convs.filter((c) => c.id !== id);
    saveConvs();
    o.onChange('convs');
  }

  function setModel(id, model) {
    const c = conv(id);
    if (!c || !shared?.cfg.models.includes(model)) return;
    c.model = model;
    saveConvs();
  }

  return {
    load, reset, setConfig, onMessage, onHello, onJoined,
    send, retry, stop, rename, remove, setModel, conv,
    get loaded() { return loaded; },
    get shared() { return shared; },
    get cfg() { return shared?.cfg.base ? shared.cfg : null; },
    get convs() { return convs; },
    configured,
    busy: (id) => busy.has(id),
  };
}
