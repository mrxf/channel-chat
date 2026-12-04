// 书摊界面（桌面端）：侧栏「资料库」打开的全屏面板。三个视图：房间里的书 / 我的书摊 / 阅读器。
// 老板键、退出房间时由 main.js 调用 close() 立即收起。
import { getLang } from './i18n.js';
import { COVER_COUNT, coverUrl, fmtWords, chaptersFor, stripInline } from './shelf.js';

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
 *           beforePick: () => void, entered: () => boolean, prefs: any, savePrefs: () => void, toast: (s: string) => void }} o
 */
export function createShelfView(o) {
  const { shelf, root, esc } = o;
  let tab = 'room';
  let pickArticle = false;
  let reading = null; // {meta, owner, ownerName, chapters, ch, error, pct}
  let editing = null;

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
      return `<div class="sh-empty"><b>${L('现在没人在摆书摊', 'No one is sharing right now')}</b><span>${L('同房间的人挂上小说并在线时，会出现在这里', 'Books shared by people in this room show up here while they are online')}</span></div>`;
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
      h += `<div class="sh-sec"><b>${L('借过的书', 'Borrowed')}</b><small>${L('离线可读 · 书主下架后会被收回 · 右键删除', 'readable offline · revoked if the owner removes it · right-click to delete')}</small></div><div class="sh-grid">`;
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
      <div><b>${L('把本地小说、文章摆上书摊', 'Share local novels & articles')}</b><span>${L('支持 txt / md（自动识别 GBK 编码），只存在这台电脑上；你在线时同房间的人能看到。文章限 3 万字', 'txt / md supported. Files stay on this computer; people in the room can read them while you are online. Articles: up to 30k chars')}</span></div>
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
      root.innerHTML = `<div class="sh-reader">${renderReader()}</div>`;
      return;
    }
    const n = shelf.count();
    root.innerHTML = `<div class="sh-wrap">
      <div class="sh-head">
        <div><h2>${L('资料库', 'Library')}</h2><small>${o.entered() ? L('书只存在各自电脑 / 手机上，在线时才能借阅', 'Books stay on each device and can be borrowed while the owner is online') : ''}</small></div>
        <button type="button" class="icon ghost" data-act="close" title="Esc">✕</button>
      </div>
      <div class="sh-tabs">
        <button type="button" data-tab="room" class="${tab === 'room' ? 'on' : ''}">${L('房间里的书', 'In this room')}${n ? ` <em>${n}</em>` : ''}</button>
        <button type="button" data-tab="mine" class="${tab === 'mine' ? 'on' : ''}">${L('我的书摊', 'My shelf')} <small>${shelf.mine.length || ''}</small></button>
      </div>
      <div class="sh-body">${tab === 'room' ? renderRoom() : renderMine()}</div>
      ${editing ? renderEditor() : ''}
    </div>`;
  }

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
    o.savePrefs();
    render();
    document.getElementById('rd-body')?.scrollTo(0, 0);
  }

  root.addEventListener('click', (e) => {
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
      case 'mount': pickArticle = false; o.beforePick(); fileInput.click(); break;
      case 'mount-article': pickArticle = true; o.beforePick(); fileInput.click(); break;
      case 'back': reading = null; render(); break;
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
    const t = e.target.closest('[data-mine],[data-saved]');
    if (!t) return;
    e.preventDefault();
    if (t.dataset.mine) {
      const b = shelf.mine.find((x) => x.id === t.dataset.mine);
      if (b) { editing = { id: b.id, title: b.title, cover: b.cover }; render(); }
    } else if (confirm(L('只删除本机保存的副本，确定吗？', 'Remove the local copy?'))) {
      shelf.removeSaved(t.dataset.saved);
    }
  });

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
    document.getElementById('nav-shelf')?.classList.remove('on');
  }

  /** 书摊数据变化（有人上下线 / 挂书）：阅读中不重绘，免得打断阅读位置 */
  function refresh() {
    if (reading?.chapters) { updateCount(); return; }
    if (reading) return;
    render();
  }

  return {
    open, close, render, refresh,
    isOpen: () => !root.hidden,
    toggle: () => (root.hidden ? open() : close()),
    /** 退出房间：关掉阅读中的书并收起面板 */
    reset: () => { reading = null; editing = null; close(); updateCount(); },
  };
}
