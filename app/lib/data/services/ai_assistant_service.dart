import '../models/message.dart';
import '../models/profile.dart';

/// Результат модерации текста.
class ModerationResult {
  const ModerationResult({
    required this.allowed,
    required this.reason,
    required this.flags,
  });

  const ModerationResult.allowed()
      : allowed = true,
        reason = '',
        flags = const <String>[];

  final bool allowed;
  final String reason;
  final List<String> flags;
}

/// Режим подсказки помощника в беседе.
enum AssistantReplyMode {
  acquaintance('Познакомиться'),
  keepConversation('Поддержать разговор'),
  politeExit('Вежливо завершить');

  const AssistantReplyMode(this.label);

  final String label;
}

/// Единый ИИ-помощник: перевод, расшифровка, подсказки и модерация.
///
/// Реализация должна быть сменяемой; MVP может использовать бесплатного
/// провайдера с лимитами и кэшем.
abstract interface class AiAssistantService {
  Future<String> translate(
    String text, {
    required String fromLang,
    required String toLang,
  });

  Future<String?> transcribeAudio({
    required String audioUrl,
    String? mimeType,
  });

  Future<List<String>> suggestReply({
    required List<Message> recentMessages,
    required String currentUserId,
    required AssistantReplyMode mode,
    Profile? me,
    Profile? other,
  });

  Future<ModerationResult> moderate(String text);
}
