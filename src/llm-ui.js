// 真实大模型对话的界面：对话线程渲染（安全的 Markdown 子集）、圈子共享模型配置弹窗
import { keyHint } from './llm.js';
import { t } from './i18n.js';

/* ---------------- Markdown（先转义，再加有限的标记，不会注入 HTML） ---------------- */
const escHTML = (s) => s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

function inline(s) {
  // s 已转义。先把行内代码抠出来，避免里面的 * _ 被当成强调
  const codes = [];
  s = s.replace(/`([^`\n]+)`/g, (_, c) => `\u0000${codes.push(c) - 1}\u0000`);
  s = s
    .replace(/\*\*([^*\n]+)\*\*/g, '<b>$1</b>')
    .replace(/__([^_\n]+)__/g, '<b>$1</b>')
    .replace(/(^|[^*\w])\*([^*\n]+)\*(?!\w)/g, '$1<i>$2</i>')
    .replace(/~~([^~\n]+)~~/g, '<s>$1</s>')
    .replace(/\[([^\]\n]+)\]\((https?:\/\/[^)\s]+)\)/g, '<u title="$2">$1</u>');
  return s.replace(/\u0000(\d+)\u0000/g, (_, i) => `<code>${codes[i]}</code>`);
}

function blocks(text) {
  const lines = text.split('\n');
  const out = [];
  let para = [];
  const flush = () => { if (para.length) { out.push(`<p>${para.map(inline).join('<br>')}</p>`); para = []; } };
  for (let i = 0; i < lines.length; i++) {
    const l = lines[i];
    let m;
    if (!l.trim()) { flush(); continue; }
    if ((m = l.match(/^(#{1,6})\s+(.*)$/))) { flush(); const n = Math.min(6, m[1].length + 2); out.push(`<h${n}>${inline(m[2])}</h${n}>`); continue; }
    if (/^\s*([-*_])(\s*\1){2,}\s*$/.test(l)) { flush(); out.push('<hr>'); continue; }
    if (/^\s*&gt;/.test(l)) {
      flush();
      const q = [];
      while (i < lines.length && /^\s*&gt;/.test(lines[i])) q.push(lines[i++].replace(/^\s*&gt;\s?/, ''));
      i--;
      out.push(`<blockquote>${blocks(q.join('\n'))}</blockquote>`);
      continue;
    }
    if (/^\s*\|.*\|\s*$/.test(l) && /^\s*\|?\s*:?-{2,}/.test(lines[i + 1] || '')) {
      flush();
      const row = (r) => r.trim().replace(/^\||\|$/g, '').split('|').map((c) => inline(c.trim()));
      const head = row(l);
      i += 2;
      const body = [];
      while (i < lines.length && /^\s*\|.*\|\s*$/.test(lines[i])) body.push(row(lines[i++]));
      i--;
      out.push(`<table><thead><tr>${head.map((c) => `<th>${c}</th>`).join('')}</tr></thead><tbody>${body.map((r) => `<tr>${r.map((c) => `<td>${c}</td>`).join('')}</tr>`).join('')}</tbody></table>`);
      continue;
    }
    if ((m = l.match(/^(\s*)([-*+]|\d+[.)])\s+/))) {
      flush();
      const ordered = /\d/.test(m[2]);
      const items = [];
      while (i < lines.length && (m = lines[i].match(/^(\s*)([-*+]|\d+[.)])\s+(.*)$/)) && /\d/.test(m[2]) === ordered) {
        items.push(`<li${m[1].length >= 2 ? ' class="sub"' : ''}>${inline(m[3])}</li>`);
        i++;
        // 列表项的续行
        while (i < lines.length && /^\s{2,}\S/.test(lines[i]) && !/^\s*([-*+]|\d+[.)])\s+/.test(lines[i])) items[items.length - 1] = items[items.length - 1].replace(/<\/li>$/, `<br>${inline(lines[i++].trim())}</li>`);
      }
      i--;
      out.push(ordered ? `<ol>${items.join('')}</ol>` : `<ul>${items.join('')}</ul>`);
      continue;
    }
    para.push(l);
  }
  flush();
  return out.join('');
}

export function markdown(src) {
  const parts = escHTML(String(src || '').replace(/\r\n/g, '\n')).split(/^\s*```/m);
  return parts.map((part, i) => {
    if (i % 2 === 0) return blocks(part);
    const nl = part.indexOf('\n');
    const lang = nl < 0 ? '' : part.slice(0, nl).trim();
    const code = nl < 0 ? '' : part.slice(nl + 1).replace(/\n$/, '');
    return `<pre${lang ? ` data-lang="${lang.replace(/[^\w+#.-]/g, '').slice(0, 20)}"` : ''}><code>${code}</code></pre>`;
  }).join('');
}

