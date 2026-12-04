// 书摊界面（桌面端）：侧栏「资料库」打开的全屏面板。三个视图：项目里的书 / 我的书摊 / 阅读器。
// 右键书 = 菜单（推荐给别人 / 删除本机副本 / 编辑）；阅读位置按书记住（章节 + 章内滚动位置）。
// 老板键、退出房间时由 main.js 调用 close() 立即收起。
import { getLang } from './i18n.js';
import { native } from './native.js';
import { COVER_COUNT, coverUrl, fmtWords, chaptersFor, stripInline, sanitizeMeta } from './shelf.js';

const L = (zh, en) => (getLang() === 'en' ? en : zh);

/** 正文 → HTML 段落（txt 每行一段；md 标题 / 引用 / 列表 / 分隔线） */
function bodyHTML(body, fmt, esc) {
  const out = [];
  if (fmt !== 'md') {
    for (const l of body.split('\n')) if (l.trim()) out.push(`<p class="txt">${esc(l.trim())}</p>`);
    return out.join('');
  }
  let para = [];
  let code = false;
  const flush = () => { if (para.length) out.push(`<p>${esc(stripInline(para.join(' ')))}</p>`); para = []; };
  for (const raw of body.split('\n')) {
    const l = raw.trimEnd();
    if (l.trimStart().startsWith('```')) { flush(); code = !code; continue; }
    if (code) { out.push(`<blockquote>${esc(l)}</blockquote>`); continue; }
    const h = l.match(/^(#{1,6})\s+(.*)$/);
    if (h) { flush(); out.push(`<h${Math.min(4, h[1].length + 1)}>${esc(stripInline(h[2]))}</h${Math.min(4, h[1].length + 1)}>`); }
    else if (/^\s*([-*_])(\s*\1){2,}\s*$/.test(l)) { flush(); out.push('<hr>'); }
    else if (/^\s*>/.test(l)) { flush(); out.push(`<blockquote>${esc(stripInline(l))}</blockquote>`); }
    else if (/^\s*([-*+]|\d+[.)])\s+/.test(l)) { flush(); out.push(`<li>${esc(stripInline(l.replace(/^\s*([-*+]|\d+[.)])\s+/, '')))}</li>`); }
    else if (!l.trim()) flush();
    else para.push(l.trim());
  }
  flush();
  return out.join('');
}

/**
 * @param {{ shelf: ReturnType<import('./shelf.js').createShelf>, root: HTMLElement, esc: (s: string) => string,
 *           beforePick: () => void, entered: () => boolean, prefs: any, savePrefs: () => void, toast: (s: string) => void,
 *           myCid: () => string, members: () => Map<string, any>, shareTargets: () => {conv: string, name: string}[],
 *           sendCard: (conv: string, card: object, text: string) => boolean }} o
 */
export function createShelfView(o) {
  const { shelf, root, esc } = o;
  let tab = 'room';
  let pickArticle = false;
  let reading = null; // {meta, owner, ownerName, chapters, ch, error, pct}
  let editing = null;
  let menu = null; // 右键菜单 / 推荐对象选择 {x, y, items: [{label, act, danger}]}

  const fileInput = document.createElement('input');
  fileInput.type = 'file';
  fileInput.accept = '.txt,.md,.markdown,text/plain,text/markdown';
  fileInput.multiple = true;
  fileInput.hidden = true;
  document.body.append(fileInput);
  fileInput.onchange = async () => {
    const files = [...fileInput.files];
    fileInput.value = '';
    if (files.length) await shelf.mountFiles(files, { article: pickArticle });
  };

  /** 桌面端用系统对话框（只有 txt / md 可选）；浏览器调试退回 <input type=file> */
  async function pickFiles(article) {
    pickArticle = article;
    o.beforePick();
    if (!native.canPickTexts) { fileInput.click(); return; }
    let files = [];
    try { files = await native.pickTexts(article ? L('选择要发布的文章（txt / md）', 'Choose an article (txt / md)') : L('选择要挂上书摊的书（txt / md）', 'Choose books (txt / md)')); } catch { return; }
    if (files.length) await shelf.mountFiles(files, { article });
  }

  const card = (meta, { sub, byline, badge, dim, data }) => `
    <button type="button" class="bk${dim ? ' dim' : ''}" ${data}>
      <div class="bk-cover" style="background-image:url('${coverUrl(meta.cover)}')">
        <div class="bk-label"><b>${esc(meta.title)}</b><i></i>${byline ? `<small>${esc(byline)}</small>` : ''}</div>
        ${badge ? `<span class="bk-badge">${esc(badge)}</span>` : ''}
      </div>
      <div class="bk-title">${esc(meta.title)}</div>
      <div class="bk-sub">${esc(sub)}</div>
    </button>`;

  function renderRoom() {
    const shelves = shelf.peerShelves();
    const online = new Set(shelves.flatMap((s) => s.books.map((b) => b.id)));
    const offline = shelf.saved.filter((s) => !online.has(s.meta.id));
    if (!shelves.length && !offline.length) {
      return `<div class="sh-empty"><b>${L('现在没人在摆书摊', 'No one is sharing right now')}</b><span>${L('同项目的人挂上小说并在线时，会出现在这里', 'Books shared by people in this project show up here while they are online')}</span></div>`;
    }
    let h = '';
    const arts = shelves.flatMap((s) => s.books.filter((b) => b.kind === 'article').map((b) => ({ s, b })));
    if (arts.length) {
      h += `<div class="sh-sec"><b>${L('读者圈文章', 'Articles')}</b><small>${arts.length}</small></div><div class="sh-arts">`;
      h += arts.map(({ s, b }) => `<button type="button" class="sh-art" data-peer="${esc(s.member.cid)}" data-id="${b.id}">
        <div><em>${esc(s.member.name)}</em><b>${esc(b.title)}</b><span>${esc(b.intro)}</span><small>${fmtWords(b.words)}${shelf.hasLocal(b.id) ? ' · ' + L('已读过', 'read') : ''}</small></div>
        <i style="background-image:url('${coverUrl(b.cover)}')"></i></button>`).join('');
      h += '</div>';
    }
    for (const s0 of shelves) {
      const s = { ...s0, books: s0.books.filter((b) => b.kind !== 'article') };
      if (!s.books.length) continue;
      h += `<div class="sh-sec"><b>${esc(L(`${s.member.name} 的书摊`, `${s.member.name}'s shelf`))}</b><small>${L('在线', 'online')} · ${s.books.length}</small></div><div class="sh-grid">`;
      h += s.books.map((b) => card(b, {
        sub: `${fmtWords(b.words)} · ${b.ch} ${L('章', 'ch')}`, byline: s.member.name,
        badge: shelf.hasLocal(b.id) ? L('已借', 'Saved') : '', data: `data-peer="${esc(s.member.cid)}" data-id="${b.id}"`,
      })).join('');
      h += '</div>';
    }
    if (offline.length) {
      h += `<div class="sh-sec"><b>${L('借过的书', 'Borrowed')}</b><small>${L('离线可读 · 书主下架后会被收回 · 右键删除，不再借阅', 'readable offline · revoked if the owner removes it · right-click to delete')}</small></div><div class="sh-grid">`;
      h += offline.map((s) => card(s.meta, {
        sub: s.revoked ? L(`${s.owner} 已下架删除`, `Removed by ${s.owner}`) : `${s.owner} · ${fmtWords(s.meta.words)}`,
        byline: s.owner, dim: s.revoked, badge: s.revoked ? L('已收回', 'Revoked') : '', data: `data-saved="${s.meta.id}"`,
      })).join('');
      h += '</div>';
    }
    return h;
  }

  function renderMine() {
    let h = `<div class="sh-mount">
      <div><b>${L('把本地小说、文章摆上书摊', 'Share local novels & articles')}</b><span>${L('支持 txt / md（自动识别 GBK 编码），只存在这台电脑上；你在线时同项目的人能看到。文章限 3 万字', 'txt / md supported. Files stay on this computer; people in the project can read them while you are online. Articles: up to 30k chars')}</span></div>
      <button type="button" class="ghost-btn" data-act="mount-article">${L('发文章', 'Article')}</button>
      <button type="button" class="send-btn" data-act="mount">${L('挂书籍', 'Book')}</button>
    </div>`;
    if (!shelf.mine.length) return h + `<div class="sh-empty"><b>${L('书摊还空着', 'Your shelf is empty')}</b><span>${L('右键书可以改书名、换封面或下架（下架会收回别人借走的副本）', 'Right-click to rename, change cover or remove (removing also revokes borrowed copies)')}</span></div>`;
    h += '<div class="sh-grid">' + shelf.mine.map((b) => card(b, {
      sub: b.kind === 'article' ? `${L('文章', 'Article')} · ${fmtWords(b.words)}` : `${fmtWords(b.words)} · ${b.ch} ${L('章', 'ch')}`,
      byline: L('我的书摊', 'My shelf'), badge: b.kind === 'article' ? L('文章', 'Article') : '', data: `data-mine="${b.id}"`,
    })).join('') + '</div>';
    return h;
  }

  function renderEditor() {
    const b = editing;
    return `<div class="sh-modal"><div class="sh-edit">
      <b>${L('编辑书摊上的书', 'Edit book')}</b>
      <label><span>${L('书名（只改显示名，原文件不动）', 'Title (display only)')}</span><input id="sh-title" maxlength="40" value="${esc(b.title)}"></label>
      <div class="sh-covers">${Array.from({ length: COVER_COUNT }, (_, i) => `<button type="button" data-cover="${i}" class="${i === b.cover ? 'on' : ''}" style="background-image:url('${coverUrl(i)}')"></button>`).join('')}</div>
      <div class="sh-edit-acts"><button type="button" class="ghost-btn danger" data-act="unmount">${L('下架并收回', 'Remove & revoke')}</button><span class="spacer"></span>
      <button type="button" class="ghost-btn" data-act="cancel">${L('取消', 'Cancel')}</button><button type="button" class="send-btn" data-act="save">${L('保存', 'Save')}</button></div>
    </div></div>`;
  }

  function renderReader() {
    const r = reading;
    const head = `<div class="rd-top"><button type="button" class="ghost-btn" data-act="back">← ${L('返回', 'Back')}</button>
      <div class="rd-title"><b>${esc(r.meta.title)}</b>${r.chapters && r.meta.kind !== 'article' ? `<small>${esc(r.chapters[r.ch].title)}</small>` : ''}</div>
      <button type="button" class="ghost-btn" data-act="share">${L('推荐', 'Share')}</button>
      ${r.chapters && r.chapters.length > 1 ? `<select id="rd-toc">${r.chapters.map((c, i) => `<option value="${i}" ${i === r.ch ? 'selected' : ''}>${esc(c.title)}</option>`).join('')}</select>` : ''}</div>`;
    if (!r.chapters) {
      const pct = r.pct == null ? '' : `${Math.round(r.pct * 100)}%`;
      return head + `<div class="rd-load">
        <div class="bk-cover big" style="background-image:url('${coverUrl(r.meta.cover)}')"><div class="bk-label"><b>${esc(r.meta.title)}</b><i></i><small>${esc(r.ownerName || '')}</small></div></div>
        ${r.error
          ? `<p>${esc(r.error)}</p>${r.owner?.online ? `<button type="button" class="ghost-btn" data-act="retry">${L('重试', 'Retry')}</button>` : ''}`
          : `<div class="rd-bar"><i style="width:${r.pct == null ? 12 : Math.max(4, r.pct * 100)}%" class="${r.pct == null ? 'indet' : ''}"></i></div>
             <p>${r.pct == null ? esc(L(`正在向 ${r.ownerName || '对方'} 借阅…`, `Borrowing from ${r.ownerName || 'owner'}…`)) : L('正在接收 ', 'Receiving ') + pct}</p>
             <small>${fmtWords(r.meta.words)} · ${L('端到端加密传输', 'end-to-end encrypted')}</small>`}
      </div>`;
    }
    const c = r.chapters[r.ch];
    const n = r.chapters.length;
    return head + `<article class="rd-body" id="rd-body">
      ${r.ch === 0 ? `<div class="rd-kicker">${esc(r.meta.kind === 'article' ? L(`读者圈文章 · ${r.ownerName || ''}`, `Article · ${r.ownerName || ''}`) : L(`${r.ownerName || ''} 的书摊`, `${r.ownerName || ''}'s shelf`))} · ${fmtWords(r.meta.words)}</div>` : ''}
      <h1>${esc(c.title)}</h1>
      ${bodyHTML(r.meta.kind === 'article' ? c.body.replace(new RegExp(`^#\\s+${r.meta.title.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}\\s*\\n`), '') : c.body, r.meta.fmt, esc)}
      ${r.ch === n - 1 ? `<div class="rd-end">— ${L('完', 'End')} —</div>` : ''}
      <div class="rd-pager" ${n === 1 ? 'hidden' : ''}>
        <button type="button" class="ghost-btn" data-act="prev" ${r.ch === 0 ? 'disabled' : ''}>${L('上一章', 'Previous')}</button>
        <span>${r.ch + 1} / ${n}</span>
        <button type="button" class="send-btn" data-act="next" ${r.ch === n - 1 ? 'disabled' : ''}>${L('下一章', 'Next')}</button>
      </div>
    </article>`;
  }

  function render() {
    updateCount();
    if (root.hidden) return;
    if (reading) {
      // 重绘会重建正文：保留当前滚动位置（比如关掉菜单后）
      const cur = document.getElementById('rd-body')?.scrollTop;
      if (!restoreTo && cur) restoreTo = cur;
      root.innerHTML = `<div class="sh-reader">${renderReader()}</div>${renderMenu()}`;
      restoreScroll();
      return;
    }
    const n = shelf.count();
    root.innerHTML = `<div class="sh-wrap">
      <div class="sh-head">
        <div><h2>${L('资料库', 'Library')}</h2><small>${o.entered() ? L('书只存在各自电脑 / 手机上，在线时才能借阅', 'Books stay on each device and can be borrowed while the owner is online') : ''}</small></div>
        <button type="button" class="icon ghost" data-act="close" title="Esc">✕</button>
      </div>
      <div class="sh-tabs">
        <button type="button" data-tab="room" class="${tab === 'room' ? 'on' : ''}">${L('项目里的书', 'In this project')}${n ? ` <em>${n}</em>` : ''}</button>
        <button type="button" data-tab="mine" class="${tab === 'mine' ? 'on' : ''}">${L('我的书摊', 'My shelf')} <small>${shelf.mine.length || ''}</small></button>
      </div>
      <div class="sh-body">${tab === 'room' ? renderRoom() : renderMine()}</div>
      ${editing ? renderEditor() : ''}
    </div>${renderMenu()}`;
  }

  function renderMenu() {
    if (!menu) return '';
    return `<div class="sh-menu-mask"><div class="sh-menu" style="left:${menu.x}px;top:${menu.y}px">
      ${menu.title ? `<div class="sh-menu-t">${esc(menu.title)}</div>` : ''}
      ${menu.items.map((it, i) => `<button type="button" data-mi="${i}" class="${it.danger ? 'danger' : ''}">${esc(it.label)}</button>`).join('')}
    </div></div>`;
  }
  function showMenu(e, items, title = '') {
    const rect = root.getBoundingClientRect();
    const x = Math.min((e?.clientX ?? rect.width / 2) - rect.left, rect.width - 240);
    const y = Math.min((e?.clientY ?? 80) - rect.top, rect.height - 60 - items.length * 34);
    menu = { x: Math.max(8, x), y: Math.max(8, y), items, title };
    render();
  }

  /* ---------------- 推荐卡片 ---------------- */
  /** 书主在本项目里的成员 ID：自己的书是自己，别人的书是在线书主 */
  function ownerCidOf(meta, owner) {
    if (shelf.mine.some((m) => m.id === meta.id)) return o.myCid();
    return owner?.cid || null;
  }
  function share(meta, ownerCid, e) {
    if (!o.entered()) { o.toast(L('先进入一个项目', 'Join a project first')); return; }
    if (!ownerCid) { o.toast(L('书主不在线，暂时不能推荐这本', 'The owner is offline')); return; }
    const card = { k: meta.kind === 'article' ? 'article' : 'book', meta: { ...meta }, owner: ownerCid };
    const text = meta.kind === 'article' ? L(`推荐文章《${meta.title}》`, `Recommended article: ${meta.title}`) : L(`推荐一本书《${meta.title}》`, `Recommended book: ${meta.title}`);
    showMenu(e, o.shareTargets().map((tg) => ({
      label: tg.name,
      run: () => { if (o.sendCard(tg.conv, card, text)) o.toast(L('已发送', 'Sent')); },
    })), L(`把《${meta.title}》推荐给`, `Share "${meta.title}" with`));
  }

  /** 聊天里点了推荐卡片：自己的书 / 已借过直接读，否则找在线的书主借阅 */
  function openCard(card) {
    const meta = sanitizeMeta(card?.meta);
    if (!meta) return;
    const mine = shelf.mine.find((b) => b.id === meta.id);
    const saved = shelf.saved.find((s) => s.meta.id === meta.id);
    open();
    if (mine) return openBook(mine, null, L('我', 'Me'));
    if (saved?.revoked) { o.toast(L(`${saved.owner} 已下架这本书`, `${saved.owner} removed this book`)); return; }
    if (saved) return openBook(saved.meta, null, saved.owner);
    const s = shelf.peerShelves().find((x) => x.books.some((b) => b.id === meta.id));
    const owner = s?.member || o.members().get(card.owner);
    if (!owner?.online) { o.toast(L('书主现在不在线，上线后才能借阅', 'The owner is offline right now')); return; }
    openBook(meta, owner, owner.name);
  }

  /* ---------------- 阅读位置：章节 + 章内滚动位置 ---------------- */
  let restoreTo = 0;
  let saveTimer = null;
  function restoreScroll() {
    const body = document.getElementById('rd-body');
    if (!body || !restoreTo) return;
    const to = restoreTo;
    restoreTo = 0;
    requestAnimationFrame(() => { body.scrollTop = to; });
  }
  root.addEventListener('scroll', (e) => {
    if (e.target.id !== 'rd-body' || !reading?.chapters) return;
    const id = reading.meta.id, top = e.target.scrollTop;
    clearTimeout(saveTimer);
    saveTimer = setTimeout(() => { o.prefs.bookOff = { ...(o.prefs.bookOff || {}), [id]: Math.round(top) }; o.savePrefs(); }, 500);
  }, true);

  function updateCount() {
    const el = document.getElementById('shelf-count');
    if (!el) return;
    const n = shelf.count();
    el.textContent = n > 99 ? '99+' : String(n);
    el.hidden = !n;
  }

  async function openBook(meta, owner, ownerName) {
    reading = { meta, owner, ownerName, chapters: null, ch: 0, error: null, pct: null };
    render();
    const r = reading;
    try {
      const text = await shelf.fetchBook(owner, meta, (pct) => { r.pct = pct; if (reading === r) render(); });
      if (reading !== r) return;
      r.chapters = chaptersFor(meta, text);
      r.ch = Math.min(r.chapters.length - 1, (o.prefs.bookPos || {})[meta.id] || 0);
      restoreTo = (o.prefs.bookOff || {})[meta.id] || 0;
    } catch (e) {
      if (reading !== r) return;
      r.error = e?.message || String(e);
    }
    render();
  }

  function goChapter(i) {
    if (!reading?.chapters || i < 0 || i >= reading.chapters.length) return;
    reading.ch = i;
    o.prefs.bookPos = { ...(o.prefs.bookPos || {}), [reading.meta.id]: i };
    o.prefs.bookOff = { ...(o.prefs.bookOff || {}), [reading.meta.id]: 0 };
    restoreTo = 0;
    o.savePrefs();
    render();
    document.getElementById('rd-body')?.scrollTo(0, 0);
  }

  root.addEventListener('click', (e) => {
    if (menu) {
      const mi = e.target.closest('[data-mi]');
      const it = mi && menu.items[Number(mi.dataset.mi)];
      menu = null;
      render();
      if (it) it.run();
      return;
    }
    const t = e.target.closest('[data-act],[data-tab],[data-peer],[data-saved],[data-mine],[data-cover]');
    if (!t) { if (e.target.classList.contains('sh-modal')) { editing = null; render(); } return; }
    if (t.dataset.tab) { tab = t.dataset.tab; render(); return; }
    if (t.dataset.cover !== undefined) {
      editing.cover = Number(t.dataset.cover);
      editing.title = document.getElementById('sh-title')?.value || editing.title;
      render();
      return;
    }
    if (t.dataset.peer) {
      const s = shelf.peerShelves().find((x) => x.member.cid === t.dataset.peer);
      const b = s?.books.find((x) => x.id === t.dataset.id);
      if (b) openBook(b, s.member, s.member.name);
      return;
    }
    if (t.dataset.saved) {
      const s = shelf.saved.find((x) => x.meta.id === t.dataset.saved);
      if (s?.revoked) o.toast(L(`${s.owner} 已下架这本书，本机正文已删除`, `${s.owner} removed this book; the local copy was deleted`));
      else if (s) openBook(s.meta, null, s.owner);
      return;
    }
    if (t.dataset.mine) {
      const b = shelf.mine.find((x) => x.id === t.dataset.mine);
      if (b) openBook(b, null, L('我', 'Me'));
      return;
    }
    switch (t.dataset.act) {
      case 'close': close(); break;
      case 'mount': pickFiles(false); break;
      case 'mount-article': pickFiles(true); break;
      case 'back': reading = null; render(); break;
      case 'share': if (reading) share(reading.meta, ownerCidOf(reading.meta, reading.owner), e); break;
      case 'retry': if (reading) openBook(reading.meta, reading.owner, reading.ownerName); break;
      case 'prev': goChapter(reading.ch - 1); break;
      case 'next': goChapter(reading.ch + 1); break;
      case 'cancel': editing = null; render(); break;
      case 'save': {
        const title = document.getElementById('sh-title')?.value;
        const { id, cover } = editing;
        editing = null;
        shelf.edit(id, { title, cover });
        break;
      }
      case 'unmount': { const id = editing.id; editing = null; shelf.unmount(id); break; }
    }
  });

  root.addEventListener('contextmenu', (e) => {
    const t = e.target.closest('[data-mine],[data-saved],[data-peer]');
    if (!t) return;
    e.preventDefault();
    if (t.dataset.mine) {
      const b = shelf.mine.find((x) => x.id === t.dataset.mine);
      if (!b) return;
      showMenu(e, [
        { label: L('推荐给项目里的人', 'Share with people'), run: () => share(b, o.myCid(), e) },
        { label: L('改书名 / 换封面 / 下架', 'Edit / remove'), run: () => { editing = { id: b.id, title: b.title, cover: b.cover }; render(); } },
      ]);
      return;
    }
    const id = t.dataset.saved || t.dataset.id;
    const peerShelf = t.dataset.peer ? shelf.peerShelves().find((x) => x.member.cid === t.dataset.peer) : null;
    const b = peerShelf?.books.find((x) => x.id === id);
    const borrowed = shelf.saved.some((s) => s.meta.id === id);
    const items = [];
    if (b) items.push({ label: L('推荐给项目里的人', 'Share with people'), run: () => share(b, peerShelf.member.cid, e) });
    if (borrowed) items.push({ label: L('删除本机副本，不再借阅', 'Delete local copy'), danger: true, run: () => shelf.removeSaved(id) });
    if (items.length) showMenu(e, items);
  });

  document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && menu) { menu = null; render(); } });

  root.addEventListener('change', (e) => {
    if (e.target.id === 'rd-toc') goChapter(Number(e.target.value));
  });

  function open() {
    root.hidden = false;
    document.getElementById('nav-shelf')?.classList.add('on');
    render();
  }
  function close() {
    root.hidden = true;
    editing = null;
    menu = null;
    document.getElementById('nav-shelf')?.classList.remove('on');
  }

  /** 书摊数据变化（有人上下线 / 挂书）：阅读中不重绘，免得打断阅读位置 */
  function refresh() {
    if (reading?.chapters) { updateCount(); return; }
    if (reading) return;
    render();
  }

  return {
    open, close, render, refresh, openCard,
    isOpen: () => !root.hidden,
    toggle: () => (root.hidden ? open() : close()),
    /** 退出房间：关掉阅读中的书并收起面板 */
    reset: () => { reading = null; editing = null; close(); updateCount(); },
  };
}
