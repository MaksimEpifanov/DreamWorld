import 'dart:convert';

import 'package:http/http.dart' as http;

import 'translation_service.dart';

/// Бесплатный перевод без API-ключа.
///
/// Цепочка fallback: Google GTX, GTX через CORS-прокси, MyMemory.
class FreeTranslationService implements TranslationService {
  FreeTranslationService({http.Client? client})
      : _client = client ?? http.Client();

  final http.Client _client;

  @override
  List<String> get supportedLanguages => const <String>[
        'ru',
        'en',
        'es',
        'de',
        'fr',
        'it',
        'pt',
        'zh',
        'ja',
        'ko',
        'ar',
        'tr',
        'hi',
        'pl',
        'uk',
        'kk',
        'uz',
      ];

  @override
  String get defaultTargetLanguage => 'ru';

  static const Map<String, String> _apiLangCodes = <String, String>{
    'zh': 'zh-CN',
  };

  String _apiCode(String code) => _apiLangCodes[code] ?? code;

  @override
  Future<String> translate(
    String text, {
    required String fromLang,
    required String toLang,
  }) async {
    final String trimmed = text.trim();
    if (trimmed.isEmpty) return text;
    if (fromLang.isNotEmpty && fromLang == toLang) return text;
    if (!supportedLanguages.contains(toLang)) return text;

    final String from = fromLang.isEmpty ? 'auto' : _apiCode(fromLang);
    final String to = _apiCode(toLang);

    final String? gtx = await _translateGtx(trimmed, from: from, to: to);
    if (_valid(gtx, trimmed)) return gtx!.trim();

    final String? proxied = await _translateGtxProxied(trimmed, from: from, to: to);
    if (_valid(proxied, trimmed)) return proxied!.trim();

    final String? memory = await _translateMyMemory(
      trimmed,
      from: fromLang.isEmpty ? 'auto' : fromLang,
      to: toLang,
    );
    if (_valid(memory, trimmed)) return memory!.trim();

    return text;
  }

  bool _valid(String? result, String source) {
    if (result == null) return false;
    final String trimmed = result.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.toUpperCase().contains('MYMEMORY WARNING')) return false;
    if (trimmed.toUpperCase().contains('QUERY LENGTH LIMIT EXCEEDED')) {
      return false;
    }
    return true;
  }

  Uri _gtxUri(String text, {required String from, required String to}) {
    return Uri.https(
      'translate.googleapis.com',
      '/translate_a/single',
      <String, String>{
        'client': 'gtx',
        'sl': from,
        'tl': to,
        'dt': 't',
        'q': text,
      },
    );
  }

  String? _parseGtxBody(String body) {
    final Object? decoded = jsonDecode(body);
    if (decoded is! List || decoded.isEmpty) return null;
    final Object? segments = decoded.first;
    if (segments is! List) return null;
    final StringBuffer buffer = StringBuffer();
    for (final Object? segment in segments) {
      if (segment is List && segment.isNotEmpty && segment.first is String) {
        buffer.write(segment.first as String);
      }
    }
    final String result = buffer.toString().trim();
    return result.isEmpty ? null : result;
  }

  Future<String?> _translateGtx(
    String text, {
    required String from,
    required String to,
  }) async {
    try {
      final http.Response response = await _client
          .get(_gtxUri(text, from: from, to: to))
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      return _parseGtxBody(utf8.decode(response.bodyBytes));
    } catch (_) {
      return null;
    }
  }

  Future<String?> _translateGtxProxied(
    String text, {
    required String from,
    required String to,
  }) async {
    final String target = _gtxUri(text, from: from, to: to).toString();
    final Uri uri = Uri.https(
      'api.allorigins.win',
      '/raw',
      <String, String>{'url': target},
    );
    try {
      final http.Response response =
          await _client.get(uri).timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) return null;
      return _parseGtxBody(utf8.decode(response.bodyBytes));
    } catch (_) {
      return null;
    }
  }

  Future<String?> _translateMyMemory(
    String text, {
    required String from,
    required String to,
  }) async {
    String source = from;
    if (source.isEmpty || source == 'auto') {
      final RegExp cyrillic = RegExp(r'[А-Яа-яЁёІіЇїЄєҐґ]');
      final RegExp latin = RegExp(r'[A-Za-z]');
      if (cyrillic.hasMatch(text)) {
        source = 'ru';
      } else if (latin.hasMatch(text)) {
        source = 'en';
      } else {
        source = 'ru';
      }
    }
    final Uri uri = Uri.https(
      'api.mymemory.translated.net',
      '/get',
      <String, String>{
        'q': text,
        'langpair': '$source|$to',
      },
    );

    try {
      final http.Response response =
          await _client.get(uri).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      final Object? decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) return null;
      final Object? responseData = decoded['responseData'];
      if (responseData is! Map<String, dynamic>) return null;
      final Object? translated = responseData['translatedText'];
      if (translated is! String) return null;
      final String result = translated.trim();
      return _valid(result, text) ? result : null;
    } catch (_) {
      return null;
    }
  }
}