/* ---------------- 对话线程 ---------------- */
export function errorText(err) {
  if (!err) return '';
  if (err === 'stopped') return t('ai.errStopped');
  if (err === 'interrupted') return t('ai.errInterrupted');
  if (err === 'empty') return t('ai.errEmpty');
  if (err.startsWith('network')) return t('ai.errNetwork');
  if (/^HTTP 401|^HTTP 403/.test(err)) return t('ai.errAuth', { detail: err });
  return err;
}

/**
 * @param {HTMLElement} root  #ai 线程容器
 */
export function createAiThread(root, { llm, mark, esc, onRetry, toast }) {
  let shown = null; // 当前显示的对话 ID（'new' = 还没发出第一句的新对话）

  function msgHTML(m, i, c) {
    if (m.r === 'u') return `<div class="msg user ai-u"><div class="bubble">${esc(m.t).replace(/\n/g, '<br>')}</div></div>`;
    return `<div class="msg agent ai-a" data-i="${i}">${agentInner(m, c, i === c.msgs.length - 1)}</div>`;
  }

  function agentInner(m, c, isLast) {
    const state = m.pending
      ? `<span class="spin sm"></span> ${esc(m.t ? t('ai.writing') : m.think ? t('ai.thinking') : t('ai.waiting'))}`
      : esc(m.model || c.model || '');
    const think = m.think ? `<details class="ai-think"${m.pending && !m.t ? ' open' : ''}><summary>${esc(t('ai.thought'))}</summary><div>${esc(m.think).replace(/\n/g, '<br>')}</div></details>` : '';
    const err = m.err ? `<div class="ai-err"><span>${esc(errorText(m.err))}</span>${isLast ? `<button type="button" class="chip ai-retry">${esc(t('ai.retry'))}</button>` : ''}</div>` : '';
    const foot = !m.pending && m.t ? `<div class="msg-foot agent-foot ai-foot"><button type="button" class="ai-copy" title="${esc(t('ai.copy'))}">⧉</button>${m.stopped ? `<small>${esc(t('ai.stoppedNote'))}</small>` : ''}</div>` : '';
    return `<div class="agent-head">${mark}<span class="tool">${state}</span></div>${think}<div class="prose">${markdown(m.t)}</div>${err}${foot}`;
  }

  function render(id) {
    shown = id;
    const c = id && id !== 'new' ? llm.conv(id) : null;
    if (!c) {
      const cfg = llm.cfg;
      root.innerHTML = `<div class="ai-empty">${mark}<h3>${esc(t('ai.emptyTitle'))}</h3><p>${esc(cfg ? t('ai.emptySub') : t('ai.notConfigured'))}</p></div>`;
      return;
    }
    root.innerHTML = c.msgs.map((m, i) => msgHTML(m, i, c)).join('');
  }

  /** 流式更新：只重画正在生成的那一条 */
  function update(id, msg) {
    if (shown !== id) return;
    const c = llm.conv(id);
    if (!c) return;
    const i = c.msgs.indexOf(msg);
    const el = root.querySelector(`.ai-a[data-i="${i}"]`);
    if (!el) { render(id); return; }
    const open = el.querySelector('details.ai-think')?.open;
    el.innerHTML = agentInner(msg, c, i === c.msgs.length - 1);
    const d = el.querySelector('details.ai-think');
    if (d && open !== undefined && !msg.pending) d.open = open;
  }

  root.addEventListener('click', async (e) => {
    const c = shown && llm.conv(shown);
    if (!c) return;
    if (e.target.closest('.ai-retry')) { onRetry(c.id); return; }
    const copy = e.target.closest('.ai-copy');
    if (copy) {
      const m = c.msgs[Number(copy.closest('.ai-a').dataset.i)];
      try { await navigator.clipboard.writeText(m.t); toast(t('ai.copied')); } catch { /* ignore */ }
    }
  });

  return { render, update, get shown() { return shown; } };
}

