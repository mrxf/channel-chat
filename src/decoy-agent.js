// 伪装页里的「假 AI Agent」：在老板键伪装页输入并发送时，内容只追加到伪装对话里（绝不发出），
// 随后假 Agent 依次显示 思考中 → 工具调用 → 逐字输出的回复，看起来像真的在执行任务。
// 工具行复用伪装场景（personas.js）里后台任务的步骤生成器，跟当前工种一致。
import { getLang } from './i18n.js';

const r = (n) => Math.floor(Math.random() * n);
const pick = (a) => a[r(a.length)];
const wait = (ms) => new Promise((res) => setTimeout(res, ms));

/** 各工种的回复模板：intro 开场，points 要点池，ask 结尾追问 */
const REPLIES = {
  zh: {
    dev: {
      intro: ['好的，我先看了一下相关代码，改动范围不大。', '明白。我检查了调用方，这个改动可以在不影响对外接口的前提下完成。', '已处理。下面是这次的改动说明。'],
      points: ['保持原有函数签名不变，调用方无需修改。', '补充了边界情况的单元测试，全部通过。', '顺手清理了两处未使用的导入。', '类型检查和 lint 均无报错。', '把重复的错误处理收拢到了一个工具函数里。', '旧逻辑保留了兼容分支，下个版本可以删除。'],
      ask: ['需要我顺便提交一个 PR 吗？', '要不要我再跑一遍完整的 E2E 测试？', '还需要我补充文档注释吗？'],
    },
    writer: {
      intro: ['好的，我通读了一遍原文，主要调整了结构和语气。', '明白，改好了。整体保留了你的原意，只动了表达方式。', '已完成修改，下面是说明。'],
      points: ['开头一句直接点明核心信息，去掉了铺垫。', '删掉了几处重复的形容词，读起来更利落。', '段落顺序做了微调，逻辑更顺。', '统一了全文的人称和时态。', '控制在要求的字数以内。', '标点和错别字都检查过了。'],
      ask: ['需要我再出一个更口语化的版本吗？', '要不要配 3 个备选标题？', '需要按这个风格把其余段落也改一下吗？'],
    },
    office: {
      intro: ['好的，已经整理好了。', '明白，我按你的要求处理完了，要点如下。', '已完成，下面是结果摘要。'],
      points: ['待办已按负责人分组，并标注了截止时间。', '和排期表核对过，没有冲突。', '重复和过时的条目已经合并删除。', '金额汇总已复核，与明细一致。', '格式统一成了公司模板。', '需要确认的地方我用黄色标了出来。'],
      ask: ['需要我直接发邮件给相关同事吗？', '要不要同步一份到共享文件夹？', '需要我设置截止前一天的提醒吗？'],
    },
    research: {
      intro: ['好的，我查阅了相关资料并做了整理。', '明白，初步分析结果如下。', '已完成检索和汇总。'],
      points: ['共参考 12 份公开资料，来源已列在文末。', '关键数据做了交叉验证，口径一致。', '按市场规模、增速和竞争格局三部分组织。', '标注了两处数据存在分歧的地方。', '结论部分给出了三条可执行建议。', '图表已按最新季度数据更新。'],
      ask: ['需要我把结论整理成一页 PPT 吗？', '要不要再补充海外市场的对比？', '需要导出成 PDF 报告吗？'],
    },
  },
  en: {
    dev: {
      intro: ['Done. I looked through the related code — the change is fairly contained.', 'Got it. I checked the call sites; this can be done without changing the public API.', 'All set. Here is a summary of the changes.'],
      points: ['Kept the existing function signatures, so callers need no changes.', 'Added unit tests for the edge cases; all passing.', 'Cleaned up two unused imports along the way.', 'Type check and lint are clean.', 'Consolidated duplicated error handling into one helper.', 'Left a compatibility branch for the old path; safe to remove next release.'],
      ask: ['Want me to open a PR?', 'Should I run the full E2E suite as well?', 'Want me to add doc comments too?'],
    },
    writer: {
      intro: ['Sure — I read through the draft and mainly tightened structure and tone.', 'Done. I kept your meaning and only changed the wording.', 'Revisions are in. Notes below.'],
      points: ['The opening line now states the key point directly.', 'Removed a few repeated adjectives so it reads cleaner.', 'Reordered two paragraphs for a smoother flow.', 'Unified tense and point of view throughout.', 'Kept it within the requested length.', 'Checked punctuation and typos.'],
      ask: ['Want a more casual version as well?', 'Should I suggest 3 alternative headlines?', 'Want me to apply the same style to the rest?'],
    },
    office: {
      intro: ['Done — here is the cleaned-up version.', 'Got it. Key points below.', 'Finished. Summary of the results:'],
      points: ['Action items are grouped by owner with due dates.', 'Cross-checked against the schedule; no conflicts.', 'Merged duplicate and outdated entries.', 'Totals re-verified against the line items.', 'Formatted to the company template.', 'Items that need confirmation are highlighted.'],
      ask: ['Should I email this to the people involved?', 'Want a copy in the shared folder?', 'Should I set reminders a day before each deadline?'],
    },
    research: {
      intro: ['I went through the relevant sources and put this together.', 'Here is the preliminary analysis.', 'Search and synthesis complete.'],
      points: ['Drew on 12 public sources, listed at the end.', 'Key figures were cross-checked for consistency.', 'Organized into market size, growth and competition.', 'Flagged two places where sources disagree.', 'The conclusion includes three actionable recommendations.', 'Charts updated with the latest quarterly data.'],
      ask: ['Want this condensed into a one-page slide?', 'Should I add an overseas comparison?', 'Want it exported as a PDF report?'],
    },
  },
};

