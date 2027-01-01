// 提示词处理器：每轮生成前装配一次。
// 流程：清上一轮临时注入 → 决策门控 → 查询改写/关键词扩展 → 一次查询向量（世界书+预设共用）
//   → 世界书向量召回（混合加分 → 重排 → 复选 → 冲突消解 → 预算）
//   → 预设停用块向量召回（路由 → 预算）→ prompt.inject 注入；整轮用 turn 快照防换轮/重 roll 残留。
import {normalizeSettings, hasEmbeddingConfig, hasDecisionConfig} from './settings.js';
import {createHttp} from './http.js';
import {loadBooks, selectVectorEntries, buildQuery, keywordHits, applyBudget, lexicalBonus} from './worldbook.js';
import {loadIndex, saveIndex, ensureIndex, worldbookItems, scoreWithVector, queryVector, PRESET_INDEX_KEY} from './retrieval.js';
import {createDecider} from './decision.js';
import {loadPresetSections, presetItems} from './preset.js';
import {markTaggedWorldbooks} from './mark.js';
import {keyPart} from './math.js';

const PREFIX = 'vector-worldbook:';
const PRESET_PREFIX = 'vector-preset:';
const sameTurn = (a, b) => !!a && !!b && a.userText === b.userText &&
  a.generationMode === b.generationMode && a.messageCount === b.messageCount;