/* ---------------- 共享配置弹窗 ---------------- */
export function openLlmConfig({ llm, esc, native, myName, toast, fmtTime }) {
  const cur = llm.cfg;
  const sh = llm.shared;
  let models = cur ? [...cur.models] : [];
  let enabled = new Set(models);
  let fetched = []; // 最近一次拉到的完整列表
  let filter = '';

  const mask = document.createElement('div');
  mask.className = 'upd-mask llm-mask';
  mask.innerHTML = `
    <div class="upd-card llm-card" role="dialog">
      <div class="upd-head">
        <div><div class="upd-title">${esc(t('ai.cfgTitle'))}</div><div class="upd-sub">${esc(t('ai.cfgSub'))}</div></div>
        <button type="button" class="icon ghost llm-x">✕</button>
      </div>
      ${sh && sh.cfg.base ? `<div class="llm-who">${esc(t('ai.cfgBy', { who: sh.byName || t('ai.someone'), time: fmtTime(sh.at) }))}</div>` : ''}
      <label class="llm-f"><span>Base URL</span><input name="base" spellcheck="false" autocomplete="off" placeholder="https://api.openai.com/v1" value="${esc(cur?.base || '')}" /></label>
      <label class="llm-f"><span>API Key</span><input name="key" type="password" spellcheck="false" autocomplete="new-password" placeholder="${esc(cur?.key ? t('ai.keyKeep', { hint: keyHint(cur.key) }) : 'sk-…')}" /></label>
      <p class="llm-note">${esc(t('ai.keyNote'))}</p>
      <div class="llm-mhead">
        <span>${esc(t('ai.models'))} <small class="llm-count"></small></span>
        <span class="spacer"></span>
        <button type="button" class="ghost-btn llm-fetch">${esc(t('ai.fetch'))}</button>
      </div>
      <input class="llm-filter" placeholder="${esc(t('ai.filter'))}" spellcheck="false" hidden />
      <div class="llm-models"></div>
      <div class="llm-add"><input placeholder="${esc(t('ai.addModel'))}" spellcheck="false" /><button type="button" class="ghost-btn">${esc(t('ai.add'))}</button></div>
      <div class="llm-pick">
        <label><span>${esc(t('ai.defModel'))}</span><select name="def"></select></label>
        <label><span>${esc(t('ai.titleModel'))}</span><select name="title"></select></label>
      </div>
      <p class="upd-err llm-err" hidden></p>
      <div class="upd-foot">
        ${cur ? `<button type="button" class="ghost-btn danger llm-clear">${esc(t('ai.clear'))}</button>` : ''}
        <span class="spacer"></span>
        <button type="button" class="ghost-btn llm-cancel">${esc(t('ai.cancel'))}</button>
        <button type="button" class="send-btn llm-save">${esc(t('ai.save'))}</button>
      </div>
    </div>`;
  document.body.appendChild(mask);
  const $ = (s) => mask.querySelector(s);
  const base = $('[name=base]'), key = $('[name=key]');
  const err = (s) => { $('.llm-err').textContent = s || ''; $('.llm-err').hidden = !s; };
  const close = () => { document.removeEventListener('keydown', onKey, true); mask.remove(); };
  const onKey = (e) => { if (e.key === 'Escape') { e.stopPropagation(); e.preventDefault(); close(); } };
  document.addEventListener('keydown', onKey, true);

  function renderModels() {
    const all = [...new Set([...models, ...fetched])];
    const q = filter.toLowerCase();
    const list = q ? all.filter((m) => m.toLowerCase().includes(q)) : all;
    $('.llm-filter').hidden = all.length < 12;
    $('.llm-count').textContent = all.length ? t('ai.enabledCount', { n: enabled.size, total: all.length }) : '';
    $('.llm-models').innerHTML = all.length
      ? list.map((m) => `<label class="llm-m"><input type="checkbox" value="${esc(m)}"${enabled.has(m) ? ' checked' : ''} /><span>${esc(m)}</span></label>`).join('') || `<div class="llm-empty">${esc(t('ai.noMatch'))}</div>`
      : `<div class="llm-empty">${esc(t('ai.noModels'))}</div>`;
    const on = all.filter((m) => enabled.has(m));
    for (const [name, val, none] of [['def', cur?.def, ''], ['title', cur?.title, t('ai.titleSame')]]) {
      const sel = $(`[name=${name}]`);
      const keep = sel.value || val || '';
      sel.innerHTML = (none ? `<option value="">${esc(none)}</option>` : '') + on.map((m) => `<option value="${esc(m)}">${esc(m)}</option>`).join('');
      sel.value = on.includes(keep) ? keep : (none ? '' : on[0] || '');
    }
  }
  renderModels();

  $('.llm-models').addEventListener('change', (e) => {
    const v = e.target.value;
    if (e.target.checked) enabled.add(v); else enabled.delete(v);
    renderModels();
  });
  $('.llm-filter').oninput = (e) => { filter = e.target.value.trim(); renderModels(); };
  const addInput = $('.llm-add input');
  const add = () => {
    const v = addInput.value.trim().slice(0, 120);
    if (!v) return;
    if (!models.includes(v) && !fetched.includes(v)) models.push(v);
    enabled.add(v);
    addInput.value = '';
    renderModels();
  };
  $('.llm-add button').onclick = add;
  addInput.onkeydown = (e) => { if (e.key === 'Enter') { e.preventDefault(); add(); } };

  const keyNow = () => key.value.trim() || cur?.key || '';
  $('.llm-fetch').onclick = async () => {
    const b = base.value.trim();
    if (!/^https?:\/\//.test(b)) { err(t('ai.errBase')); return; }
    const btn = $('.llm-fetch');
    btn.disabled = true; btn.textContent = t('ai.fetching'); err('');
    try {
      fetched = await native.llmModels(b, keyNow());
      if (!fetched.length) err(t('ai.fetchEmpty'));
      // 第一次拉取且还没选任何模型：默认全不选太麻烦，模型少时全选，多时让人自己挑
      if (!enabled.size && fetched.length <= 8) fetched.forEach((m) => enabled.add(m));
      renderModels();
    } catch (e2) {
      err(t('ai.fetchFail', { detail: String(e2).slice(0, 200) }));
    } finally {
      btn.disabled = false; btn.textContent = t('ai.fetch');
    }
  };

  $('.llm-save').onclick = () => {
    const b = base.value.trim().replace(/\/+$/, '');
    if (!/^https?:\/\/[^\s"\\]+$/.test(b)) { err(t('ai.errBase')); return; }
    const all = [...new Set([...models, ...fetched])].filter((m) => enabled.has(m));
    if (!all.length) { err(t('ai.errModels')); return; }
    const k = keyNow();
    if (/["\\\s]/.test(k)) { err(t('ai.errKey')); return; }
    const ok = llm.setConfig({ base: b, key: k, models: all, def: $('[name=def]').value, title: $('[name=title]').value }, myName());
    if (!ok) { err(t('ai.errBase')); return; }
    toast(t('ai.saved'));
    close();
  };
  $('.llm-clear')?.addEventListener('click', (e) => {
    const btn = e.currentTarget;
    if (!btn.classList.contains('armed')) { btn.classList.add('armed'); btn.textContent = t('ai.clearConfirm'); return; }
    llm.setConfig(null, myName());
    toast(t('ai.cleared'));
    close();
  });
  $('.llm-x').onclick = close;
  $('.llm-cancel').onclick = close;
  mask.addEventListener('mousedown', (e) => { if (e.target === mask) close(); });
  (cur ? key : base).focus();
}
