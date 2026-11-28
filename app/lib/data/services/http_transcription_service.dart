import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'transcription_service.dart';

/// Расшифровка голосовых через Whisper-compatible HTTP API.
///
/// Включается только при явной настройке `STT_API_URL` и `STT_API_KEY`.
/// Без настройки возвращает `null`, чтобы не зависеть от платных/лимитных
/// сервисов по умолчанию.
class HttpTranscriptionService implements TranscriptionService {
  HttpTranscriptionService({
    http.Client? client,
    String? apiUrl,
    String? apiKey,
    String? model,
  })  : _client = client ?? http.Client(),
        _apiUrl = apiUrl ?? const String.fromEnvironment('STT_API_URL'),
        _apiKey = apiKey ?? const String.fromEnvironment('STT_API_KEY'),
        _model = model ??
            const String.fromEnvironment(
              'STT_MODEL',
              defaultValue: 'whisper-large-v3-turbo',
            );

  final http.Client _client;
  final String _apiUrl;
  final String _apiKey;
  final String _model;

  @override
  Future<String?> transcribeAudio({
    required String audioUrl,
    String? mimeType,
  }) async {
    if (_apiKey.trim().isEmpty || _apiUrl.trim().isEmpty) return null;
    final _AudioData? audio = _decodeAudio(audioUrl, mimeType);
    if (audio == null) return null;

    try {
      final Uri uri = Uri.parse(_apiUrl);
      final http.MultipartRequest request = http.MultipartRequest('POST', uri);
      request.headers['Authorization'] = 'Bearer $_apiKey';
      request.fields['model'] = _model;
      request.fields['response_format'] = 'json';
      request.files.add(
        http.MultipartFile.fromBytes(
          'file',
          audio.bytes,
          filename: 'voice.${audio.extension}',
        ),
      );

      final http.StreamedResponse streamed = await _client.send(request).timeout(
            const Duration(seconds: 45),
          );
      final http.Response response = await http.Response.fromStream(streamed);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }
      final Object? decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) return null;
      final Object? text = decoded['text'];
      if (text is! String) return null;
      final String trimmed = text.trim();
      return trimmed.isEmpty ? null : trimmed;
    } catch (_) {
      return null;
    }
  }

  _AudioData? _decodeAudio(String audioUrl, String? mimeType) {
    final String raw = audioUrl.trim();
    if (raw.isEmpty) return null;

    if (raw.startsWith('data:')) {
      final int comma = raw.indexOf(',');
      if (comma <= 0) return null;
      final String meta = raw.substring(5, comma);
      final String dataPart = raw.substring(comma + 1);
      final String mediaType = meta.split(';').first.trim();
      final bool isBase64 = meta.contains(';base64');
      if (!isBase64) return null;
      try {
        final Uint8List bytes = Uint8List.fromList(base64Decode(dataPart));
        if (bytes.isEmpty) return null;
        return _AudioData(
          bytes: bytes,
          mimeType: mimeType ?? (mediaType.isEmpty ? 'audio/webm' : mediaType),
        );
      } catch (_) {
        return null;
      }
    }

    // Поддержка обычного URL не реализована здесь: данные чата хранятся data URI.
    return null;
  }
}

class _AudioData {
  const _AudioData({required this.bytes, required this.mimeType});

  final Uint8List bytes;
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
