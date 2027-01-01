// 按模型 ID、供应商名与接口地址智能识别模型能力类别（聊天 / 语音 / 语音识别 / 生图 / 向量化 / 决策），供添加列表标注与筛选。

enum ModelCapability { chat, tts, asr, image, embedding, decision }

extension ModelCapabilityText on ModelCapability {
  String get labelZh => switch (this) {
    ModelCapability.chat => '聊天',
    ModelCapability.tts => '语音',
    ModelCapability.asr => '语音识别',
    ModelCapability.image => '生图',
    ModelCapability.embedding => '向量化',
    ModelCapability.decision => '决策',
  };

  String get labelEn => switch (this) {
    ModelCapability.chat => 'Chat',
    ModelCapability.tts => 'Speech',
    ModelCapability.asr => 'Speech-to-Text',
    ModelCapability.image => 'Image',
    ModelCapability.embedding => 'Embedding',
    ModelCapability.decision => 'Decision',
  };

  /// 与用途分配页的排序保持一致。
  int get order => switch (this) {
    ModelCapability.chat => 0,
    ModelCapability.tts => 1,
    ModelCapability.asr => 2,
    ModelCapability.image => 3,
    ModelCapability.embedding => 4,
    ModelCapability.decision => 5,
  };
}

abstract final class ModelCapabilityClassifier {
  static final _embedding = RegExp(
    r'(embed|embedding|bge-|bge_|m3e|gte-|nomic-embed|jina-embed|jina-clip|voyage|text-similarity|text-search)',
    caseSensitive: false,
  );
  static final _decision = RegExp(
    r'(rerank|reranker|moderation|guard|classifier|decision|reward|critic|safety-?model)',
    caseSensitive: false,
  );
  static final _image = RegExp(
    r'(dall-?e|gpt-image|imagen|flux|stable-diffusion|sdxl|sd3|midjourney|seedream|cogview|kolors|wanx|qwen-image|text-to-image|image-gen|image-edit|nano-banana|-image-|-image$|image-preview|grok-.*image|recraft|ideogram|playground-v)',
    caseSensitive: false,
  );
  static final _asr = RegExp(
    r'(whisper|transcribe|transcription|speech-to-text|-asr|paraformer|sensevoice|fun-asr|stt|realtime-?audio|audio-transcri|listen-?model)',
    caseSensitive: false,
  );
  static final _tts = RegExp(
    r'(tts|text-to-speech|gpt-4o-.*-tts|speech-0|cosyvoice|chattts|fish-speech|elevenlabs|mega-tts|paddle-tts|index-tts|f5-tts|voice-design|audio-speech|voice-preview|microsoft/speech|azure.*speech|minimax.*speech|speech-\d)',
    caseSensitive: false,
  );
  static final _chat = RegExp(
    r'(chat|gpt|claude|gemini|deepseek|qwen|llama|mistral|mixtral|glm|kimi|moonshot|doubao|grok|yi-|ernie|hunyuan|step-|minimax-text|phi-|gemma|o1|o3|o4|r1|reasoner|instruct|sonnet|opus|haiku|flash|pro|turbo|nova|command|jamba|mercury|hermes|dolphin)',
    caseSensitive: false,
  );

  /// 返回按展示顺序排列的类别集合；无法识别时按聊天模型处理。
  static Set<ModelCapability> classify(
    String modelId, {
    String providerName = '',
    String baseUrl = '',
  }) {
    final id = modelId.trim().toLowerCase();
    // OpenRouter 等聚合前缀（openai/gpt-4o 之类）不改变模型本身的类别判断。
    final name = id.contains('/') ? id.substring(id.lastIndexOf('/') + 1) : id;
    final caps = <ModelCapability>{};
    if (_embedding.hasMatch(id)) caps.add(ModelCapability.embedding);
    if (_decision.hasMatch(id)) caps.add(ModelCapability.decision);
    if (_image.hasMatch(id)) caps.add(ModelCapability.image);
    if (_asr.hasMatch(id)) caps.add(ModelCapability.asr);
    if (!_asr.hasMatch(id) && _tts.hasMatch(id)) caps.add(ModelCapability.tts);
    if (caps.isEmpty) caps.add(ModelCapability.chat);
    // 同一模型可同时具备聊天与视觉/音频扩写能力时，仅在无其他类别时补聊天。
    if (caps.length > 1 &&
        caps.any((c) => c != ModelCapability.chat) &&
        _chat.hasMatch(name) &&
        (name.contains('audio') && !name.contains('tts') && !_asr.hasMatch(name))) {
      caps.add(ModelCapability.chat);
    }
    return caps;
  }

  static List<ModelCapability> ordered(Iterable<ModelCapability> caps) {
    final list = caps.toSet().toList()
      ..sort((a, b) => a.order.compareTo(b.order));
    return list;
  }

  static bool isEmbeddingLike(String modelId) =>
      classify(modelId).contains(ModelCapability.embedding);
}
