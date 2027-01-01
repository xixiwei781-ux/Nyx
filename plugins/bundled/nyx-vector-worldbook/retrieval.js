// 向量索引：世界书与预设片段共用同一套「向量空间」（协议|地址|模型|维度）——
// 换模型/换端点/换维度就是换空间，旧索引整份作废重建（与 Tavo 的 embedding space 规则一致）；
// 条目内容哈希变化即重算；缓存落在插件 storage，每条 int8 量化后 base64。
import {hashText, normalizeVector, encodeVector, cosinePacked} from './math.js';
import {embeddingSpace} from './settings.js';

export const INDEX_KEY = 'vector.index.v1';
export const PRESET_INDEX_KEY = 'vector.preset.index.v1';
const INDEX_VERSION = 2;
const EMBED_BATCH = 12;
const MAX_INDEX_ENTRIES = 800;

// 兼容旧调用：只给 sdk+settings 时读世界书索引。
export async function loadIndex(sdk, settings, key = INDEX_KEY) {
  let parsed = null;
  try {
    const raw = await sdk.storage.get(key);
    parsed = typeof raw === 'string' ? JSON.parse(raw) : raw;
  } catch (_) { parsed = null; }
  const space = embeddingSpace(settings);
  if (!parsed || parsed.v !== INDEX_VERSION || parsed.space !== space ||
      parsed.token !== settings.rebuildToken || !parsed.entries || typeof parsed.entries !== 'object') {
    return {v: INDEX_VERSION, space, token: settings.rebuildToken, entries: {}};
  }
  return parsed;
}

export async function saveIndex(sdk, index, key = INDEX_KEY) {
  try { await sdk.storage.set(key, JSON.stringify(index)); } catch (_) {}
}

export async function embedTexts(http, settings, texts) {
  const vectors = [];
  for (let i = 0; i < texts.length; i += EMBED_BATCH) {
    const chunk = texts.slice(i, i + EMBED_BATCH);
    const raw = await http.embedWith(settings, chunk);
    if (!Array.isArray(raw) || raw.length !== chunk.length) {
      throw Object.assign(new Error('embedding_count'), {code: 'embedding_count'});
    }
    for (const vector of raw) {
      const unit = normalizeVector(vector);
      if (!unit) throw Object.assign(new Error('embedding_invalid'), {code: 'embedding_invalid'});
      vectors.push(unit);
    }
  }
  return vectors;
}

export const queryVector = async (http, settings, text) => {
  const [vector] = await embedTexts(http, settings, [text]);
  return vector;
};

export const entryHash = entry => hashText(`${entry.name}\u0000${entry.keys.join('\u0001')}\u0000${entry.content}`);

// items: [{key, hash, text}]；返回是否有改动。
export async function ensureIndex(http, settings, index, items) {
  const missing = [];
  for (const item of items) {
    const hit = index.entries[item.key];
    if (!hit || hit.h !== item.hash || typeof hit.q !== 'string' || hit.q.length < 4 || !(hit.d > 0)) {
      missing.push(item);
    }
  }
  let changed = false;
  for (let i = 0; i < missing.length; i += EMBED_BATCH) {
    const batch = missing.slice(i, i + EMBED_BATCH);
    const vectors = await embedTexts(http, settings, batch.map(item => item.text));
    for (let j = 0; j < batch.length; j++) {
      index.entries[batch[j].key] = {h: batch[j].hash, d: vectors[j].length, q: encodeVector(vectors[j])};
    }
    changed = true;
  }
  const keys = Object.keys(index.entries);
  if (keys.length > MAX_INDEX_ENTRIES) {
    const keep = new Set(items.map(item => item.key));
    for (const key of keys) if (!keep.has(key)) { delete index.entries[key]; changed = true; }
  }
  return changed;
}

// 世界书条目 → 索引项
export const worldbookItems = entries => entries.map(entry => ({
  key: entry.key, hash: entryHash(entry),
  text: [entry.name, entry.keys.join(', ')].filter(Boolean).join('\n') + '\n' + entry.content.slice(0, 6000),
}));

// 与查询向量的余弦打分（不筛阈值、不截断），交给上层融合/裁决。
export function scoreWithVector(index, items, queryVector) {
  const scored = [];
  for (const entry of items) {
    const hit = index.entries[entry.key];
    if (!hit) continue;
    const cos = cosinePacked(hit.q, hit.d, queryVector);
    if (cos < -0.99) continue;
    scored.push({entry, cos});
  }
  return scored;
}

// 兼容 v1 的召回函数（世界书）
export async function vectorRecall(http, settings, index, entries, query) {
  const qv = await queryVector(http, settings, query);
  return scoreWithVector(index, entries, qv)
    .filter(item => item.cos >= settings.minSimilarity)
    .sort((a, b) => b.cos - a.cos).slice(0, settings.topK)
    .map(item => ({entry: item.entry, score: item.cos}));
}
