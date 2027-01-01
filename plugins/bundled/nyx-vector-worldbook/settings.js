// 设置默认值与归一化：所有字段在插件内再兜底一次，避免宿主未填默认值时出现 undefined。
export const DEFAULTS = Object.freeze({
  enabled: true,
  // 世界书条目选择范围
  entryScope: 'auto', // auto | vectorized | tag | disabled | nonConstant
  autoMarkTagged: true, // 名字带 [向量] 的条目自动写入 compatibility.vectorized
  // 向量化模型（Embedding）
  embeddingProtocol: 'openai', // openai | gemini | local
  embeddingUrl: 'https://api.openai.com/v1/embeddings',
  embeddingKey: '',
  embeddingModel: 'text-embedding-3-small',
  embeddingDimensions: 0, // 0 = 模型默认；local 时 0 → 256
  minSimilarity: 0.35,
  topK: 4,
  queryMessages: 2,
  maxCharacters: 2000,
  keywordFallback: true,
  // 决策模型
  decisionEnabled: false,
  decisionMode: 'custom', // custom | host
  decisionUrl: '',
  decisionKey: '',
  decisionModel: '',
  decisionMax: 4,
  decisionStandalone: false,
  decisionGate: false,
  decisionRewrite: false,
  decisionExpand: false,
  decisionRerank: false,
  decisionConflict: false,
  decisionPresetRoute: false,
  // 预设向量化
  presetEnabled: true,
  presetScope: 'disabled', // disabled | tag
  presetTopK: 3,
  presetMinSimilarity: 0.4,
  presetMaxCharacters: 3000,
  presetOrder: 120,
  presetDepth: 4,
  rebuildToken: '',
});

const clamp = (value, fallback, lo, hi) => {
  const n = Number(value);
  if (!Number.isFinite(n)) return fallback;
  return Math.min(hi, Math.max(lo, n));
};

const PROTOCOLS = ['openai', 'gemini', 'local'];
const DECISION_MODES = ['custom', 'host'];
const PRESET_SCOPES = ['disabled', 'tag'];
const ENTRY_SCOPES = ['auto', 'vectorized', 'tag', 'disabled', 'nonConstant'];
const canonical = (value, allowed, fallback) => {
  const raw = String(value ?? '').trim();
  const hit = allowed.find(item => item.toLowerCase() === raw.toLowerCase());
  return hit ?? fallback;
};

export function normalizeSettings(raw) {
  const s = {...DEFAULTS, ...(raw && typeof raw === 'object' ? raw : {})};
  const protocol = canonical(s.embeddingProtocol, PROTOCOLS, DEFAULTS.embeddingProtocol);
  const mode = canonical(s.decisionMode, DECISION_MODES, DEFAULTS.decisionMode);
  const scope = canonical(s.presetScope, PRESET_SCOPES, DEFAULTS.presetScope);
  const entryScope = canonical(s.entryScope, ENTRY_SCOPES, DEFAULTS.entryScope);
  return {
    enabled: s.enabled !== false,
    entryScope,
    autoMarkTagged: s.autoMarkTagged !== false,
    embeddingProtocol: PROTOCOLS.includes(protocol) ? protocol : DEFAULTS.embeddingProtocol,
    embeddingUrl: String(s.embeddingUrl ?? '').trim(),
    embeddingKey: String(s.embeddingKey ?? '').trim(),
    embeddingModel: String(s.embeddingModel ?? '').trim(),
    embeddingDimensions: Math.round(clamp(s.embeddingDimensions, 0, 0, 4096)),
    minSimilarity: clamp(s.minSimilarity, DEFAULTS.minSimilarity, 0, 1),
    topK: Math.round(clamp(s.topK, DEFAULTS.topK, 1, 32)),
    queryMessages: Math.round(clamp(s.queryMessages, DEFAULTS.queryMessages, 0, 20)),
    maxCharacters: Math.round(clamp(s.maxCharacters, DEFAULTS.maxCharacters, 0, 20000)),
    keywordFallback: s.keywordFallback !== false,
    decisionEnabled: s.decisionEnabled === true,
    decisionMode: DECISION_MODES.includes(mode) ? mode : DEFAULTS.decisionMode,
    decisionUrl: String(s.decisionUrl ?? '').trim(),
    decisionKey: String(s.decisionKey ?? '').trim(),
    decisionModel: String(s.decisionModel ?? '').trim(),
    decisionMax: Math.round(clamp(s.decisionMax, DEFAULTS.decisionMax, 1, 16)),
    decisionStandalone: s.decisionStandalone === true,
    decisionGate: s.decisionGate === true,
    decisionRewrite: s.decisionRewrite === true,
    decisionExpand: s.decisionExpand === true,
    decisionRerank: s.decisionRerank === true,
    decisionConflict: s.decisionConflict === true,
    decisionPresetRoute: s.decisionPresetRoute === true,
    presetEnabled: s.presetEnabled !== false,
    presetScope: PRESET_SCOPES.includes(scope) ? scope : DEFAULTS.presetScope,
    presetTopK: Math.round(clamp(s.presetTopK, DEFAULTS.presetTopK, 1, 32)),
    presetMinSimilarity: clamp(s.presetMinSimilarity, DEFAULTS.presetMinSimilarity, 0, 1),
    presetMaxCharacters: Math.round(clamp(s.presetMaxCharacters, DEFAULTS.presetMaxCharacters, 0, 20000)),
    presetOrder: Math.round(clamp(s.presetOrder, DEFAULTS.presetOrder, 0, 9999)),
    presetDepth: Math.round(clamp(s.presetDepth, DEFAULTS.presetDepth, 0, 999)),
    rebuildToken: String(s.rebuildToken ?? ''),
  };
}

// local 协议永远可用；openai / gemini 需要地址与模型名。
export const hasEmbeddingConfig = s =>
  s.embeddingProtocol === 'local' || (!!s.embeddingUrl && !!s.embeddingModel);

// 决策模型可用：custom 需要地址 + 模型；host 复用宿主当前模型通道。
export const hasDecisionConfig = s =>
  s.decisionEnabled === true &&
  (s.decisionMode === 'host' || (!!s.decisionUrl && !!s.decisionModel));

export const localDimensions = s => (s.embeddingDimensions > 0 ? s.embeddingDimensions : 256);

export const embeddingSpace = s => {
  if (s.embeddingProtocol === 'local') return `local|${localDimensions(s)}`;
  return `${s.embeddingProtocol}|${s.embeddingUrl}|${s.embeddingModel}|${s.embeddingDimensions || 0}`;
};
