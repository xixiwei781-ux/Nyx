// 读取当前会话绑定的世界书，把条目归一化成插件内部结构；只处理「向量化」条目。
// 原生/酒馆助手引擎会跳过 strategy.type === 'vectorized' 的条目，这里正是补位。
const INJECT_POSITION = {
  beforeCharacter: 'beforePrompt', afterCharacter: 'afterPrompt', atDepth: 'inChat',
  before_character_definition: 'beforePrompt', after_character_definition: 'afterPrompt', at_depth: 'inChat',
  beforeCharacterDefinition: 'beforePrompt', afterCharacterDefinition: 'afterPrompt',
  examplesTop: 'beforePrompt', examplesBottom: 'afterPrompt',
  before_example_messages: 'beforePrompt', after_example_messages: 'afterPrompt',
  beforeAuthorNote: 'beforePrompt', afterAuthorNote: 'afterPrompt', outlet: 'afterPrompt',
  before_author_note: 'beforePrompt', after_author_note: 'afterPrompt',
};
const POSITION_RANK = {beforePrompt: 0, inChat: 1, afterPrompt: 2};

export function injectPosition(entry) {
  const raw = typeof entry?.position === 'string' ? entry.position
    : typeof entry?.position?.type === 'string' ? entry.position.type : '';
  return INJECT_POSITION[raw] ?? 'beforePrompt';
}

function textList(value) {
  if (!Array.isArray(value)) return [];
  return value.filter(item => typeof item === 'string' && item.trim()).map(item => item.trim());
}

export function normalizeEntry(raw, bookId, index) {
  if (!raw || typeof raw !== 'object') return null;
  const compatibility = raw.compatibility && typeof raw.compatibility === 'object' ? raw.compatibility : {};
  const strategy = raw.strategy && typeof raw.strategy === 'object' ? raw.strategy : {};
  const vectorized = compatibility.vectorized === true || raw.vectorized === true || strategy.type === 'vectorized';
  const content = typeof raw.content === 'string' ? raw.content : '';
  const id = typeof raw.id === 'string' && raw.id ? raw.id : `entry-${index}`;
  const keys = textList(raw.keys ?? raw.key ?? strategy.keys);
  const depth = Number.isFinite(Number(raw.depth)) ? Math.max(0, Math.round(Number(raw.depth))) : 4;
  const order = Number.isFinite(Number(raw.order)) ? Number(raw.order) : 100;
  const role = ['system', 'user', 'assistant'].includes(raw.role) ? raw.role : 'system';
  const probabilityRaw = raw.probability && typeof raw.probability === 'object' ? raw.probability.value : raw.probability;
  const probability = Number.isFinite(Number(probabilityRaw)) ? Number(probabilityRaw) : 100;
  return {
    bookId, entryId: id, key: `${bookId}|${id}`,
    name: typeof raw.name === 'string' ? raw.name : '',
    keys, content,
    enabled: raw.enabled !== false && raw.disable !== true,
    constant: raw.constant === true,
    vectorized,
    position: injectPosition(raw), role, depth, order,
    probability: Math.min(100, Math.max(0, probability)),
    index,
  };
}

export function collectBookIds(selection) {
  const s = selection && typeof selection === 'object' ? selection : {};
  const lists = [s.characterAdditionalWorldbookIds, s.defaultWorldbookIds, s.worldbookIds];
  const ids = [];
  if (typeof s.characterWorldbookId === 'string' && s.characterWorldbookId) ids.push(s.characterWorldbookId);
  for (const list of lists) if (Array.isArray(list)) for (const id of list) if (typeof id === 'string' && id) ids.push(id);
  return [...new Set(ids)];
}

export async function loadBooks(sdk, selection) {
  const ids = collectBookIds(selection);
  if (!ids.length) return [];
  const books = [];
  for (const id of ids) {
    let document = null;
    try { document = await sdk.resources.get('worldbook', id, {scope: 'session'}); } catch (_) { document = null; }
    if (!document) continue;
    const content = document.content && typeof document.content === 'object' ? document.content : document;
    const rawEntries = Array.isArray(content.entries) ? content.entries : [];
    const entries = [];
    for (let i = 0; i < rawEntries.length; i++) {
      const entry = normalizeEntry(rawEntries[i], id, i);
      if (entry) entries.push(entry);
    }
    books.push({id, name: typeof content.name === 'string' ? content.name : '', entries});
  }
  return books;
}

export function vectorCandidates(books) {
  const out = [];
  for (const book of books) for (const entry of book.entries) {
    if (entry.enabled && entry.vectorized && entry.content.trim()) out.push(entry);
  }
  return out;
}

export function entryEmbeddingText(entry) {
  const head = [entry.name, entry.keys.join(', ')].filter(Boolean).join('\n');
  const body = entry.content.slice(0, 6000);
  return head ? `${head}\n${body}` : body;
}

