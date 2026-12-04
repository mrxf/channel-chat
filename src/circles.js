// 桌面端账号 + 多圈子外壳（界面上伪装成「项目」）
//
// - 顶层窗口只做账号、圈子列表和切换；每个圈子是一个同源 iframe（index.html?frame=<id>），里面跑完整的聊天逻辑，
//   各自一条 WebSocket、各自的状态和计时器，互不干扰。切换圈子只是换一个可见的 iframe，后台圈子照常收消息。
// - 原生能力（角标、媒体保险箱、偏好、通知……）iframe 都通过 window.__circleHost 借顶层的实现，这里按圈子汇总。
// - 每个圈子里的成员 ID = HKDF(账号密钥, 'cid:' + 房间 ID)，同账号同圈子身份稳定，跨圈子不可关联（与手机端一致）。
// - 圈子号是秘密：只在勾选「保持登录」时，和派生后的账号密钥一起用本机硬件密钥加密保存（native.setSecret），服务器上没有任何记录。
import { bytesToHex, hexToBytes } from '@noble/hashes/utils.js';
import { userIdOf, circleCid, shortTag, newCircleCode, normalizeCircleCode, isCircleCode } from './identity.js';
import { t } from './i18n.js';

export const MAX_CIRCLES = 12;
const COLORS = ['#d97757', '#5b8def', '#3fa37a', '#b06cd8', '#c9962a', '#e05d8c', '#2fa7b8', '#7d8a5a'];
const hashNum = (s) => [...s].reduce((a, c) => (a * 31 + c.charCodeAt(0)) >>> 0, 7);
const clean = (s, n = 24) => (typeof s === 'string' ? s.trim().slice(0, n) : '');

/**
 * @param {{ base: object, prefs: object, savePrefs: () => void, esc: (s: string) => string, toast: (s: string) => void,
 *           copyText: (s: string) => Promise<boolean>, onShow: () => void }} o
 */
