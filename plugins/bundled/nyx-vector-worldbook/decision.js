// 决策模型：一个可选的「小模型/快模型」端点，为向量召回提供多种判断能力：
//   1. 检索门控 gate        —— 本轮要不要检索（省 embedding 调用）
//   2. 查询改写 rewrite      —— 把对话改写成检索查询
//   3. 关键词扩展 expand     —— 给出世界观里可能出现的检索词（供混合检索）
//   4. 候选复选 adjudicate   —— 从向量候选里挑出真正该注入的条目
//   5. 相关性重排 rerank     —— 给候选打 0-10 分，与余弦分数融合后重排
//   6. 冲突消解 conflict     —— 同时注入的条目矛盾时丢弃较次者
//   7. 预设块路由 presetRoute —— 从预设片段里选本轮生效的片段
//   8. 无向量直选 standalone  —— 没配向量模型时直接让决策模型从全部条目里选
// 端点：custom = OpenAI 兼容 /chat/completions；host = 复用宿主的 generation.request 通道。
import {extractChatText} from './http.js';
import {hasDecisionConfig} from './settings.js';

const GATE_SYSTEM = '你是检索门控。判断回复本轮对话是否需要查阅角色设定或世界观资料（世界书条目、预设片段）。'
  + '只在确实可能需要背景设定时选 true。只输出一个 JSON 对象：{"need":true} 或 {"need":false}，不要解释。';

const REWRITE_SYSTEM = '你是检索查询改写器。把最近对话改写成用于向量检索的查询：保留人名、地名、物品、动作、关系等关键信息，去掉寒暄。'
  + '只输出一个 JSON 对象：{"query":"不超过120字","keywords":["0到6个补充检索词"]}，不要解释。';

const EXPAND_SYSTEM = '你是关键词扩展器。根据最近对话，给出 2 到 6 个可能出现在世界观资料里的检索词（同义词、别称、相关概念、外文名）。'
  + '只输出一个 JSON 对象：{"keywords":["..."]}，不要解释。';

const RERANK_SYSTEM = '你是相关性重排器。给每个候选条目与最近对话的相关性打一个 0 到 10 的整数分（10 最相关）。'
  + '只输出一个 JSON 对象：{"scores":[{"i":1,"s":8},...]}，i 是候选序号，必须给每个候选都打分，不要解释。';

const ADJUDICATE_SYSTEM = '你是世界书召回决策器。根据最近的对话，从候选条目里选出此刻应当注入的角色设定或世界观资料。'
  + '只输出一个 JSON 对象，格式为 {"activate":[编号,...]}，编号是候选条目的序号，按重要程度从高到低排列，'
  + '最多选择给定的条数；没有相关条目就输出 {"activate":[]}。不要输出解释或其它文字。';

const PRESET_ROUTE_SYSTEM = '你是预设片段路由决策器。根据最近的对话，从候选的预设片段（写作规则、风格指令、场景规则等）里选出此刻应当生效的片段。'
  + '只输出一个 JSON 对象，格式为 {"activate":[编号,...]}，编号是候选片段的序号，按重要程度从高到低排列，'
  + '最多选择给定的条数；都不需要就输出 {"activate":[]}。不要输出解释或其它文字。';

const CONFLICT_SYSTEM = '你是设定冲突检查器。下面这些条目将被同时注入提示词；若存在互相矛盾或明显重复的设定，保留与本轮对话更相关、更具体的一条，丢弃其余。'
  + '只输出一个 JSON 对象：{"drop":[序号,...]}，没有冲突就输出 {"drop":[]}。不要解释。';

const excerpt = (text, size) => {
  const source = String(text ?? '').replace(/\s+/g, ' ').trim();
  return source.length > size ? `${source.slice(0, size)}…` : source;
};

const intList = (value, count) => {
  if (!Array.isArray(value)) return null;
  const out = [], seen = new Set();
  for (const item of value) {
    const n = Number(item);
    if (!Number.isInteger(n) || n < 1 || n > count) continue;
    if (seen.has(n - 1)) continue;
    seen.add(n - 1);
    out.push(n - 1);
  }
  return out;
};