export function buildQuery(messages, turn, queryMessages) {
  const visible = (Array.isArray(messages) ? messages : [])
    .filter(message => message && !message.hidden && typeof message.text === 'string' && message.text.trim());
  const parts = [];
  const userText = typeof turn?.userText === 'string' ? turn.userText.trim() : '';
  if (userText) parts.push(userText);
  const limit = Math.max(0, Math.round(Number(queryMessages) || 0));
  let recent = limit > 0 ? visible.slice(-limit) : [];
  for (let i = recent.length - 1; i >= 0; i--) {
    const text = recent[i].text.trim();
    if (text && text !== userText) parts.push(text);
  }
  let query = parts.join('\n');
  if (!query && turn?.generationMode === 'continue') query = visible.slice(-2).map(m => m.text.trim()).join('\n');
  if (query.length > 6000) query = query.slice(-6000);
  return query;
}

export function keywordHits(entries, query) {
  if (!query) return [];
  const haystack = query.toLowerCase();
  const hits = [];
  for (const entry of entries) {
    if (!entry.keys.length) continue;
    const matched = entry.keys.some(key => key && haystack.includes(key.toLowerCase()));
    if (matched) hits.push({entry, score: 0});
  }
  return hits;
}

export function sortForInjection(selected) {
  return [...selected].sort((left, right) => {
    const lp = POSITION_RANK[left.entry.position] ?? 0, rp = POSITION_RANK[right.entry.position] ?? 0;
    if (lp !== rp) return lp - rp;
    if (left.entry.position === 'inChat' && right.entry.position === 'inChat') {
      const ld = left.entry.depth ?? 4, rd = right.entry.depth ?? 4;
      if (ld !== rd) return rd - ld;
    }
    if ((left.entry.order ?? 100) !== (right.entry.order ?? 100)) return (left.entry.order ?? 100) - (right.entry.order ?? 100);
    return (right.score ?? 0) - (left.score ?? 0);
  });
}

export function applyBudget(selected, maxCharacters) {
  if (!(maxCharacters > 0)) return [];
  let used = 0;
  const kept = [];
  for (const item of sortForInjection(selected)) {
    const size = item.entry.content.length + (kept.length ? 1 : 0);
    if (used + size > maxCharacters) continue;
    used += size;
    kept.push(item);
  }
  return sortForInjection(kept);
}

// 混合检索的关键词侧：条目 keys / name 在查询里命中越多，加分越高（0–0.15，封顶）。
export function lexicalBonus(entry, query) {
  if (!query) return 0;
  const haystack = String(query).toLowerCase();
  let matches = 0;
  for (const key of entry.keys ?? []) {
    if (key && haystack.includes(String(key).toLowerCase())) matches++;
  }
  if (entry.name && entry.name.length >= 2 && haystack.includes(entry.name.toLowerCase())) matches++;
  if (!matches) return 0;
  return Math.min(0.15, 0.06 * matches);
}

// 名字里的向量标记：Nyx 0.2.7 的条目编辑页只有「关键词 / 常驻」两种触发，无法给条目打 vectorized 标记，
// 因此插件允许用名字标记 [向量] / 【向量】 / #vec 来指定「这条交给向量召回」。
const ENTRY_VECTOR_TAG = /(\[(?:向量|vec)\]|【(?:向量|vec)】|#(?:向量|vec)\b)/i;
export function hasEntryTag(name) {
  return typeof name === 'string' && ENTRY_VECTOR_TAG.test(name);
}

export function keyHits(entry, query) {
  if (!query) return false;
  const haystack = String(query).toLowerCase();
  return (entry.keys ?? []).some(key => key && haystack.includes(String(key).toLowerCase()));
}

// 按设置选本轮可交给向量召回的条目：
// - auto（默认）：带 vectorized 标记的启用条目 + 名字带 [向量] 标记的条目（启用时需未被关键词/常驻覆盖）
// - vectorized：仅兼容标记（导入的 SillyTavern 世界书带 vectorized:true）
// - tag：仅名字标记
// - disabled：所有停用条目（把「启用词条」关掉即视为向量化，零门槛）
// - nonConstant：所有启用的非常驻条目里关键词未命中的（命中关键词的留给原生/酒馆助手，避免重复注入）
export function selectVectorEntries(books, settings, query) {
  const scope = settings.entryScope || 'auto';
  const out = [];
  for (const book of books) {
    for (const entry of book.entries) {
      if (!entry.content.trim()) continue;
      const tagged = hasEntryTag(entry.name);
      const hit = entry.enabled && (entry.constant === true || keyHits(entry, query));
      let pick = false;
      if (scope === 'vectorized') pick = entry.enabled && entry.vectorized;
      else if (scope === 'tag') pick = tagged && !hit;
      else if (scope === 'disabled') pick = !entry.enabled;
      else if (scope === 'nonConstant') pick = entry.enabled && !hit;
      else {
        if (entry.enabled && entry.vectorized) pick = true;
        else if (tagged && !hit) pick = true;
      }
      if (pick && !entry.vectorized && entry.enabled && hit) pick = false;
      if (pick) out.push(entry);
    }
  }
  return out;
}