/**
 * @param {HTMLElement} root  伪装对话容器（#decoy）
 * @param {{ persona: () => {runner: {steps: [string, () => string][]}}, personaKey: () => string, mark: string, esc: (s: string) => string, onUpdate: () => void }} opts
 */
export function createDecoyAgent(root, { persona, personaKey, mark, esc, onUpdate }) {
  let gen = 0; // 伪装对话被重建（切换工种 / 语言）时作废进行中的回复
  let queue = Promise.resolve();

  const el = (html) => {
    const t = document.createElement('template');
    t.innerHTML = html.trim();
    return t.content.firstElementChild;
  };

  async function reply(text, g) {
    const lang = getLang() === 'en' ? 'en' : 'zh';
    const pool = REPLIES[lang][personaKey()] || REPLIES[lang].dev;
    const agent = el(`<div class="msg agent"><div class="agent-head">${mark}<span class="tool"><span class="spin sm"></span> ${lang === 'en' ? 'Thinking…' : '思考中…'}</span></div></div>`);
    root.append(agent);
    onUpdate();
    const t0 = Date.now();
    await wait(1200 + r(1800));
    if (g !== gen) return;
    agent.querySelector('.tool').innerHTML = `Thought for ${Math.max(1, Math.round((Date.now() - t0) / 1000))}s <i>›</i>`;

    // 工具调用：从当前工种的后台任务步骤里按顺序挑 3~5 行
    const steps = persona().runner.steps;
    const tools = el('<div class="tools"></div>');
    agent.append(tools);
    const n = 3 + r(3);
    const start = r(Math.max(1, steps.length - n));
    for (let i = 0; i < n; i++) {
      const line = steps[(start + i) % steps.length][1]();
      const row = el(`<div class="pending"><span class="spin sm"></span> ${esc(line)}</div>`);
      tools.append(row);
      onUpdate();
      await wait(500 + r(1100));
      if (g !== gen) return;
      row.classList.remove('pending');
      row.innerHTML = /^(Edited|Created)/.test(line)
        ? esc(line).replace(/\+(\d+)/, '<b class="add">+$1</b>').replace(/[−-](\d+)/, '<b class="del">−$1</b>')
        : esc(line);
    }

    // 回复正文：逐字输出
    const pts = [...pool.points].sort(() => Math.random() - 0.5).slice(0, 2 + r(2));
    const prose = el('<div class="prose"></div>');
    agent.append(prose);
    const intro = pick(pool.intro), ask = pick(pool.ask);
    const full = [intro, ...pts, ask];
    let shown = 0;
    const total = full.reduce((s, x) => s + x.length, 0);
    const render = () => {
      let left = shown;
      const take = (s) => { const k = Math.max(0, Math.min(s.length, left)); left -= s.length; return esc(s.slice(0, k)); };
      const head = take(intro);
      const items = pts.map(take).filter(Boolean);
      const tail = take(ask);
      prose.innerHTML = head + (items.length ? `<ul>${items.map((x) => `<li>${x}</li>`).join('')}</ul>` : '') + tail;
    };
    while (shown < total) {
      if (g !== gen) return;
      shown = Math.min(total, shown + 2 + r(4));
      render();
      onUpdate();
      await wait(28 + r(40));
    }
  }

  return {
    /** 用户在伪装页发送一条「指令」：只进伪装对话，绝不发出 */
    send(text) {
      root.append(el(`<div class="msg user"><div class="bubble">${esc(text).replace(/\n/g, '<br>')}</div></div>`));
      onUpdate();
      const g = gen;
      queue = queue.then(() => (g === gen ? reply(text, g) : null)).catch(() => {});
    },
    /** 伪装对话被重建时调用 */
    reset() { gen++; queue = Promise.resolve(); },
  };
}
