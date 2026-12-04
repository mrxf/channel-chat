// 桌面端对话界面右下角「模型选择器」伪装模块
// 包含 deepseek-flash、gpt-6.1-sol、claude-sonnet-5-5 等多模型选择，营造逼真的 AI 客户端体验。
import { t } from './i18n.js';

export const MODELS = [
  { id: 'deepseek-flash', label: 'deepseek-flash', dot: '#3b82f6' },
  { id: 'gpt-6.1-sol', label: 'gpt-6.1-sol', dot: '#10b981' },
  { id: 'claude-sonnet-5-5', label: 'claude-sonnet-5-5', dot: '#d97757' },
];

export const DEFAULT_MODEL = 'claude-sonnet-5-5';

export function resolveModel(id) {
  return MODELS.find((m) => m.id === id) || MODELS.find((m) => m.id === DEFAULT_MODEL) || MODELS[0];
}

const REAL_DOTS = ['#d97757', '#3b82f6', '#10b981', '#a855f7', '#f59e0b', '#ec4899', '#14b8a6'];
const dotOf = (id) => REAL_DOTS[[...id].reduce((a, c) => (a * 31 + c.charCodeAt(0)) >>> 0, 7) % REAL_DOTS.length];

/**
 * real = 圈子里配置好的真实模型（{ models, value, onPick }），为 null 时显示伪装用的固定列表。
 * onConfig：浮层底部「配置模型服务」入口。
 */
export function createModelPicker({ btnEl, popEl, initialModel, onSelect, onConfig }) {
  let current = resolveModel(initialModel).id;
  let real = null;
  const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

  function renderReal() {
    const v = real.value;
    if (btnEl) {
      btnEl.title = t('composer.modelTitle');
      btnEl.innerHTML = `<i class="model-dot" style="background:${dotOf(v)}"></i><span>${esc(v)}</span><svg class="model-chev" viewBox="0 0 12 12" width="11" height="11" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M3 4.5L6 7.5L9 4.5"/></svg>`;
    }
    if (popEl) {
      popEl.innerHTML = `
        <div class="model-pop-head">${t('composer.modelMenuTitle')}</div>
        <div class="model-list">
          ${real.models.map((id) => `<button type="button" class="model-opt${id === v ? ' active' : ''}" data-model="${esc(id)}">
              <i class="model-dot" style="background:${dotOf(id)}"></i>
              <span class="model-opt-main"><b>${esc(id)}</b></span>
              <span class="model-check">${id === v ? '✓' : ''}</span>
            </button>`).join('')}
        </div>
        <button type="button" class="model-cfg">${t('ai.cfgEntry')}</button>`;
    }
  }

  function render() {
    if (real) { renderReal(); return; }
    const m = resolveModel(current);
    if (btnEl) {
      btnEl.title = t('composer.modelTitle');
      btnEl.innerHTML = `<i class="model-dot" style="background:${m.dot}"></i><span>${m.label}</span><svg class="model-chev" viewBox="0 0 12 12" width="11" height="11" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="M3 4.5L6 7.5L9 4.5"/></svg>`;
    }
    if (popEl) {
      popEl.innerHTML = `
        <div class="model-pop-head">${t('composer.modelMenuTitle')}</div>
        <div class="model-list">
          ${MODELS.map((item) => {
            const active = item.id === current;
            const desc = t(`model.${item.id}.desc`);
            return `<button type="button" class="model-opt${active ? ' active' : ''}" data-model="${item.id}">
              <i class="model-dot" style="background:${item.dot}"></i>
              <span class="model-opt-main">
                <b>${item.label}</b>
                <small>${desc}</small>
              </span>
              <span class="model-check">${active ? '✓' : ''}</span>
            </button>`;
          }).join('')}
        </div>
        <button type="button" class="model-cfg">${t('ai.cfgEntry')}</button>`;
    }
  }

  if (popEl) {
    popEl.addEventListener('click', (e) => {
      if (e.target.closest('.model-cfg')) { popEl.hidden = true; onConfig?.(); return; }
      const opt = e.target.closest('.model-opt');
      if (!opt) return;
      if (real) {
        real.value = opt.dataset.model;
        render();
        popEl.hidden = true;
        real.onPick(real.value);
        return;
      }
      const picked = resolveModel(opt.dataset.model);
      current = picked.id;
      render();
      popEl.hidden = true;
      onSelect?.(picked.id);
    });
  }

  render();

  return {
    get value() { return current; },
    set(id) { current = resolveModel(id).id; render(); },
    /** 切到真实模型列表 / 切回伪装列表（null） */
    setReal(r) { real = r && r.models.length ? r : null; render(); },
    render,
  };
}