export function createCircleShell(o) {
  const { base, prefs, esc } = o;
  let account = null; // { server, wsUrl, username, key: Uint8Array, uid }
  let vault = { v: 1, current: null, lists: {} }; // 本机加密保存的内容
  const circles = []; // { id, code, name, nick, at, frame, unread, status, boss, phase }
  let active = null;
  let seq = 0;
  const media = new Map(); // 圈子 id → Set(close)

  /* ---------------- DOM ---------------- */
  const root = document.createElement('div');
  root.id = 'shell';
  root.className = 'shell';
  root.hidden = true;
  root.innerHTML = `
    <div class="stage" id="stage">
      <div class="stage-drag" data-tauri-drag-region></div>
      <div class="stage-empty" id="stage-empty">
        <div class="brand-mark lg"></div>
        <h2 data-k="cir.emptyTitle"></h2>
        <p class="muted" data-k="cir.emptySub"></p>
        <div class="stage-acts">
          <button type="button" class="primary" id="empty-create" data-k="cir.create"></button>
          <button type="button" class="ghost-btn" id="empty-join" data-k="cir.join"></button>
        </div>
        <button type="button" class="stage-acc" id="empty-acc"></button>
      </div>
    </div>
    <div class="cmodal" id="cmodal" hidden><div class="cmodal-card" id="cmodal-card"></div></div>`;
  document.body.appendChild(root);
  const $ = (s) => root.querySelector(s);
  const modal = $('#cmodal');
  const card = $('#cmodal-card');

  function applyTexts() {
    root.querySelectorAll('[data-k]').forEach((el) => (el.textContent = t(el.dataset.k)));
    if (account) $('#empty-acc').textContent = `${account.username} · ID ${account.uid} · ${t('cir.account')}`;
  }

  /* ---------------- 持久化 ---------------- */
  const listKey = () => `${account.uid}@${account.server}`;
  const remember = () => base.canRemember && prefs.rememberKey;

  function persist() {
    if (!account) return;
    vault.lists[listKey()] = circles.map((c) => ({ code: c.code, name: c.name, nick: c.nick, at: c.at }));
    vault.current = { server: account.server, wsUrl: account.wsUrl, username: account.username, key: bytesToHex(account.key) };
    if (remember()) base.setSecret(JSON.stringify(vault));
  }

  /** 读本机保存的内容：返回已登录的账号；旧版保存的是裸口令，原样返回给调用方用作迁移 */
  async function loadVault() {
    if (!base.canRemember) return { account: null, legacy: null };
    const raw = await base.getSecret();
    if (!raw) return { account: null, legacy: null };
    let v = null;
    try { v = JSON.parse(raw); } catch { /* 旧版：口令字符串 */ }
    if (!v || v.v !== 1 || typeof v.lists !== 'object') return { account: null, legacy: typeof raw === 'string' ? raw : null };
    vault = { v: 1, current: v.current || null, lists: v.lists || {} };
    const c = vault.current;
    if (!c || typeof c.key !== 'string' || !/^[0-9a-f]{64}$/.test(c.key)) return { account: null, legacy: null };
    return { account: { server: String(c.server || ''), wsUrl: String(c.wsUrl || ''), username: String(c.username || ''), key: hexToBytes(c.key) }, legacy: null };
  }

  /* ---------------- 登录 / 退出 ---------------- */
  function start(acc, { legacyKey = null } = {}) {
    account = { ...acc, uid: userIdOf(acc.key) };
    for (const c of vault.lists[listKey()] || []) {
      if (typeof c?.code === 'string' && c.code && circles.length < MAX_CIRCLES) {
        addCircle({ code: c.code, name: clean(c.name), nick: clean(c.nick) || 'me', at: c.at || Date.now() }, false);
      }
    }
    // 从旧版迁移：之前记住的会话口令直接变成一个项目
    if (legacyKey && !circles.some((c) => c.code === legacyKey) && circles.length < MAX_CIRCLES) {
      addCircle({ code: legacyKey, name: '', nick: clean(prefs.name) || account.username, at: Date.now() }, false);
    }
    persist();
    applyTexts();
    root.hidden = false;
    o.onShow();
    select(circles[0] || null);
    render();
  }

  async function signOut() {
    if (!(await ask(t('cir.signOutConfirm'), t('cir.signOut')))) return;
    vault.current = null;
    if (remember()) base.setSecret(JSON.stringify(vault));
    else base.deleteSecret();
    for (const c of circles) { try { c.frame.contentWindow.__circleCmd?.({ type: 'leave' }); } catch { /* ignore */ } }
    base.setUnread(0);
    base.mediaClear();
    location.reload(); // 最干净：所有 iframe、连接、计时器一起销毁
  }

  /* ---------------- 圈子 ---------------- */
  function addCircle({ code, name, nick, at }, focus = true) {
    const c = { id: `c${++seq}`, code, name, nick, at, unread: 0, status: 'wait', boss: false, phase: 'idle', frame: null };
    const f = document.createElement('iframe');
    f.className = 'cframe';
    f.hidden = true;
    f.setAttribute('allow', 'camera; microphone; autoplay; clipboard-read; clipboard-write');
    c.frame = f;
    circles.push(c);
    f.src = `${location.pathname}?frame=${c.id}`;
    $('#stage').appendChild(f);
    if (focus) { select(c); persist(); }
    render();
    return c;
  }

  function removeCircle(c) {
    try { c.frame.contentWindow.__circleCmd?.({ type: 'leave' }); } catch { /* ignore */ }
    for (const close of media.get(c.id) || []) close();
    media.delete(c.id);
    c.frame.remove();
    circles.splice(circles.indexOf(c), 1);
    if (active === c) select(circles[0] || null);
    syncUnread();
    persist();
    render();
  }

  function select(c) {
    const prev = active;
    active = c;
    for (const x of circles) x.frame.hidden = x !== c;
    $('#stage-empty').hidden = !!c;
    $('.stage-drag').hidden = !!c; // 没有项目时才需要：有项目时拖动由 iframe 的标题栏转发
    if (prev && prev !== c) cmd(prev, { type: 'focus', on: false });
    if (c) {
      cmd(c, { type: 'focus', on: true });
      requestAnimationFrame(() => { try { c.frame.contentWindow.focus(); } catch { /* ignore */ } });
    }
    render();
  }

  function cmd(c, m) {
    try { c.frame.contentWindow.__circleCmd?.(m); } catch { /* 还没加载完：加载后会主动拉取 */ }
  }

  const displayName = (c) => c.name || (isCircleCode(c.code) ? `${t('cir.unnamed')} ${c.code.slice(0, 4)}` : t('cir.unnamed'));

  /** 项目列表画在每个 iframe 侧栏的「Agent 空间」里：这里只负责把列表推给所有 iframe */
  function listData() {
    return circles.map((c) => ({
      id: c.id, name: displayName(c), color: COLORS[hashNum(c.code) % COLORS.length],
      unread: c.unread, online: c.status === 'on', call: c.phase !== 'idle', active: c === active,
    }));
  }
  function render() {
    const list = listData();
    for (const c of circles) cmd(c, { type: 'list', list, max: circles.length >= MAX_CIRCLES });
  }

  function syncUnread() {
    base.setUnread(circles.reduce((n, c) => n + c.unread, 0));
  }

  $('#empty-create').onclick = () => openAdd('create');
  $('#empty-join').onclick = () => openAdd('join');
  $('#empty-acc').onclick = openAccount;

  // 整个窗口失焦（不是在外壳和 iframe 之间切焦点）时，按设置自动切到伪装页
  window.addEventListener('blur', () => {
    setTimeout(() => {
      if (!account || document.hasFocus() || !prefs.blurHide || !active) return;
      cmd(active, { type: 'boss', on: true });
    }, 0);
  });

  /* ---------------- 弹窗 ---------------- */
  function show(html, bind) {
    if (onClose) { const f = onClose; onClose = null; f(); } // 上一个确认框没回答就被替换：当作取消
    card.innerHTML = html;
    modal.hidden = false;
    bind?.();
    card.querySelector('input')?.focus();
  }
  let onClose = null;
  const close = () => { modal.hidden = true; card.innerHTML = ''; const f = onClose; onClose = null; f?.(); };

  /** Tauri 的 WebView 里 window.confirm 不可用（直接返回 false），所以自己画确认框 */
  function ask(msg, okLabel) {
    return new Promise((resolve) => {
      show(`
        <div class="cm-head"><b>${esc(t('cir.confirmTitle'))}</b><button type="button" class="icon ghost cm-x">×</button></div>
        <p class="cm-msg">${esc(msg)}</p>
        <div class="cm-row"><button type="button" class="ghost-btn cm-no">${esc(t('cir.cancel'))}</button><button type="button" class="ghost-btn danger cm-yes">${esc(okLabel)}</button></div>`, () => {
        onClose = () => resolve(false);
        card.querySelector('.cm-x').onclick = close;
        card.querySelector('.cm-no').onclick = close;
        const yes = card.querySelector('.cm-yes');
        yes.onclick = () => { onClose = () => resolve(true); close(); };
        yes.focus();
      });
    });
  }
  modal.addEventListener('mousedown', (e) => { if (e.target === modal) close(); });
  document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && !modal.hidden) close(); });
  const err = (msg) => { const el = card.querySelector('.form-error'); if (el) { el.textContent = msg; el.hidden = !msg; } };

  function openAdd(tab) {
    const nickVal = esc(clean(prefs.name));
    show(`
      <div class="cm-head"><div class="seg cm-seg"><button type="button" data-tab="create">${esc(t('cir.create'))}</button><button type="button" data-tab="join">${esc(t('cir.join'))}</button></div>
        <button type="button" class="icon ghost cm-x">×</button></div>
      <form class="cm-form" autocomplete="off" novalidate>
        <label class="cm-only-join"><span>${esc(t('cir.codeLabel'))}</span><input name="code" spellcheck="false" placeholder="XXXX-XXXX-XXXX-XXXX" /></label>
        <label class="cm-only-create"><span>${esc(t('cir.nameLabel'))}</span><input name="name" maxlength="24" spellcheck="false" placeholder="${esc(t('cir.namePh'))}" /></label>
        <label><span>${esc(t('cir.nickLabel'))}</span><input name="nick" maxlength="24" spellcheck="false" value="${nickVal}" placeholder="${esc(t('cir.nickPh'))}" /></label>
        <p class="cm-note">${esc(t('cir.nickNote'))}</p>
        <button type="submit" class="primary"></button>
        <p class="form-error" hidden></p>
      </form>`, () => {
      const form = card.querySelector('form');
      const setTab = (tb) => {
        tab = tb;
        card.querySelectorAll('.cm-seg button').forEach((b) => b.classList.toggle('on', b.dataset.tab === tb));
        card.querySelectorAll('.cm-only-join').forEach((el) => (el.hidden = tb !== 'join'));
        card.querySelectorAll('.cm-only-create').forEach((el) => (el.hidden = tb !== 'create'));
        form.querySelector('button[type=submit]').textContent = t(tb === 'join' ? 'cir.joinBtn' : 'cir.createBtn');
        err('');
        (tb === 'join' ? form.code : form.name).focus();
      };
      card.querySelectorAll('.cm-seg button').forEach((b) => (b.onclick = () => setTab(b.dataset.tab)));
      card.querySelector('.cm-x').onclick = close;
      setTab(tab);
      form.onsubmit = (e) => {
        e.preventDefault();
        const nick = clean(form.nick.value);
        if (!nick) return err(t('cir.errNick'));
        if (circles.length >= MAX_CIRCLES) return err(t('cir.errMax', { n: MAX_CIRCLES }));
        prefs.name = nick; o.savePrefs();
        if (tab === 'join') {
          const code = normalizeCircleCode(form.code.value);
          if (code.length < 4) return err(t('cir.errCode'));
          const dup = circles.find((c) => c.code === code);
          close();
          if (dup) { select(dup); o.toast(t('cir.already')); return; }
          addCircle({ code, name: '', nick, at: Date.now() });
          return;
        }
        const c = addCircle({ code: newCircleCode(), name: clean(form.name.value), nick, at: Date.now() });
        openCreated(c);
      };
    });
  }

  function codeBlock(c) {
    return `<div class="cm-code"><code>${esc(c.code)}</code><button type="button" class="lan-mini-btn cm-copy">${esc(t('cir.copy'))}</button></div>`;
  }
  const bindCopy = (c) => {
    const b = card.querySelector('.cm-copy');
    if (b) b.onclick = async () => { if (await o.copyText(c.code)) { b.textContent = t('cir.copied'); setTimeout(() => (b.textContent = t('cir.copy')), 1500); } };
  };

  function openCreated(c) {
    show(`
      <div class="cm-head"><b>${esc(t('cir.createdTitle'))}</b><button type="button" class="icon ghost cm-x">×</button></div>
      <p class="muted">${esc(t('cir.createdSub'))}</p>
      ${codeBlock(c)}
      <button type="button" class="primary cm-ok">${esc(t('cir.done'))}</button>`, () => {
      bindCopy(c);
      card.querySelector('.cm-x').onclick = close;
      card.querySelector('.cm-ok').onclick = close;
    });
  }

  function openDetail(c) {
    const info = (() => { try { return c.frame.contentWindow.__circleInfo?.() || {}; } catch { return {}; } })();
    show(`
      <div class="cm-head"><b>${esc(displayName(c))}</b><button type="button" class="icon ghost cm-x">×</button></div>
      <form class="cm-form" autocomplete="off" novalidate>
        <label><span>${esc(t('cir.codeLabel'))}</span></label>
        ${codeBlock(c)}
        <p class="cm-note">${esc(t('cir.codeNote'))}</p>
        <label><span>${esc(t('cir.nameLabel'))}</span><input name="name" maxlength="24" spellcheck="false" value="${esc(c.name)}" placeholder="${esc(t('cir.namePh'))}" /></label>
        <label><span>${esc(t('cir.nickLabel'))}</span><input name="nick" maxlength="24" spellcheck="false" value="${esc(c.nick)}" /></label>
        <p class="cm-note">${esc(t('cir.myTag', { tag: info.cid ? shortTag(info.cid) : '—', n: info.online ?? '—' }))}</p>
        <button type="submit" class="primary">${esc(t('cir.save'))}</button>
        <button type="button" class="ghost-btn danger cm-leave">${esc(t('cir.leave'))}</button>
        <p class="form-error" hidden></p>
      </form>`, () => {
      bindCopy(c);
      const form = card.querySelector('form');
      card.querySelector('.cm-x').onclick = close;
      form.onsubmit = (e) => {
        e.preventDefault();
        const nick = clean(form.nick.value);
        if (!nick) return err(t('cir.errNick'));
        const name = clean(form.name.value);
        if (name !== c.name) { c.name = name; cmd(c, { type: 'cname', name }); }
        if (nick !== c.nick) { c.nick = nick; cmd(c, { type: 'nick', nick }); }
        persist();
        render();
        close();
      };
      card.querySelector('.cm-leave').onclick = () => { close(); confirmLeave(c); };
    });
  }

  async function confirmLeave(c) {
    if (await ask(t('cir.leaveConfirm', { name: displayName(c) }), t('cir.leave'))) removeCircle(c);
  }

  function openAccount() {
    show(`
      <div class="cm-head"><b>${esc(t('cir.account'))}</b><button type="button" class="icon ghost cm-x">×</button></div>
      <div class="cm-acc">
        <div class="avatar">${esc([...account.username][0]?.toUpperCase() || '·')}</div>
        <div><b>${esc(account.username)}</b><div class="muted small">ID ${esc(account.uid)} · ${esc(new URL(account.wsUrl).host)}</div></div>
      </div>
      <p class="cm-note">${esc(t('cir.accNote'))}</p>
      <button type="button" class="ghost-btn danger cm-out">${esc(t('cir.signOut'))}</button>`, () => {
      card.querySelector('.cm-x').onclick = close;
      card.querySelector('.cm-out').onclick = () => { close(); signOut(); };
    });
  }

  /* ---------------- 给 iframe 用的接口 ---------------- */
  const byId = (id) => circles.find((c) => c.id === id);

  function nativeFor(id) {
    const n = Object.create(base);
    return Object.assign(n, {
      canRemember: false,
      async getSecret() { return null; },
      async setSecret() { return false; },
      async deleteSecret() {},
      async loadPrefs() { return prefs; }, // 所有圈子共用同一个偏好对象，不会互相覆盖
      savePrefs() { o.savePrefs(); },
      setUnread(count) {
        const c = byId(id);
        if (!c || c.unread === count) return;
        c.unread = count;
        syncUnread();
        render();
      },
      async mediaOpen(bytes, mime) {
        const h = await base.mediaOpen(bytes, mime);
        const set = media.get(id) || new Set();
        media.set(id, set);
        const closeOnce = () => { if (set.delete(closeOnce)) h.close(); };
        set.add(closeOnce);
        return { url: h.url, close: closeOnce };
      },
      mediaClear() { for (const close of [...(media.get(id) || [])]) close(); }, // 只清自己圈子的
    });
  }

  function bridge(id) {
    return {
      params() {
        const c = byId(id);
        return c && account ? { wsUrl: account.wsUrl, code: c.code, nick: c.nick, name: c.name, focus: c === active } : null;
      },
      cidFor: (roomId) => circleCid(account.key, roomId),
      learnName(name) {
        const c = byId(id);
        name = clean(name);
        if (!c || c.name || !name) return;
        c.name = name;
        persist();
        render();
      },
      status(kind) { const c = byId(id); if (c && c.status !== kind) { c.status = kind; render(); } },
      boss(on) { const c = byId(id); if (c) { c.boss = on; render(); } },
      callPhase(phase) { const c = byId(id); if (c && c.phase !== phase) { c.phase = phase; render(); } },
      busyElsewhere: () => circles.some((c) => c.id !== id && c.phase !== 'idle'),
      isFocus: () => active?.id === id,
      appFocused: () => document.hasFocus(),
      requestLeave() { const c = byId(id); if (c) confirmLeave(c); },
      list: () => ({ list: listData(), max: circles.length >= MAX_CIRCLES }),
      select(target) { const c = byId(target); if (c && c !== active) select(c); },
      openDetail(target) { const c = byId(target); if (c) openDetail(c); },
      openAdd: () => openAdd('create'),
      openAccount,
      // iframe 里调不到 Tauri IPC：按住标题栏时由顶层窗口发起拖动
      async startDrag() {
        if (!base.inTauri) return;
        try { const { getCurrentWindow } = await import('@tauri-apps/api/window'); await getCurrentWindow().startDragging(); } catch { /* ignore */ }
      },
      theme(th) {
        document.documentElement.dataset.theme = th;
        for (const c of circles) { try { c.frame.contentDocument.documentElement.dataset.theme = th; } catch { /* ignore */ } }
      },
    };
  }

  window.__circleHost = { nativeFor, bridge };

  return { start, loadVault, applyTexts, get active() { return active; }, get signedIn() { return !!account; } };
}
