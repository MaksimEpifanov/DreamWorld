import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/message.dart';
import '../models/profile.dart';
import 'ai_assistant_cache.dart';
import 'ai_assistant_rate_limiter.dart';
import 'ai_assistant_service.dart';
import 'free_translation_service.dart';
import 'http_transcription_service.dart';
import 'transcription_service.dart';
import 'translation_service.dart';

/// MVP-реализация ИИ-помощника через OpenAI-compatible API.
///
/// По умолчанию настроена на Groq (бесплатный тариф с лимитами).
/// Ключи передаются через dart-define: `AI_ASSISTANT_API_KEY`,
/// `AI_ASSISTANT_BASE_URL`, `AI_ASSISTANT_MODEL`, `AI_ASSISTANT_STT_MODEL`.
class GroqAiAssistantService
    implements AiAssistantService, TranslationService, TranscriptionService {
  GroqAiAssistantService({
    http.Client? client,
    TranslationService? fallbackTranslation,
    TranscriptionService? fallbackTranscription,
    AiAssistantCache? cache,
    AiAssistantRateLimiter? rateLimiter,
    String? apiKey,
    String? baseUrl,
    String? model,
    String? sttModel,
  })  : _client = client ?? http.Client(),
        _fallbackTranslation = fallbackTranslation ?? FreeTranslationService(),
        _fallbackTranscription =
            fallbackTranscription ?? HttpTranscriptionService(),
        _cache = cache ?? AiAssistantCache(),
        _rateLimiter = rateLimiter ?? AiAssistantRateLimiter(),
        _apiKey = apiKey ??
            const String.fromEnvironment('AI_ASSISTANT_API_KEY'),
        _baseUrl = (baseUrl ??
                const String.fromEnvironment(
                  'AI_ASSISTANT_BASE_URL',
                  defaultValue: 'https://api.groq.com/openai/v1',
                ))
            .trim(),
        _model = (model ??
                const String.fromEnvironment(
                  'AI_ASSISTANT_MODEL',
                  defaultValue: 'llama-3.1-8b-instant',
                ))
            .trim(),
        _sttModel = (sttModel ??
                const String.fromEnvironment(
                  'AI_ASSISTANT_STT_MODEL',
                  defaultValue: 'whisper-large-v3-turbo',
                ))
            .trim();

  final http.Client _client;
  final TranslationService _fallbackTranslation;
  final TranscriptionService _fallbackTranscription;
  final AiAssistantCache _cache;
  final AiAssistantRateLimiter _rateLimiter;
  final String _apiKey;
  final String _baseUrl;
  final String _model;
  final String _sttModel;

  bool get _hasKey => _apiKey.trim().isNotEmpty;

  @override
  List<String> get supportedLanguages => _fallbackTranslation.supportedLanguages;

  @override
  String get defaultTargetLanguage => _fallbackTranslation.defaultTargetLanguage;

  @override
  Future<String> translate(
    String text, {
    required String fromLang,
    required String toLang,
  }) async {
    final String trimmed = text.trim();
    if (trimmed.isEmpty) return text;
    if (fromLang.isNotEmpty && fromLang == toLang) return text;

    final String cacheKey = 'tr:$fromLang:$toLang:$trimmed';
    final String? cached = _cache.getText(cacheKey);
    if (cached != null) return cached;

    if (_hasKey && _rateLimiter.tryConsume()) {
      final String prompt =
          'Переведи текст на язык "$toLang". '
          'Если исходный язык указан как "$fromLang", учитывай его; '
          'если указан пустой или auto, определи сам. '
          'Верни только перевод без пояснений.\n\nТекст:\n$trimmed';
      final String? llm = await _chat(
        system:
            'Ты аккуратный переводчик. Сохраняй смысл, тон и имена. Не добавляй комментарии.',
        user: prompt,
        maxTokens: 300,
      );
      if (llm != null && llm.trim().isNotEmpty) {
        final String result = llm.trim();
        _cache.setText(cacheKey, result);
        return result;
      }
    }

    final String fallback = await _fallbackTranslation.translate(
      trimmed,
      fromLang: fromLang,
      toLang: toLang,
    );
    _cache.setText(cacheKey, fallback);
    return fallback;
  }

  @override
  Future<String?> transcribeAudio({
    required String audioUrl,
    String? mimeType,
  }) async {
    if (_hasKey) {
      if (!_rateLimiter.tryConsume()) return null;
      final String? text = await _transcribeWithProvider(
        audioUrl: audioUrl,
        mimeType: mimeType,
      );
      if (text != null && text.trim().isNotEmpty) return text.trim();
    }
    return _fallbackTranscription.transcribeAudio(
      audioUrl: audioUrl,
      mimeType: mimeType,
    );
  }

  @override
  Future<List<String>> suggestReply({
    required List<Message> recentMessages,
    required String currentUserId,
    required AssistantReplyMode mode,
    Profile? me,
    Profile? other,
  }) async {
    final String cacheKey =
        'sr:${mode.name}:$currentUserId:${recentMessages.take(6).map((Message m) => m.id).join(',')}';
    final List<String>? cached = _cache.getList(cacheKey);
    if (cached != null) return cached;

    if (!_hasKey || !_rateLimiter.tryConsume()) {
      return _fallbackSuggestions(mode);
    }

    final String context = recentMessages
        .take(12)
        .map((Message m) {
          final String who = m.senderId == currentUserId ? 'Я' : 'Собеседник';
          final String text = m.text.trim().isNotEmpty
              ? m.text.trim()
              : (m.hasAudio ? '[голосовое сообщение]' : '');
          return '$who: $text';
        })
        .where((String line) => line.trim().isNotEmpty)
        .join('\n');

    final String meName = me?.name.trim().isNotEmpty == true ? me!.name : 'Пользователь';
    final String otherName =
        other?.name.trim().isNotEmpty == true ? other!.name : 'Собеседник';

    final String userPrompt = '''
Режим: ${mode.label}
Я: $meName
Собеседник: $otherName

Контекст чата:
$context

Сгенерируй ровно 3 коротких варианта ответа от моего имени на русском.
Требования:
- уважительно, естественно, без давления;
- без пошлости, манипуляций, просьб денег/личных данных;
- каждый вариант на новой строке;
- без нумерации и без кавычек.
''';

    final String? llm = await _chat(
      system:
          'Ты помощник для знакомств. Помогаешь вести вежливый и безопасный диалог. '
          'Не придумывай факты о пользователе. Не будь навязчивым.',
      user: userPrompt,
      maxTokens: 220,
    );

    final List<String> suggestions = _parseSuggestions(llm);
    final List<String> result =
        suggestions.isEmpty ? _fallbackSuggestions(mode) : suggestions;
    _cache.setList(cacheKey, result);
    return result;
  }

  @override
  Future<ModerationResult> moderate(String text) async {
    final String trimmed = text.trim();
    if (trimmed.isEmpty) return const ModerationResult.allowed();

    final ModerationResult local = _localModeration(trimmed);
    if (!local.allowed) return local;

    if (!_hasKey || !_rateLimiter.tryConsume()) {
      return local;
    }

    final String? llm = await _chat(
      system:
          'Ты модератор чата знакомств. Ответь строго JSON: '
          '{"allowed":true|false,"reason":"...","flags":["..."]}. '
          'Блокируй угрозы, травлю, сексуальные домогательства, мошенничество, '
          'просьбы денег, спам. Обычный дружелюбный флирт разрешён.',
      user: trimmed,
      maxTokens: 120,
    );
    if (llm == null) return local;
    try {
      final String jsonText = _extractJson(llm);
      final Object? decoded = jsonDecode(jsonText);
      if (decoded is! Map<String, dynamic>) return local;
      final bool allowed = decoded['allowed'] == true;
      final String reason = (decoded['reason'] as String?)?.trim() ?? '';
      final Object? flagsRaw = decoded['flags'];
      final List<String> flags = flagsRaw is List
          ? flagsRaw.whereType<String>().map((String e) => e.trim()).where((String e) => e.isNotEmpty).toList()
          : const <String>[];
      if (allowed) return const ModerationResult.allowed();
      return ModerationResult(allowed: false, reason: reason, flags: flags);
    } catch (_) {
      return local;
    }
  }

  Future<String?> _chat({
    required String system,
    required String user,
    required int maxTokens,
  }) async {
    try {
      final Uri uri = Uri.parse('$_baseUrl/chat/completions');
      final http.Response response = await _client
          .post(
            uri,
            headers: <String, String>{
              'Authorization': 'Bearer $_apiKey',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(<String, dynamic>{
              'model': _model,
              'temperature': 0.4,
              'max_tokens': maxTokens,
              'messages': <Map<String, String>>[
                <String, String>{'role': 'system', 'content': system},
                <String, String>{'role': 'user', 'content': user},
              ],
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      final Object? decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) return null;
      final Object? choices = decoded['choices'];
      if (choices is! List || choices.isEmpty) return null;
      final Object? first = choices.first;
      if (first is! Map<String, dynamic>) return null;
      final Object? message = first['message'];
      if (message is! Map<String, dynamic>) return null;
      final Object? content = message['content'];
      if (content is! String) return null;
      return content;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _transcribeWithProvider({
    required String audioUrl,
    String? mimeType,
  }) async {
    final _AudioData? audio = _decodeAudio(audioUrl, mimeType);
    if (audio == null) return null;
    try {
      final Uri uri = Uri.parse('$_baseUrl/audio/transcriptions');
      final http.MultipartRequest request = http.MultipartRequest('POST', uri);
      request.headers['Authorization'] = 'Bearer $_apiKey';
      request.fields['model'] = _sttModel;
      request.fields['response_format'] = 'json';
      request.files.add(
        http.MultipartFile.fromBytes(
          'file',
          audio.bytes,
          filename: 'voice.${audio.extension}',
        ),
      );
      final http.StreamedResponse streamed =
          await _client.send(request).timeout(const Duration(seconds: 45));
      final http.Response response = await http.Response.fromStream(streamed);
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      final Object? decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) return null;
      final Object? text = decoded['text'];
      return text is String ? text : null;
    } catch (_) {
      return null;
    }
  }

  _AudioData? _decodeAudio(String audioUrl, String? mimeType) {
    final String raw = audioUrl.trim();
    if (!raw.startsWith('data:')) return null;
    final int comma = raw.indexOf(',');
    if (comma <= 0) return null;
    final String meta = raw.substring(5, comma);
    final String dataPart = raw.substring(comma + 1);
    final String mediaType = meta.split(';').first.trim();
    if (!meta.contains(';base64')) return null;
    try {
      final List<int> bytes = base64Decode(dataPart);
      if (bytes.isEmpty) return null;
      return _AudioData(
        bytes: bytes,
        mimeType: mimeType ?? (mediaType.isEmpty ? 'audio/webm' : mediaType),
      );
    } catch (_) {
      return null;
    }
  }

  ModerationResult _localModeration(String text) {
    final String lower = text.toLowerCase();
    const List<String> blocked = <String>[
      'убью',
      'убей',
      'ненавижу тебя',
      'переведи деньги',
      'скинь деньги',
      'номер карты',
      'cvv',
      'пароль',
    ];
    for (final String word in blocked) {
      if (lower.contains(word)) {
        return ModerationResult(
          allowed: false,
          reason: 'Сообщение может нарушать правила безопасности.',
          flags: <String>[word],
        );
      }
    }
    return const ModerationResult.allowed();
  }

  List<String> _parseSuggestions(String? raw) {
    if (raw == null) return const <String>[];
    final List<String> lines = raw
        .split('\n')
        .map((String line) => line.trim())
        .where((String line) => line.isNotEmpty)
        .map((String line) => line.replaceFirst(RegExp(r'^[-*\d\.\)\s]+'), '').trim())
        .where((String line) => line.isNotEmpty)
        .toList();
    final List<String> unique = <String>[];
    for (final String line in lines) {
      if (!unique.contains(line)) unique.add(line);
      if (unique.length == 3) break;
    }
    return unique;
  }

  List<String> _fallbackSuggestions(AssistantReplyMode mode) {
    switch (mode) {
      case AssistantReplyMode.acquaintance:
        return const <String>[
          'Привет! Приятно познакомиться. Чем ты сейчас увлекаешься?',
          'Привет! Как прошёл твой день?',
          'Привет! Что тебе нравится делать в свободное время?',
        ];
      case AssistantReplyMode.keepConversation:
        return const <String>[
          'Звучит интересно! Расскажешь об этом чуть подробнее?',
          'А как ты к этому пришёл(ла)?',
          'Класс! А что тебе в этом нравится больше всего?',
        ];
      case AssistantReplyMode.politeExit:
        return const <String>[
          'Было приятно пообщаться, но мне пора. Хорошего дня!',
          'Спасибо за разговор! Давай вернёмся к нему позже.',
          'Мне нужно идти, но было приятно познакомиться.',
        ];
    }
  }

  String _extractJson(String text) {
    final int start = text.indexOf('{');
    final int end = text.lastIndexOf('}');
    if (start >= 0 && end > start) return text.substring(start, end + 1);
    return text;
  }
}

class _AudioData {
  const _AudioData({required this.bytes, required this.mimeType});

  final List<int> bytes;
  final String mimeType;

  String get extension {
    final String lower = mimeType.toLowerCase();
    if (lower.contains('mp4') || lower.contains('m4a') || lower.contains('aac')) {
      return 'm4a';
    }
    if (lower.contains('mpeg') || lower.contains('mp3')) return 'mp3';
    if (lower.contains('wav')) return 'wav';
    if (lower.contains('ogg')) return 'ogg';
    return 'webm';
  }
}
