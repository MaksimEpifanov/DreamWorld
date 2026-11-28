/// Абстракция расшифровки голосовых сообщений.
abstract interface class TranscriptionService {
  /// Расшифровывает аудио и возвращает текст, либо `null`, если расшифровка
  /// недоступна или не удалась.
  Future<String?> transcribeAudio({
    required String audioUrl,
    String? mimeType,
  });
}