const stringList = value => Array.isArray(value)
  ? value.filter(item => typeof item === 'string' && item.trim()).map(item => item.trim()).slice(0, 12)
  : [];

// 从模型回复里尽量抠出 JSON（容忍 ```json 围栏、前后废话）。
export function extractJson(text) {
  if (typeof text !== 'string' || !text.trim()) return null;
  const source = text.trim().replace(/^```[a-zA-Z0-9_-]*\s*/, '').replace(/```\s*$/, '').trim();
  try { return JSON.parse(source); } catch (_) {}
  for (const [open, close] of [['{', '}'], ['[', ']']]) {
    const a = source.indexOf(open), b = source.lastIndexOf(close);
    if (a >= 0 && b > a) {
      try { return JSON.parse(source.slice(a, b + 1)); } catch (_) {}
    }
  }
  return null;
}

// ---------- 提示词构建 ----------
export function buildGateMessages(query) {
  return [
    {role: 'system', content: GATE_SYSTEM},
    {role: 'user', content: `【最近对话】\n${excerpt(query, 1400)}\n\n本轮是否需要检索？只输出 JSON：{"need":true|false}`},
  ];
}

export function buildRewriteMessages(query, withKeywords = true) {
  const tail = withKeywords
    ? '只输出 JSON：{"query":"...","keywords":["..."]}'
    : '只输出 JSON：{"query":"..."}';
  return [
    {role: 'system', content: REWRITE_SYSTEM},
    {role: 'user', content: `【最近对话】\n${excerpt(query, 2400)}\n\n${tail}`},
  ];
}

export function buildExpandMessages(query) {
  return [
    {role: 'system', content: EXPAND_SYSTEM},
    {role: 'user', content: `【最近对话】\n${excerpt(query, 2400)}\n\n只输出 JSON：{"keywords":["..."]}`},
  ];
}

export function buildRerankMessages(query, candidates) {
  const lines = [];
  for (let i = 0; i < candidates.length; i++) {
    const entry = candidates[i].entry ?? candidates[i];
    const keys = Array.isArray(entry.keys) && entry.keys.length ? entry.keys.slice(0, 6).join('、') : '（无）';
    lines.push(`[${i + 1}] ${entry.name || '未命名'}｜关键词：${keys}\n${excerpt(entry.content, 180)}`);
  }
  return [
    {role: 'system', content: RERANK_SYSTEM},
    {role: 'user', content: `【最近对话】\n${excerpt(query, 1200)}\n\n【候选条目】\n${lines.join('\n\n')}\n\n只输出 JSON：{"scores":[{"i":1,"s":8},...]}`},
  ];
}

export function buildDecisionMessages(query, candidates, maxSelect, kind = '世界书条目') {
  const lines = [];
  for (let i = 0; i < candidates.length; i++) {
    const entry = candidates[i].entry ?? candidates[i];
    const keys = Array.isArray(entry.keys) && entry.keys.length ? entry.keys.slice(0, 8).join('、') : '（无）';
    lines.push(`[${i + 1}] ${entry.name || '未命名'}｜关键词：${keys}\n${excerpt(entry.content, 260)}`);
  }
  const user = `【最近对话】\n${excerpt(query, 1600)}\n\n【候选条目】\n${lines.join('\n\n')}\n\n`
    + `请最多选择 ${maxSelect} 条，只输出 JSON：{"activate":[序号,...]}`;
  return [{role: 'system', content: kind === '预设片段' ? PRESET_ROUTE_SYSTEM : ADJUDICATE_SYSTEM}, {role: 'user', content: user}];
}

export function buildConflictMessages(query, items) {
  const lines = [];
  for (let i = 0; i < items.length; i++) {
    const entry = items[i].entry ?? items[i];
    lines.push(`[${i + 1}] ${entry.name || '未命名'}\n${excerpt(entry.content, 240)}`);
  }
  return [
    {role: 'system', content: CONFLICT_SYSTEM},
    {role: 'user', content: `【最近对话】\n${excerpt(query, 1000)}\n\n【将同时注入的条目】\n${lines.join('\n\n')}\n\n只输出 JSON：{"drop":[序号,...]}`},
  ];
}

