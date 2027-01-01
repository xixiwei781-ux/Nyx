// 把名字带 [向量] 标记的条目在 Nyx 文档里写成兼容标记（compatibility.vectorized=true, constant=false），
// 让原生/酒馆助手引擎跳过它们、只由本插件召回。官方 APK 没有「向量化」触发选项时，靠这一步落盘。
// 规则（源码核实）：update 是顶层浅合并 patch；entry 必须恰好 27 键、compatibility 恰好 14 键，
// 所以只能在 get 回来的原对象上改字段，不能塞 strategy 等多余键；options 必带 expectedRevision 与 expectedCatalogRevision。
import {collectBookIds, hasEntryTag} from './worldbook.js';

export function needsMark(entry) {
  if (!entry || typeof entry !== 'object') return false;
  if (!hasEntryTag(entry.name)) return false;
  const compatibility = entry.compatibility && typeof entry.compatibility === 'object' ? entry.compatibility : null;
  return !compatibility || compatibility.vectorized !== true || entry.constant === true;
}

export function markEntry(entry) {
  const next = JSON.parse(JSON.stringify(entry));
  next.constant = false;
  if (!next.compatibility || typeof next.compatibility !== 'object') next.compatibility = {};
  next.compatibility.vectorized = true;
  if (typeof next.compatibility.document === 'string' && next.compatibility.document) {
    try {
      const raw = JSON.parse(next.compatibility.document);
      if (raw && typeof raw === 'object') {
        raw.vectorized = true;
        raw.constant = false;
        if (raw.extensions && typeof raw.extensions === 'object') raw.extensions.vectorized = true;
        next.compatibility.document = JSON.stringify(raw);
      }
    } catch (_) {}
  }
  return next;
}

export function patchEntries(entries) {
  let changed = 0;
  const next = entries.map(entry => {
    if (!needsMark(entry)) return entry;
    changed++;
    return markEntry(entry);
  });
  return {changed, entries: next};
}

const conflictLike = error => /conflict|stale|revision/i.test(String(error?.code || error?.message || error || ''));

// 依次尝试 global → session；只在确实找到且需要修改时才 update，CAS 冲突重试一次。
export async function markTaggedWorldbooks(sdk, selection, check) {
  if (typeof sdk?.resources?.update !== 'function') return 0;
  const ids = collectBookIds(selection);
  let changedBooks = 0;
  for (const id of ids) {
    for (const scope of ['global', 'session']) {
      let doc = null;
      try { doc = await sdk.resources.get('worldbook', id, {scope}); } catch (_) { doc = null; }
      check?.();
      if (!doc || !doc.content || !Array.isArray(doc.content.entries)) continue;
      const first = patchEntries(doc.content.entries);
      if (!first.changed) break; // 找到了文档且无需修改：不再看 session 覆盖
      for (let attempt = 0; attempt < 2; attempt++) {
        let fresh = doc;
        if (attempt > 0) {
          try { fresh = await sdk.resources.get('worldbook', id, {scope}); } catch (_) { fresh = null; }
          check?.();
          if (!fresh || !fresh.content || !Array.isArray(fresh.content.entries)) break;
        }
        const {changed, entries} = patchEntries(fresh.content.entries);
        if (!changed) { changedBooks++; break; }
        try {
          await sdk.resources.update('worldbook', id, {entries}, {
            scope,
            expectedRevision: fresh.content.revision,
            expectedCatalogRevision: fresh.catalogRevision,
          });
          changedBooks++;
          break;
        } catch (error) {
          if (attempt === 0 && conflictLike(error)) continue;
          break;
        }
      }
      break; // 已处理该书的首选 scope
    }
  }
  return changedBooks;
}
