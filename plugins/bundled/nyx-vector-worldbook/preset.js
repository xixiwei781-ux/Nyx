// 预设向量化：把当前预设里「已停用」的提示词块做成向量索引，每轮按语义相似度挑选并注入。
// 只接管停用块（启用块由宿主正常注入，避免内容重复）；scope=tag 时只取名字带 [向量]/【向量】/#vec 的块。
import {hashText} from './math.js';

const VECTOR_TAG = /(\[(?:向量|vec)\]|【(?:向量|vec)】|#(?:向量|vec)\b)/i;

export function hasVectorTag(name) {
  return typeof name === 'string' && VECTOR_TAG.test(name);
}

function presetContent(document) {
  if (!document) return null;
  let content = document.content ?? document.preset ?? document;
  if (typeof content === 'string') {
    try { content = JSON.parse(content); } catch (_) { return null; }
  }
  if (!content || typeof content !== 'object') return null;
  // 预设文档可能再包一层 {preset:{...}} 或 contentArchive
  if (Array.isArray(content.prompts)) return content;
  for (const key of ['preset', 'value', 'data', 'document']) {
    const inner = content[key];
    if (inner && typeof inner === 'object' && Array.isArray(inner.prompts)) return inner;
  }
  return content;
}

export function parseSections(rawContent, settings) {
  const content = presetContent(rawContent) ?? {};
  const prompts = Array.isArray(content.prompts) ? content.prompts : [];
  const orders = Array.isArray(content.promptOrders) ? content.promptOrders : [];
  const selected = orders.find(item => item && item.id === content.selectedPromptOrderId)
    ?? orders.find(item => item && item.id === content.defaultPromptOrderId)
    ?? orders[0] ?? null;
  const orderMap = new Map();
  if (selected && Array.isArray(selected.entries)) {
    for (const item of selected.entries) {
      if (item && typeof item.promptId === 'string') orderMap.set(item.promptId, item.enabled !== false);
    }
  }
  const sections = [];
  prompts.forEach((prompt, index) => {
    if (!prompt || typeof prompt !== 'object') return;
    if (typeof prompt.content !== 'string' || !prompt.content.trim()) return;
    if (prompt.marker === true || prompt.slot === 'history') return;
    const inOrder = orderMap.has(prompt.id) ? orderMap.get(prompt.id) : true;
    const active = prompt.enabled !== false && inOrder;
    if (active) return; // 启用块交给宿主，插件只处理停用块
    if (settings.presetScope === 'tag' && !hasVectorTag(prompt.name)) return;
    const id = typeof prompt.id === 'string' && prompt.id ? prompt.id : `prompt-${index}`;
    const order = Number.isFinite(Number(prompt.order)) ? Number(prompt.order) : 100;
    const depth = Number.isFinite(Number(prompt.depth)) ? Number(prompt.depth) : settings.presetDepth;
    sections.push({
      id, key: `prompt:${id}`,
      name: typeof prompt.name === 'string' && prompt.name ? prompt.name : id,
      content: prompt.content,
      keys: [],
      order, depth: settings.presetDepth,
      // 预设块统一作为系统层 inChat 块注入（depth 用插件设置，避免和宿主预设位置冲突）
      position: 'inChat', role: ['user', 'assistant', 'system'].includes(prompt.role) ? prompt.role : 'system',
      enabled: true, vectorized: true,
      promptOrder: order,
    });
  });
  return sections;
}

export async function loadPresetSections(sdk, settings) {
  let document = null;
  try { document = await sdk.resources.currentPreset(); } catch (_) { document = null; }
  const content = presetContent(document);
  if (!content) return [];
  return parseSections(content, settings);
}

export const presetItems = sections => sections.map(section => ({
  key: section.key,
  hash: hashText(`${section.name}\u0000${section.content}`),
  text: `${section.name}\n${section.content.slice(0, 6000)}`,
}));
