// 纯函数：归一化向量、余弦相似度、内容哈希。索引里只存单位向量，召回时点积即余弦。
export function normalizeVector(input) {
  if (!Array.isArray(input) || !input.length) return null;
  const out = new Array(input.length);
  let sum = 0;
  for (let i = 0; i < input.length; i++) {
    const value = Number(input[i]);
    if (!Number.isFinite(value)) return null;
    out[i] = value;
    sum += value * value;
  }
  if (!(sum > 0)) return null;
  const norm = Math.sqrt(sum);
  const unit = new Array(out.length);
  for (let i = 0; i < out.length; i++) {
    unit[i] = Math.round((out[i] / norm) * 1e4) / 1e4;
  }
  // 再次归一化，抵消四位小数舍入带来的长度漂移
  let again = 0;
  for (let i = 0; i < unit.length; i++) again += unit[i] * unit[i];
  if (!(again > 0)) return null;
  const scale = 1 / Math.sqrt(again);
  for (let i = 0; i < unit.length; i++) unit[i] = Math.round(unit[i] * scale * 1e4) / 1e4;
  return unit;
}

export function cosine(a, b) {
  if (!Array.isArray(a) || !Array.isArray(b) || !a.length || a.length !== b.length) return -1;
  let dot = 0;
  for (let i = 0; i < a.length; i++) {
    const x = a[i], y = b[i];
    if (typeof x !== 'number' || typeof y !== 'number') return -1;
    dot += x * y;
  }
  return dot;
}

export function hashText(text) {
  const source = String(text);
  let h1 = 0x811c9dc5, h2 = 0x9e3779b9;
  for (let i = 0; i < source.length; i++) {
    const code = source.charCodeAt(i);
    h1 = Math.imul(h1 ^ code, 16777619) >>> 0;
    h2 = Math.imul(h2 ^ code, 2246822519) >>> 0;
  }
  return `${h1.toString(16).padStart(8, '0')}${h2.toString(16).padStart(8, '0')}`;
}

// 与酒馆助手一致的键名清洗：只留安全字符，避免注入 key 被宿主拒绝。
export function keyPart(value) {
  const source = String(value);
  const encoded = source.replace(/[^A-Za-z0-9_.:-]/g, character => `_${character.charCodeAt(0).toString(16)}_`);
  let hash = 2166136261;
  for (let index = 0; index < source.length; index++) hash = Math.imul(hash ^ source.charCodeAt(index), 16777619);
  return `${encoded.slice(0, 39)}_${(hash >>> 0).toString(16)}`;
}

// 索引里的向量用 int8 量化 + 自定义 base64 存字符串：1536 维约 2KB，比 JSON 浮点数组小 6 倍。
const B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

export function base64FromBytes(bytes) {
  let out = '';
  for (let i = 0; i < bytes.length; i += 3) {
    const a = bytes[i], b = i + 1 < bytes.length ? bytes[i + 1] : 0, c = i + 2 < bytes.length ? bytes[i + 2] : 0;
    out += B64[a >> 2] + B64[((a & 3) << 4) | (b >> 4)];
    out += i + 1 < bytes.length ? B64[((b & 15) << 2) | (c >> 6)] : '=';
    out += i + 2 < bytes.length ? B64[c & 63] : '=';
  }
  return out;
}

export function bytesFromBase64(text) {
  const clean = String(text).replace(/=+$/, '');
  const out = new Uint8Array(Math.floor(clean.length * 3 / 4));
  let buffer = 0, bits = 0, cursor = 0;
  for (let i = 0; i < clean.length; i++) {
    const value = B64.indexOf(clean[i]);
    if (value < 0) return new Uint8Array(0);
    buffer = (buffer << 6) | value;
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      out[cursor++] = (buffer >> bits) & 0xff;
    }
  }
  return cursor === out.length ? out : out.subarray(0, cursor);
}

export function encodeVector(unit) {
  const bytes = new Uint8Array(unit.length);
  for (let i = 0; i < unit.length; i++) {
    let q = Math.round(unit[i] * 127);
    if (q > 127) q = 127;
    if (q < -127) q = -127;
    bytes[i] = q & 0xff;
  }
  return base64FromBytes(bytes);
}

// 量化向量与单位查询向量的内积≈余弦；长度不符返回 -1。
export function cosinePacked(packed, dimension, query) {
  if (typeof packed !== 'string' || !Array.isArray(query) || query.length !== dimension) return -1;
  const bytes = bytesFromBase64(packed);
  if (bytes.length !== dimension) return -1;
  let dot = 0;
  for (let i = 0; i < dimension; i++) {
    let b = bytes[i];
    if (b > 127) b -= 256;
    dot += (b / 127) * query[i];
  }
  return dot;
}

// ---------- 本地哈希向量（离线回退，不依赖任何接口） ----------
// 字/双字（中文）与词（拉丁）哈希到固定维度，符号随机投影；相似文本的相似度会高于无关文本。
export function fnv1a(text, seed = 0x811c9dc5) {
  let h = seed >>> 0;
  for (let i = 0; i < text.length; i++) h = Math.imul(h ^ text.charCodeAt(i), 16777619) >>> 0;
  return h >>> 0;
}

export function localTokens(text) {
  const source = String(text ?? '').toLowerCase();
  const out = [];
  const cjk = /[\u3400-\u9fff\uf900-\ufaff\u3040-\u30ff\uac00-\ud7af]/;
  let i = 0;
  while (i < source.length) {
    const ch = source[i];
    if (cjk.test(ch)) {
      const start = i;
      while (i < source.length && cjk.test(source[i])) i++;
      const run = source.slice(start, i);
      for (let k = 0; k < run.length; k++) {
        out.push(run[k]);
        if (k + 1 < run.length) out.push(run.slice(k, k + 2));
        if (k + 2 < run.length) out.push(run.slice(k, k + 3));
      }
    } else if (/[a-z0-9]/.test(ch)) {
      const start = i;
      while (i < source.length && /[a-z0-9_'-]/.test(source[i])) i++;
      const word = source.slice(start, i).replace(/^[^a-z0-9]+|[^a-z0-9]+$/g, '');
      if (word.length >= 2) out.push(word);
    } else {
      i++;
    }
  }
  return out;
}

export function localEmbed(text, dimensions = 256) {
  const dim = Math.max(8, Math.min(4096, Math.round(dimensions) || 256));
  const acc = new Float64Array(dim);
  const tokens = localTokens(text);
  for (const token of tokens) {
    const h = fnv1a(token);
    const index = h % dim;
    const sign = (h & 0x80000000) ? -1 : 1;
    const weight = token.length === 1 ? 0.5 : token.length === 2 ? 1 : 1.5;
    acc[index] += sign * weight;
  }
  let sum = 0;
  for (let i = 0; i < dim; i++) sum += acc[i] * acc[i];
  const unit = new Array(dim);
  if (!(sum > 0)) { unit.fill(0); return unit; }
  const norm = Math.sqrt(sum);
  for (let i = 0; i < dim; i++) unit[i] = Math.round((acc[i] / norm) * 1e4) / 1e4;
  return unit;
}