// ---------- 解析 ----------
export function parseGate(text) {
  const parsed = extractJson(text);
  const value = parsed && typeof parsed === 'object' && !Array.isArray(parsed)
    ? (parsed.need ?? parsed.required ?? parsed.retrieve ?? parsed.activate ?? parsed.value)
    : parsed;
  if (typeof value === 'boolean') return value;
  if (typeof value === 'number') return value !== 0;
  if (typeof value === 'string') {
    const s = value.trim().toLowerCase().replace(/[。.!！]+$/, '');
    if (['true', 'yes', 'y', '1', '是', '需要', 'yes.'].includes(s)) return true;
    if (['false', 'no', 'n', '0', '否', '不需要', '不用'].includes(s)) return false;
  }
  if (parsed == null && typeof text === 'string') {
    // 模型没给 JSON，只回了自然语言：按关键词兜底
    const source = text.trim().toLowerCase();
    if (/(不需要|无需|不用|不必|no\b|false)/.test(source)) return false;
    if (/(需要|有关|相关|yes\b|true)/.test(source)) return true;
  }
  return null;
}

export function parseRewrite(text) {
  const parsed = extractJson(text);
  if (typeof parsed === 'string') return {query: parsed.trim(), keywords: []};
  if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return null;
  const query = [parsed.query, parsed.rewritten, parsed.search, parsed.text].find(v => typeof v === 'string' && v.trim()) || '';
  const keywords = stringList(parsed.keywords ?? parsed.kw ?? parsed.expanded ?? parsed.terms);
  if (!query && !keywords.length) return null;
  return {query: query.trim().slice(0, 300), keywords};
}

export function parseKeywords(text) {
  const parsed = extractJson(text);
  if (Array.isArray(parsed)) return stringList(parsed);
  if (!parsed || typeof parsed !== 'object') return null;
  const raw = parsed.keywords ?? parsed.kw ?? parsed.terms ?? parsed.expanded ?? parsed.query;
  if (Array.isArray(raw)) return stringList(raw);
  if (typeof raw === 'string') return raw.split(/[，,、;；\s]+/).filter(Boolean).slice(0, 12);
  return null;
}

export function parseRerank(text, count) {
  const parsed = extractJson(text);
  if (!parsed) return null;
  const raw = Array.isArray(parsed) ? parsed
    : Array.isArray(parsed.scores) ? parsed.scores
    : Array.isArray(parsed.ranking) ? parsed.ranking
    : Array.isArray(parsed.order) ? parsed.order
    : null;
  if (!raw) return null;
  const scores = new Array(count).fill(null);
  if (raw.every(item => typeof item === 'number')) {
    if (raw.length !== count) return null;
    for (let i = 0; i < count; i++) scores[i] = raw[i];
  } else if (raw.every(item => item && typeof item === 'object')) {
    const isOrder = raw.every(item => Number.isInteger(Number(item)) || Number.isInteger(Number(item?.i ?? item?.index ?? item?.id)));
    if (!raw.some(item => item.s !== undefined || item.score !== undefined)) {
      // order: [3,1,2] 形式（纯数字对象）
      if (!isOrder) return null;
      raw.forEach((item, position) => {
        const n = Number(item.i ?? item.index ?? item.id ?? item);
        if (Number.isInteger(n) && n >= 1 && n <= count) scores[n - 1] = count - position;
      });
      return scores.every(v => v !== null) ? scores : null;
    }
    for (const item of raw) {
      const n = Number(item.i ?? item.index ?? item.id);
      const s = Number(item.s ?? item.score ?? item.value);
      if (!Number.isInteger(n) || n < 1 || n > count || !Number.isFinite(s)) continue;
      scores[n - 1] = Math.max(0, Math.min(10, s));
    }
  } else return null;
  return scores.every(v => v !== null && Number.isFinite(v))
    ? scores.map(v => Math.max(0, Math.min(10, Number(v)))) : null;
}

