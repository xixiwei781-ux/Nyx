// 向量化模型与决策模型的 HTTP 调用：
// - Embedding：openai 兼容 /embeddings、Gemini batchEmbedContents、local 本地哈希向量
// - 决策模型：OpenAI 兼容 /chat/completions（host 模式在 decision.js 里走宿主 generation）
// 宿主 network.request 的返回形态按多种可能兼容：body 字符串 / bodyBytes / data 对象。
import {localEmbed} from './math.js';

function decodeBytes(value) {
  try {
    const bytes = value instanceof Uint8Array ? value : new Uint8Array(value);
    return new TextDecoder('utf-8').decode(bytes);
  } catch (_) { return ''; }
}

export function responseBody(response) {
  if (response == null) return '';
  if (typeof response === 'string') return response;
  if (typeof response.body === 'string') return response.body;
  if (typeof response.text === 'string') return response.text;
  if (Array.isArray(response.bodyBytes) || response.bodyBytes instanceof Uint8Array) return decodeBytes(response.bodyBytes);
  if (Array.isArray(response.bytes) || response.bytes instanceof Uint8Array) return decodeBytes(response.bytes);
  const base64 = typeof response.bodyBase64 === 'string' ? response.bodyBase64
    : typeof response.base64 === 'string' ? response.base64 : '';
  if (base64) {
    try {
      const binary = globalThis.atob(base64);
      const bytes = new Uint8Array(binary.length);
      for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
      return new TextDecoder('utf-8').decode(bytes);
    } catch (_) {}
  }
  if (typeof response.body === 'object' && response.body) return JSON.stringify(response.body);
  if (typeof response.data === 'string') return response.data;
  if (typeof response.data === 'object' && response.data) return JSON.stringify(response.data);
  return '';
}

export function responseStatus(response) {
  if (!response || typeof response !== 'object') return 200;
  const raw = response.status ?? response.statusCode ?? response.code;
  const n = Number(raw);
  return Number.isFinite(n) ? n : 200;
}

export function responseJson(response) {
  const text = responseBody(response);
  if (!text) {
    if (response && typeof response === 'object' && response.data && typeof response.data === 'object') return response.data;
    throw Object.assign(new Error('empty_response'), {code: 'empty_response'});
  }
  try { return JSON.parse(text); }
  catch (_) { throw Object.assign(new Error('invalid_json'), {code: 'invalid_json'}); }
}

function withTimeout(promise, ms) {
  if (!(ms > 0) || typeof setTimeout !== 'function') return promise;
  let timer;
  const guard = new Promise((_, reject) => {
    timer = setTimeout(() => reject(Object.assign(new Error('timeout'), {code: 'timeout'})), ms);
    if (timer && typeof timer.unref === 'function') timer.unref();
  });
  return Promise.race([promise, guard]).finally(() => { if (timer) clearTimeout(timer); });
}

function geminiUrl(settings) {
  const base = settings.embeddingUrl || 'https://generativelanguage.googleapis.com/v1beta';
  const model = settings.embeddingModel;
  let url = base;
  if (url.includes('{model}')) url = url.replace(/\{model\}/g, encodeURIComponent(model));
  else if (!/:batchEmbedContents|:embedContent/.test(url)) {
    url = `${url.replace(/\/+$/, '')}/models/${encodeURIComponent(model)}:batchEmbedContents`;
  }
  if (settings.embeddingKey && !/[?&]key=/.test(url)) url += `${url.includes('?') ? '&' : '?'}key=${encodeURIComponent(settings.embeddingKey)}`;
  return url;
}

function geminiModelName(model) {
  return model.startsWith('models/') ? model : `models/${model}`;
}