export function createVectorProcessor({sdk, isCurrent}) {
  const http = createHttp(sdk);
  const decider = createDecider({sdk, http});
  const ownedKeys = new Set();
  let serial = 0, tail = Promise.resolve();

  const enqueue = work => {
    const run = tail.then(work);
    tail = run.catch(() => {});
    return run;
  };

  async function clear() {
    const keys = [...ownedKeys];
    if (!keys.length) return;
    await Promise.all(keys.map(async key => {
      try { await sdk.prompt.uninject(key); ownedKeys.delete(key); } catch (_) {}
    }));
  }

  async function expand(text) {
    if (typeof text !== 'string' || !text.includes('{{') || typeof sdk.macros?.expand !== 'function') return text;
    try { return await sdk.macros.expand(text); } catch (_) { return text; }
  }

  // 世界书：返回 [{entry, score}]，已排序/裁决/冲突消解/预算前。
  async function pickWorldbook(settings, decision, query, lexicalQuery, qv, entries, check) {
    if (!entries.length) return [];
    if (qv) {
      const index = await loadIndex(sdk, settings);
      const changed = await ensureIndex(http, settings, index, worldbookItems(entries));
      check();
      if (changed) await saveIndex(sdk, index);
      let scored = scoreWithVector(index, entries, qv)
        .filter(item => item.cos >= settings.minSimilarity)
        .map(item => ({entry: item.entry, cos: item.cos, score: item.cos + (settings.keywordFallback ? lexicalBonus(item.entry, lexicalQuery) : 0)}));
      scored.sort((a, b) => b.score - a.score);
      let pool = scored.slice(0, Math.max(settings.topK * 2, settings.topK + 4));
      check();
      if (decision && settings.decisionRerank && pool.length) {
        const scores = await decider.rerank(settings, query, pool);
        if (Array.isArray(scores)) {
          pool = pool.map((item, i) => ({
            ...item,
            score: 0.55 * Math.max(0, Math.min(1, item.cos)) + 0.45 * (scores[i] / 10)
              + (item.score - item.cos),
          }));
          pool.sort((a, b) => b.score - a.score);
        }
        check();
      }
      if (decision) {
        const chosen = await decider.adjudicate(settings, query, pool.slice(0, 12), settings.decisionMax);
        pool = chosen ?? pool.slice(0, settings.topK);
      } else {
        pool = pool.slice(0, settings.topK);
      }
      check();
      if (decision && settings.decisionConflict && pool.length >= 2) {
        const drop = await decider.conflict(settings, query, pool);
        if (Array.isArray(drop) && drop.length) pool = pool.filter((_, i) => !drop.includes(i));
        check();
      }
      return pool;
    }
    // 没有可用向量：决策直选 → 关键词回退
    if (decision && settings.decisionStandalone) {
      const chosen = await decider.adjudicate(settings, query, entries.slice(0, 30).map(entry => ({entry, score: 0})), settings.decisionMax);
      check();
      if (chosen) return chosen;
    }
    if (settings.keywordFallback) {
      const hits = keywordHits(entries, lexicalQuery);
      return hits;
    }
    return [];
  }

  // 预设：返回 [{entry: section, score}]。
  async function pickPreset(settings, decision, query, qv, sections, check) {
    if (!sections.length) return [];
    if (qv) {
      const index = await loadIndex(sdk, settings, PRESET_INDEX_KEY);
      const changed = await ensureIndex(http, settings, index, presetItems(sections));
      check();
      if (changed) await saveIndex(sdk, index, PRESET_INDEX_KEY);
      const scored = scoreWithVector(index, sections, qv)
        .filter(item => item.cos >= settings.presetMinSimilarity)
        .map(item => ({entry: item.entry, cos: item.cos, score: item.cos}))
        .sort((a, b) => b.score - a.score);
      check();
      const pool = scored.slice(0, Math.max(settings.presetTopK * 2, settings.presetTopK + 3));
      if (decision && settings.decisionPresetRoute && pool.length) {
        const maxSelect = Math.max(settings.presetTopK, settings.decisionMax);
        const chosen = await decider.adjudicate(settings, query, pool.slice(0, 30), maxSelect, '预设片段');
        check();
        if (chosen) return chosen;
      }
      return pool.slice(0, settings.presetTopK);
    }
    if (decision && settings.decisionPresetRoute) {
      const maxSelect = Math.max(settings.presetTopK, settings.decisionMax);
      const chosen = await decider.adjudicate(settings, query, sections.slice(0, 40), maxSelect, '预设片段');
      check();
      if (chosen) return chosen;
    }
    return [];
  }

  return {
    clear() { serial++; return enqueue(clear); },
    process(input, guard, signal) {
      const fragments = Array.isArray(input) ? input : input?.fragments ?? [];
      const result = {fragments, unappliedEntryIds: []};
      const mySerial = ++serial;
      return enqueue(async () => {
        const inserted = [];
        const check = () => {
          guard?.();
          if (!isCurrent() || mySerial !== serial || signal?.aborted) throw new Error('stale_context');
        };
        try {
          check();
          await clear();
          check();
          const settings = normalizeSettings(await sdk.settings.read());
          const wantWorldbook = settings.enabled;
          const wantPreset = settings.presetEnabled;
          if (!wantWorldbook && !wantPreset) return result;
          const turn = await sdk.chat.turn();
          if (!turn) return result;
          const [messages, selection] = await Promise.all([
            Promise.resolve(sdk.chat.readMessages(1024)).catch(() => []),
            Promise.resolve(sdk.resources.selection()).catch(() => ({})),
          ]);
          check();
          const query = buildQuery(Array.isArray(messages) ? messages : [], turn, settings.queryMessages);
          if (!query.trim()) return result;

          const decision = hasDecisionConfig(settings);
          // 1) 门控：本轮不需要检索就直接结束（省下 embedding 调用）
          if (decision && settings.decisionGate) {
            const need = await decider.gate(settings, query);
            check();
            if (need === false) return result;
          }
          // 2) 查询改写 / 关键词扩展
          let embedQuery = query;
          let lexicalQuery = query;
          if (decision && (settings.decisionRewrite || settings.decisionExpand)) {
            let keywords = null;
            if (settings.decisionRewrite) {
              const rewritten = await decider.rewrite(settings, query, settings.decisionExpand);
              check();
              if (rewritten) {
                if (rewritten.query) embedQuery = rewritten.query;
                if (Array.isArray(rewritten.keywords) && rewritten.keywords.length) keywords = rewritten.keywords;
              }
            }
            if (settings.decisionExpand && (!keywords || !keywords.length)) {
              keywords = await decider.expand(settings, query);
              check();
            }
            if (Array.isArray(keywords) && keywords.length) {
              lexicalQuery = `${query}\n${keywords.join(' ')}`;
              embedQuery = `${embedQuery}\n${keywords.join(' ')}`;
            }
          }
          // 3) 查询向量：世界书与预设共用一次 embedding 调用
          let qv = null;
          if (hasEmbeddingConfig(settings)) {
            try {
              qv = await queryVector(http, settings, embedQuery.slice(0, 6000));
            } catch (_) { qv = null; }
            check();
          }

          // 4) 世界书
          let worldbookPicked = [];
          if (wantWorldbook) {
            if (settings.autoMarkTagged) {
              try { await markTaggedWorldbooks(sdk, selection, check); } catch (_) {}
              check();
            }
            const books = await loadBooks(sdk, selection);
            check();
            const entries = selectVectorEntries(books, settings, query);
            worldbookPicked = await pickWorldbook(settings, decision, query, lexicalQuery, qv, entries, check);
          }
          // 5) 预设
          let presetPicked = [];
          if (wantPreset) {
            const sections = await loadPresetSections(sdk, settings);
            check();
            presetPicked = await pickPreset(settings, decision, query, qv, sections, check);
          }

          // 6) 概率、预算、注入
          const chosen = worldbookPicked.filter(item => {
            const chance = item.entry.probability ?? 100;
            return chance >= 100 || Math.random() * 100 < chance;
          });
          const kept = applyBudget(chosen, settings.maxCharacters);
          const presetOrdered = [...presetPicked].sort((a, b) => (a.entry.order ?? 100) - (b.entry.order ?? 100));
          const presetKept = [];
          let presetUsed = 0;
          for (const item of presetOrdered) {
            const size = item.entry.content.length + (presetKept.length ? 1 : 0);
            if (presetUsed + size > settings.presetMaxCharacters) continue;
            presetUsed += size;
            presetKept.push(item);
          }
          if (!kept.length && !presetKept.length) return result;
          if (!sameTurn(turn, await sdk.chat.turn())) throw new Error('stale_context');
          check();
          for (const {entry} of kept) {
            const key = `${PREFIX}${keyPart(entry.bookId)}:${keyPart(entry.entryId)}`;
            ownedKeys.add(key);
            inserted.push(key);
            await sdk.prompt.inject({
              key, content: await expand(entry.content), position: entry.position,
              role: entry.position === 'inChat' ? entry.role : 'system',
              depth: entry.depth, order: entry.order, ephemeral: true,
            });
          }
          for (const {entry} of presetKept) {
            const key = `${PRESET_PREFIX}${keyPart(entry.id)}`;
            ownedKeys.add(key);
            inserted.push(key);
            await sdk.prompt.inject({
              key, content: await expand(entry.content), position: 'inChat', role: entry.role,
              depth: settings.presetDepth, order: settings.presetOrder, ephemeral: true,
            });
          }
          check();
          if (!sameTurn(turn, await sdk.chat.turn())) throw new Error('stale_context');
        } catch (_) {
          for (const key of inserted) {
            try { await sdk.prompt.uninject(key); ownedKeys.delete(key); } catch (_) {}
          }
        }
        return result;
      });
    },
  };
}