export function parseDecision(text, count) {
  const parsed = extractJson(text);
  if (Array.isArray(parsed)) return intList(parsed, count);
  if (!parsed || typeof parsed !== 'object') return null;
  const raw = parsed.activate ?? parsed.selected ?? parsed.ids ?? parsed.entries ?? parsed.indices;
  return intList(raw, count);
}

export function parseConflict(text, count) {
  const parsed = extractJson(text);
  if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return null;
  const drop = parsed.drop ?? parsed.remove ?? parsed.discard;
  if (Array.isArray(drop)) return intList(drop, count) ?? [];
  const keep = parsed.keep ?? parsed.retain ?? parsed.activate;
  if (Array.isArray(keep)) {
    const kept = new Set(intList(keep, count) ?? []);
    const out = [];
    for (let i = 0; i < count; i++) if (!kept.has(i)) out.push(i);
    return out;
  }
  return null;
}

// ---------- 调用器 ----------
export function createDecider({sdk, http}) {
  async function chat(settings, messages, maxTokens) {
    if (!hasDecisionConfig(settings)) throw Object.assign(new Error('decision_unavailable'), {code: 'decision_unavailable'});
    if (settings.decisionMode === 'host') {
      if (typeof sdk?.generation?.request !== 'function') {
        throw Object.assign(new Error('generation_unavailable'), {code: 'generation_unavailable'});
      }
      const prompt = messages.map(message => `【${message.role}】\n${message.content}`).join('\n\n');
      const raw = await sdk.generation.request(prompt, `vector-decision-${Date.now().toString(36)}`);
      const text = typeof raw === 'string' ? raw : extractChatText(raw);
      if (!text) throw Object.assign(new Error('decision_empty'), {code: 'decision_empty'});
      return text;
    }
    return http.chat(settings.decisionUrl, settings.decisionKey, settings.decisionModel, messages, 0, maxTokens);
  }

  const tryCall = async (settings, messages, maxTokens) => {
    try { return await chat(settings, messages, maxTokens); } catch (_) { return null; }
  };

  // 每个能力都吞掉异常：决策失败时静默回退到非决策路径。
  return {
    chat,
    async gate(settings, query) {
      const text = await tryCall(settings, buildGateMessages(query), 40);
      return text == null ? null : parseGate(text);
    },
    async rewrite(settings, query, withKeywords = true) {
      const text = await tryCall(settings, buildRewriteMessages(query, withKeywords), 160);
      if (text == null) return null;
      const parsed = parseRewrite(text);
      if (parsed && !withKeywords) delete parsed.keywords;
      return parsed;
    },
    async expand(settings, query) {
      const text = await tryCall(settings, buildExpandMessages(query), 120);
      return text == null ? null : parseKeywords(text);
    },
    async rerank(settings, query, candidates) {
      if (!candidates.length) return null;
      const text = await tryCall(settings, buildRerankMessages(query, candidates), 300);
      return text == null ? null : parseRerank(text, candidates.length);
    },
    async adjudicate(settings, query, candidates, maxSelect, kind = '世界书条目') {
      if (!candidates.length) return null;
      const text = await tryCall(settings, buildDecisionMessages(query, candidates, maxSelect, kind), 160);
      if (text == null) return null;
      const picked = parseDecision(text, candidates.length);
      if (!picked) return null;
      return picked.slice(0, maxSelect).map(index => candidates[index]).filter(Boolean);
    },
    async conflict(settings, query, items) {
      if (items.length < 2) return [];
      const text = await tryCall(settings, buildConflictMessages(query, items), 120);
      return text == null ? null : parseConflict(text, items.length);
    },
  };
}

// 兼容旧调用：直接问一次「激活哪些候选」。
export async function askDecision(http, settings, query, candidates) {
  const messages = buildDecisionMessages(query, candidates, settings.decisionMax);
  const text = await http.chat(settings.decisionUrl, settings.decisionKey, settings.decisionModel, messages, 0);
  const picked = parseDecision(text, candidates.length);
  if (!picked) throw Object.assign(new Error('decision_unparsed'), {code: 'decision_unparsed'});
  return picked.slice(0, settings.decisionMax).map(index => candidates[index]).filter(Boolean);
}