export function createHttp(sdk) {
  async function postJson(url, apiKey, payload, timeoutMs = 45000) {
    if (typeof sdk?.network?.request !== 'function') {
      throw Object.assign(new Error('network_unavailable'), {code: 'network_unavailable'});
    }
    const headers = {'Content-Type': 'application/json', 'Accept': 'application/json'};
    if (apiKey) headers.Authorization = `Bearer ${apiKey}`;
    const response = await withTimeout(sdk.network.request({
      url, method: 'POST', headers, body: JSON.stringify(payload), timeoutMs,
    }), timeoutMs);
    const status = responseStatus(response);
    if (status >= 400) {
      const error = new Error(`http_${status}`);
      error.code = 'http_error';
      error.status = status;
      throw error;
    }
    if (response && response.ok === false) {
      const error = new Error('http_failed');
      error.code = 'http_error';
      throw error;
    }
    return responseJson(response);
  }

  // 统一入口：按 settings.embeddingProtocol 选择后端，返回与 inputs 等长的向量数组。
  async function embedWith(settings, inputs) {
    const protocol = settings.embeddingProtocol || 'openai';
    if (protocol === 'local') {
      const dims = settings.embeddingDimensions > 0 ? settings.embeddingDimensions : 256;
      return inputs.map(text => localEmbed(text, dims));
    }
    if (protocol === 'gemini') {
      const dims = settings.embeddingDimensions > 0 ? settings.embeddingDimensions : 0;
      const payload = {
        requests: inputs.map(text => ({
          model: geminiModelName(settings.embeddingModel),
          content: {parts: [{text}]},
          ...(dims ? {outputDimensionality: dims} : {}),
        })),
      };
      const data = await postJson(geminiUrl(settings), '', payload);
      const list = Array.isArray(data?.embeddings) ? data.embeddings
        : Array.isArray(data?.data) ? data.data : null;
      if (!list) throw Object.assign(new Error('embedding_shape'), {code: 'embedding_shape'});
      const values = list.map(item => (Array.isArray(item) ? item : item?.values ?? item?.embedding));
      if (values.length !== inputs.length && values.length) {
        // 有些端点是 1:1 的：返回数不足视为失败，避免错配
        if (values.length < inputs.length) throw Object.assign(new Error('embedding_count'), {code: 'embedding_count'});
      }
      return values.slice(0, inputs.length);
    }
    // openai 兼容
    const body = {model: settings.embeddingModel, input: inputs.length === 1 ? inputs[0] : inputs};
    if (settings.embeddingDimensions > 0) body.dimensions = settings.embeddingDimensions;
    const data = await postJson(settings.embeddingUrl, settings.embeddingKey, body);
    const list = Array.isArray(data?.data) ? data.data
      : Array.isArray(data?.embeddings) ? data.embeddings
      : Array.isArray(data?.embedding) ? [{embedding: data.embedding}]
      : null;
    if (!list) throw Object.assign(new Error('embedding_shape'), {code: 'embedding_shape'});
    const ordered = list.every(item => item && Number.isInteger(item.index))
      ? [...list].sort((a, b) => a.index - b.index)
      : list;
    return ordered.map(item => Array.isArray(item) ? item : item?.embedding);
  }

  async function chat(url, apiKey, model, messages, temperature, maxTokens) {
    const body = {model, messages, temperature, stream: false};
    if (maxTokens > 0) body.max_tokens = maxTokens;
    const data = await postJson(url, apiKey, body, 45000);
    return extractChatText(data);
  }

  return {postJson, embedWith, chat};
}

export function extractChatText(data) {
  if (data == null) return '';
  if (typeof data === 'string') return data;
  const choice = Array.isArray(data.choices) ? data.choices[0] : null;
  const message = choice?.message ?? choice?.delta ?? null;
  let content = message?.content ?? choice?.text ?? data.output_text ?? data.content ?? data.text ?? data.reply ?? '';
  if (Array.isArray(content)) {
    content = content.map(part => typeof part === 'string' ? part : part?.text ?? part?.content ?? '').join('');
  }
  return typeof content === 'string' ? content : '';
}
