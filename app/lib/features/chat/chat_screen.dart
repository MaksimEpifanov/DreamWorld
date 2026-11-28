import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/index.dart';
import '../../../core/widgets/index.dart';
import '../../../data/models/index.dart';
import '../../../data/providers/app_providers.dart';
import '../../../data/services/call_service.dart';
import '../../../data/services/ai_assistant_service.dart';
import '../../../data/services/mock_ai_service.dart';
import '../../../data/services/moderation_service.dart';
import '../../../data/services/translation_service.dart';
import '../../../data/services/voice_recorder.dart';
import '../safety/age_safety.dart';
import '../safety/widgets/report_sheet.dart';
import 'widgets/message_bubble.dart';

/// Экран диалога: градиентные пузыри, неоновое поле ввода,
/// перевод сообщений и подсказки тем от ИИ.
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.conversationId});

  final String conversationId;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final MockAiService _aiService = const MockAiService();
  final ModerationService _moderation = const MockModerationService();
  final VoiceRecorderService _voiceRecorder = createVoiceRecorderService();
  final Map<String, String> _translations = <String, String>{};
  String? _translatingMessageId;
  String? _chatTranslationLang;
  bool _translatingAll = false;
  bool _showingTopics = false;
  bool _assistantLoading = false;
  List<String> _suggestedTopics = <String>[];
  bool _isRecordingVoice = false;
  bool _isSendingVoice = false;
  int _recordDurationMs = 0;
  Timer? _recordTimer;

  String? _otherUserId;
  String _otherName = 'Собеседник';
  String? _ageRestriction;

  @override
  void initState() {
    super.initState();
    _loadChatContext();
  }

  Future<void> _loadChatContext() async {
    final String otherId = await _getOtherUserId();
    final Profile? other = await ref
        .read(profileRepositoryProvider)
        .getProfileById(otherId);
    final Profile? me = await ref
        .read(profileRepositoryProvider)
        .getCurrentProfile();
    if (!mounted) return;
    setState(() {
      _otherUserId = otherId;
      _otherName = other?.name ?? 'Собеседник';
      _ageRestriction = (me != null && other != null)
          ? AgeSafety.restrictionReason(myAge: me.age, otherAge: other.age)
          : null;
    });
    await ref.read(chatRepositoryProvider).markAsRead(widget.conversationId);
  }

  @override
  void dispose() {
    _recordTimer?.cancel();
    _voiceRecorder.dispose();
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _sendMessage() async {
    final String text = _textController.text.trim();
    if (text.isEmpty) {
      return;
    }

    if (_ageRestriction != null) {
      _showRestrictionDialog();
      return;
    }

    final ModerationVerdict verdict = _moderation.checkText(text);
    if (verdict.flagged) {
      await _showModerationWarning(verdict);
      return;
    }

    final ModerationResult aiVerdict =
        await ref.read(aiAssistantServiceProvider).moderate(text);
    if (!aiVerdict.allowed) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              aiVerdict.reason.isEmpty
                  ? 'Сообщение не прошло проверку безопасности.'
                  : aiVerdict.reason,
            ),
          ),
        );
      return;
    }

    String sendText = text;
    String? originalText;
    String? translatedTo;
    final String? targetLang = _chatTranslationLang;
    if (targetLang != null) {
      final String translated = await ref
          .read(translationServiceProvider)
          .translate(text, fromLang: '', toLang: targetLang);
      final String trimmed = translated.trim();
      if (trimmed.isNotEmpty && trimmed != text.trim()) {
        sendText = trimmed;
        originalText = text;
        translatedTo = targetLang;
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context)
            ..clearSnackBars()
            ..showSnackBar(
              const SnackBar(
                content: Text(
                  'Не удалось перевести сообщение. Проверьте подключение или попробуйте позже.',
                ),
              ),
            );
        }
      }
    }

    try {
      await ref.read(chatRepositoryProvider).sendMessage(
            widget.conversationId,
            sendText,
            originalText: originalText,
            translatedTo: translatedTo,
          );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          const SnackBar(
            content: Text('Не удалось отправить сообщение. Повторите попытку.'),
          ),
        );
      return;
    }
    _textController.clear();
    setState(() {
      _showingTopics = false;
      _suggestedTopics = <String>[];
    });
    _scrollToBottom();
  }
  Future<void> _toggleVoiceRecording() async {
    if (_isRecordingVoice) {
      await _stopVoiceRecording();
    } else {
      await _startVoiceRecording();
    }
  }

  Future<void> _startVoiceRecording() async {
    if (_ageRestriction != null) {
      _showRestrictionDialog();
      return;
    }
    if (!_voiceRecorder.isSupported) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          const SnackBar(
            content: Text('Запись голоса недоступна на этой платформе.'),
          ),
        );
      return;
    }
    try {
      await _voiceRecorder.start();
    } catch (error) {
      if (!mounted) return;
      final String message = error is VoiceRecorderException
          ? error.message
          : 'Не удалось начать запись голоса.';
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(message)));
      return;
    }
    _recordTimer?.cancel();
    setState(() {
      _isRecordingVoice = true;
      _recordDurationMs = 0;
    });
    _recordTimer = Timer.periodic(const Duration(milliseconds: 200), (Timer t) {
      if (!mounted || !_isRecordingVoice) {
        t.cancel();
        return;
      }
      setState(() => _recordDurationMs += 200);
      if (_recordDurationMs >= 30000) {
        unawaited(_stopVoiceRecording());
      }
    });
  }

  Future<void> _stopVoiceRecording({bool cancel = false}) async {
    _recordTimer?.cancel();
    if (!_isRecordingVoice) return;
    setState(() {
      _isRecordingVoice = false;
    });
    if (cancel) {
      await _voiceRecorder.cancel();
      if (mounted) setState(() => _recordDurationMs = 0);
      return;
    }
    setState(() => _isSendingVoice = true);
    final VoiceRecordResult? result = await _voiceRecorder.stop();
    if (!mounted) return;
    if (result == null || result.bytes.isEmpty) {
      setState(() {
        _isSendingVoice = false;
        _recordDurationMs = 0;
      });
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          const SnackBar(
            content: Text('Не удалось записать голосовое сообщение.'),
          ),
        );
      return;
    }
    final Uint8List bytes = Uint8List.fromList(result.bytes);
    final String dataUri =
        'data:${result.mimeType};base64,${base64Encode(bytes)}';
    // Firestore document limit is 1MB; keep a safe margin for other fields.
    if (dataUri.length > 700 * 1024) {
      setState(() {
        _isSendingVoice = false;
        _recordDurationMs = 0;
      });
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Голосовое сообщение слишком длинное. Запишите короче.',
            ),
          ),
        );
      return;
    }
    try {
      await ref
          .read(chatRepositoryProvider)
          .sendMessage(
            widget.conversationId,
            '',
            audioUrl: dataUri,
            audioDurationMs: result.durationMs,
          );
      if (mounted) {
        setState(() {
          _isSendingVoice = false;
          _recordDurationMs = 0;
        });
        _scrollToBottom();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSendingVoice = false;
        _recordDurationMs = 0;
      });
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Голосовое сообщение не отправлено. Попробуйте ещё раз.',
            ),
          ),
        );
    }
  }

  void _showRestrictionDialog() {
    showDialog<void>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Row(
          children: <Widget>[
            Icon(
              Icons.shield_moon_rounded,
              color: Theme.of(context).colorScheme.secondary,
            ),
            const SizedBox(width: AppSpacing.sm),
            const Expanded(child: Text('Чат ограничен')),
          ],
        ),
        content: Text(
          _ageRestriction ?? '',
          style: AppTextStyles.body(color: AppColors.textSecondary),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Понятно'),
          ),
        ],
      ),
    );
  }

  Future<void> _showModerationWarning(ModerationVerdict verdict) async {
    await showDialog<void>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Row(
          children: <Widget>[
            Icon(
              Icons.report_gmailerrorred_rounded,
              color: Theme.of(context).colorScheme.error,
            ),
            const SizedBox(width: AppSpacing.sm),
            const Expanded(child: Text('Сообщение заблокировано')),
          ],
        ),
        content: Text(
          'ИИ-фильтр обнаружил возможное нарушение правил.\n\n'
          '${verdict.message}\n\n'
          'Отредактируйте сообщение. Повторные нарушения приведут к блокировке.',
          style: AppTextStyles.body(color: AppColors.textSecondary),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Исправить'),
          ),
        ],
      ),
    );
  }

  Future<void> _reportChat() async {
    await showReportSheet(
      context,
      ref,
      targetId: _otherUserId ?? widget.conversationId,
      targetName: _otherName,
      target: ReportTarget.user,
    );
  }

  String _translationKey(String messageId, String lang) => '$messageId::$lang';

  String _activeTranslationLang() {
    return _chatTranslationLang ??
        ref.read(translationServiceProvider).defaultTargetLanguage;
  }

  Future<void> _translateMessage(Message message, {String? toLang}) async {
    final String lang = toLang ?? _activeTranslationLang();
    final String key = _translationKey(message.id, lang);
    if (_translatingMessageId == message.id || _translations.containsKey(key)) {
      return;
    }
    if (message.text.trim().isEmpty) return;
    setState(() => _translatingMessageId = message.id);
    final TranslationService translationService = ref.read(
      translationServiceProvider,
    );
    final String translated = await translationService.translate(
      message.text,
      fromLang: '',
      toLang: lang,
    );
    if (mounted) {
      setState(() {
        _translations[key] = translated;
        _translatingMessageId = null;
      });
    }
  }

  Future<void> _translateAllMessages(
    List<Message> messages,
    String lang,
  ) async {
    if (_translatingAll) return;
    setState(() => _translatingAll = true);
    final TranslationService translationService = ref.read(
      translationServiceProvider,
    );
    for (final Message message in messages) {
      if (!mounted || _chatTranslationLang != lang) break;
      if (message.text.trim().isEmpty) continue;
      final String key = _translationKey(message.id, lang);
      if (_translations.containsKey(key)) continue;
      final String translated = await translationService.translate(
        message.text,
        fromLang: '',
        toLang: lang,
      );
      if (!mounted || _chatTranslationLang != lang) break;
      setState(() => _translations[key] = translated);
    }
    if (mounted) setState(() => _translatingAll = false);
  }

  Future<void> _pickChatTranslationLanguage() async {
    final TranslationService service = ref.read(translationServiceProvider);
    final String? selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      builder: (BuildContext context) {
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Text(
                  'Язык перевода',
                  style: AppTextStyles.title(),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.close_rounded),
                title: const Text('Отключить перевод'),
                onTap: () => Navigator.of(context).pop('__off__'),
              ),
              for (final String code in service.supportedLanguages)
                ListTile(
                  leading: Icon(
                    _chatTranslationLang == code
                        ? Icons.check_circle_rounded
                        : Icons.language_rounded,
                    color: _chatTranslationLang == code
                        ? Theme.of(context).colorScheme.primary
                        : null,
                  ),
                  title: Text(
                    kTranslationLanguageLabels[code] ?? code.toUpperCase(),
                  ),
                  subtitle: Text(code.toUpperCase()),
                  onTap: () => Navigator.of(context).pop(code),
                ),
              const SizedBox(height: AppSpacing.sm),
            ],
          ),
        );
      },
    );
    if (!mounted || selected == null) return;
    if (selected == '__off__') {
      setState(() => _chatTranslationLang = null);
      return;
    }
    setState(() => _chatTranslationLang = selected);
    final List<Message> messages =
        ref.read(messagesProvider(widget.conversationId)).valueOrNull ??
            const <Message>[];
    await _translateAllMessages(messages, selected);
  }

  Future<String?> _transcribeMessage(Message message) async {
    if (!message.hasAudio) return null;
    if (message.hasTranscription) return message.transcription;

    final String? audioUrl = message.audioUrl;
    if (audioUrl == null || audioUrl.trim().isEmpty) return null;

    final String? text = await ref
        .read(transcriptionServiceProvider)
        .transcribeAudio(audioUrl: audioUrl);
    final String? trimmed = text?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;

    await ref.read(chatRepositoryProvider).updateMessageTranscription(
          widget.conversationId,
          message.id,
          trimmed,
        );
    return trimmed;
  }
  Future<void> _openAiAssistant() async {
    if (_assistantLoading) return;
    final AssistantReplyMode? mode = await showModalBottomSheet<AssistantReplyMode>(
      context: context,
      backgroundColor: AppColors.surface,
      builder: (BuildContext context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Text('РР-РїРѕРјРѕС‰РЅРёРє', style: AppTextStyles.title()),
              ),
              for (final AssistantReplyMode m in AssistantReplyMode.values)
                ListTile(
                  leading: const Icon(Icons.auto_awesome_rounded),
                  title: Text(m.label),
                  onTap: () => Navigator.of(context).pop(m),
                ),
              const SizedBox(height: AppSpacing.sm),
            ],
          ),
        );
      },
    );
    if (!mounted || mode == null) return;
    setState(() => _assistantLoading = true);
    try {
      final String otherId = await _getOtherUserId();
      final Profile? me =
          await ref.read(profileRepositoryProvider).getCurrentProfile();
      final Profile? other =
          await ref.read(profileRepositoryProvider).getProfileById(otherId);
      final List<Message> messages =
          ref.read(messagesProvider(widget.conversationId)).valueOrNull ??
              const <Message>[];
      final String currentUserId = ref.read(currentUserIdProvider);
      final List<String> suggestions =
          await ref.read(aiAssistantServiceProvider).suggestReply(
                recentMessages: messages.reversed.take(12).toList().reversed.toList(),
                currentUserId: currentUserId,
                mode: mode,
                me: me,
                other: other,
              );
      if (!mounted) return;
      final String? picked = await showModalBottomSheet<String>(
        context: context,
        backgroundColor: AppColors.surface,
        builder: (BuildContext context) {
          return SafeArea(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(AppSpacing.md),
              children: <Widget>[
                Text('Р’Р°СЂРёР°РЅС‚С‹ РѕС‚РІРµС‚Р°', style: AppTextStyles.title()),
                const SizedBox(height: AppSpacing.sm),
                for (final String suggestion in suggestions)
                  Card(
                    child: ListTile(
                      title: Text(suggestion),
                      onTap: () => Navigator.of(context).pop(suggestion),
                    ),
                  ),
              ],
            ),
          );
        },
      );
      if (picked != null && mounted) {
        _textController.text = picked;
        _textController.selection = TextSelection.fromPosition(
          TextPosition(offset: picked.length),
        );
      }
    } finally {
      if (mounted) setState(() => _assistantLoading = false);
    }
  }
  Future<void> _suggestTopics() async {
    setState(() {
      _showingTopics = true;
      _suggestedTopics = <String>[];
    });
    final Profile? me = await ref
        .read(profileRepositoryProvider)
        .getCurrentProfile();
    final Profile? other = await ref
        .read(profileRepositoryProvider)
        .getProfileById(await _getOtherUserId());
    if (me != null && other != null) {
      final List<String> topics = await _aiService.suggestTopics(me, other);
      if (mounted) {
        setState(() => _suggestedTopics = topics);
      }
    } else if (mounted) {
      setState(() => _suggestedTopics = <String>[]);
    }
  }

  void _openOtherProfile() {
    final String? id = _otherUserId;
    if (id == null) return;
    context.push('/user/$id');
  }

  Future<String> _getOtherUserId() async {
    final Conversation? conversation = await ref
        .read(chatRepositoryProvider)
        .getConversationById(widget.conversationId);
    final String currentUserId = ref.read(currentUserIdProvider);
    if (conversation != null) {
      return conversation.otherParticipantId(currentUserId);
    }
    return currentUserId;
  }

  void _useTopic(String topic) {
    _textController.text = topic;
    setState(() {
      _showingTopics = false;
      _suggestedTopics = <String>[];
    });
    FocusScope.of(context).nextFocus();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  String get _callRoom => 'DreamWorld-${widget.conversationId}';

  String get _myName {
    final String name =
        ref.read(currentProfileProvider).valueOrNull?.name.trim() ?? '';
    return name.isEmpty ? 'Пользователь' : name;
  }

  Future<bool> _startCall({required bool video}) {
    return ref
        .read(callServiceProvider)
        .startCall(room: _callRoom, displayName: _myName, video: video);
  }

  void _openCallSheet() {
    final CallService service = ref.read(callServiceProvider);
    showCallSheet(
      context,
      title: _otherName,
      roomUrl: service.roomUrl(_callRoom),
      onStart: (bool video) => _startCall(video: video),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<List<Message>> messagesAsync = ref.watch(
      messagesProvider(widget.conversationId),
    );
    final String currentUserId = ref.watch(currentUserIdProvider);

    // Пока диалог открыт, новые сообщения сразу считаются прочитанными.
    ref.listen<AsyncValue<List<Message>>>(
      messagesProvider(widget.conversationId),
      (AsyncValue<List<Message>>? previous, AsyncValue<List<Message>> next) {
        if (next.hasValue) {
          ref.read(chatRepositoryProvider).markAsRead(widget.conversationId);
          final String? lang = _chatTranslationLang;
          if (lang != null) {
            _translateAllMessages(next.valueOrNull ?? const <Message>[], lang);
          }
        }
      },
    );

    return Scaffold(
      appBar: NeonAppBar(
        title: _otherName,
        titleWidget: _otherUserId == null
            ? null
            : Tooltip(
                message: 'Открыть профиль',
                child: InkWell(
                  borderRadius: AppRadius.pillAll,
                  onTap: _openOtherProfile,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xs,
                      vertical: AppSpacing.xxs,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            _otherName,
                            style: AppTextStyles.headline(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xxs),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 22,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => context.pop(),
        ),
        actions: <Widget>[
          IconButton(
            tooltip: _chatTranslationLang == null
                ? 'Перевести чат'
                : 'Перевод: ${kTranslationLanguageLabels[_chatTranslationLang] ?? _chatTranslationLang!.toUpperCase()}',
            icon: Icon(
              Icons.translate_rounded,
              color: _chatTranslationLang != null
                  ? Theme.of(context).colorScheme.primary
                  : null,
            ),
            onPressed: _pickChatTranslationLanguage,
          ),
          IconButton(
            tooltip: 'Аудиозвонок',
            icon: const Icon(Icons.call_outlined),
            onPressed: _openCallSheet,
          ),
          IconButton(
            tooltip: 'Видеозвонок',
            icon: const Icon(Icons.videocam_outlined),
            onPressed: _openCallSheet,
          ),
          IconButton(
            tooltip: 'Пожаловаться',
            icon: const Icon(Icons.flag_outlined),
            onPressed: _reportChat,
          ),
          const SizedBox(width: AppSpacing.xs),
        ],
      ),
      body: SafeArea(
        child: ResponsiveContent(
          child: Column(
            children: <Widget>[
              Expanded(
                child: messagesAsync.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (Object error, StackTrace stackTrace) => const Center(
                    child: Text('Не удалось загрузить сообщения'),
                  ),
                  data: (List<Message> messages) {
                    _scrollToBottom();
                    if (messages.isEmpty) {
                      return const _EmptyChat();
                    }
                    return ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.md,
                        AppSpacing.md,
                        AppSpacing.md,
                        AppSpacing.sm,
                      ),
                      itemCount: messages.length,
                      itemBuilder: (BuildContext context, int index) {
                        final Message message = messages[index];
                        final bool isMine = message.senderId == currentUserId;
                        final String activeLang = _activeTranslationLang();
                        final String translationKey =
                            _translationKey(message.id, activeLang);
                        final String? translation =
                            _translations[translationKey];
                        final bool showTranslate =
                            _chatTranslationLang == null &&
                            message.text.trim().isNotEmpty;
                        return _MessageRow(
                              message: message,
                              isMine: isMine,
                              translation: translation,
                              isTranslating:
                                  _translatingMessageId == message.id,
                              onTranslate: showTranslate
                                  ? () => _translateMessage(message)
                                  : null,
                              onTranscribe: message.hasAudio
                                  ? () => _transcribeMessage(message)
                                  : null,
                            )
                            .animate(key: ValueKey<String>(message.id))
                            .fadeIn(duration: 250.ms)
                            .slideY(begin: 0.12, end: 0, curve: Curves.easeOut);
                      },
                    );
                  },
                ),
              ),
              if (_chatTranslationLang != null)
                _TranslationBanner(
                  lang: _chatTranslationLang!,
                  isLoading: _translatingAll,
                  onDisable: () => setState(() => _chatTranslationLang = null),
                  onChange: _pickChatTranslationLanguage,
                ),
              if (_showingTopics && _suggestedTopics.isNotEmpty)
                _TopicPanel(topics: _suggestedTopics, onSelect: _useTopic),
              if (_ageRestriction != null)
                _SafetyBanner(
                  text: _ageRestriction!,
                  onTap: _showRestrictionDialog,
                )
              else
                _InputBar(
                  controller: _textController,
                  onSend: _sendMessage,
                  onSuggest: _suggestTopics,
                  onAssistant: _openAiAssistant,
                  isAssistantLoading: _assistantLoading,
                  isRecording: _isRecordingVoice,
                  isSendingVoice: _isSendingVoice,
                  recordDurationMs: _recordDurationMs,
                  onToggleRecord: _toggleVoiceRecording,
                  onCancelRecord: () => _stopVoiceRecording(cancel: true),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Баннер безопасности вместо поля ввода, когда личный чат ограничен.
class _SafetyBanner extends StatelessWidget {
  const _SafetyBanner({required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.9),
        border: Border(
          top: BorderSide(color: scheme.error.withValues(alpha: 0.5)),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.shield_moon_rounded, color: scheme.error),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              'Личный чат ограничен правилами безопасности',
              style: AppTextStyles.caption(color: AppColors.textSecondary),
            ),
          ),
          TextButton(onPressed: onTap, child: const Text('Почему?')),
        ],
      ),
    );
  }
}

class _EmptyChat extends StatelessWidget {
  const _EmptyChat();

  @override
  Widget build(BuildContext context) {
    final Color primary = Theme.of(context).colorScheme.primary;
    return Center(
      child: Padding(
        padding: AppSpacing.page,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            GlowContainer(
              color: primary,
              glowRadius: 22,
              glowOpacity: 0.45,
              borderColor: primary,
              background: AppColors.surface,
              borderRadius: AppRadius.pillAll,
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Icon(
                Icons.chat_bubble_outline_rounded,
                size: 40,
                color: primary,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              'Пока нет сообщений. Напишите первое!',
              style: AppTextStyles.title(),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _MessageRow extends StatelessWidget {
  const _MessageRow({
    required this.message,
    required this.isMine,
    required this.translation,
    required this.isTranslating,
    required this.onTranslate,
    this.onTranscribe,
  });

  final Message message;
  final bool isMine;
  final String? translation;
  final bool isTranslating;
  final VoidCallback? onTranslate;
  final Future<String?> Function()? onTranscribe;

  @override
  Widget build(BuildContext context) {
    final bool hasText = message.text.trim().isNotEmpty;
    final bool showTranslateButton = hasText && onTranslate != null;
    final bool showTranslation = hasText && translation != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        MessageBubble(
          message: message,
          isMine: isMine,
          onTranscribe: onTranscribe,
        ),
        if (showTranslateButton) ...<Widget>[
          const SizedBox(height: 2),
          Align(
            alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
            child: _TranslateButton(
              isLoading: isTranslating,
              onTap: onTranslate!,
            ),
          ),
        ],
        if (showTranslation)
          Padding(
            padding: EdgeInsets.only(
              left: isMine ? 0 : AppSpacing.xs,
              right: isMine ? AppSpacing.xs : 0,
              bottom: AppSpacing.xs,
            ),
            child: Align(
              alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
              child: _TranslatedText(text: translation!),
            ),
          ),
      ],
    );
  }
}

class _TranslateButton extends StatelessWidget {
  const _TranslateButton({required this.isLoading, required this.onTap});

  final bool isLoading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color accent = Theme.of(context).colorScheme.primary;
    return TextButton.icon(
      onPressed: isLoading ? null : onTap,
      icon: Icon(Icons.translate_rounded, size: 16, color: accent),
      label: Text(
        isLoading ? 'Перевод...' : 'Перевод',
        style: AppTextStyles.caption(color: accent),
      ),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xxs,
        ),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }
}

class _TranslatedText extends StatelessWidget {
  const _TranslatedText({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final Color primary = Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm + 2,
        vertical: AppSpacing.xs + 2,
      ),
      decoration: BoxDecoration(
        color: primary.withValues(alpha: 0.08),
        borderRadius: AppRadius.smAll,
        border: Border(left: BorderSide(color: primary, width: 2)),
      ),
      child: Text(
        text,
        style: AppTextStyles.caption(color: AppColors.textSecondary),
      ),
    );
  }
}

class _TranslationBanner extends StatelessWidget {
  const _TranslationBanner({
    required this.lang,
    required this.isLoading,
    required this.onDisable,
    required this.onChange,
  });

  final String lang;
  final bool isLoading;
  final VoidCallback onDisable;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    final Color primary = Theme.of(context).colorScheme.primary;
    final String label = kTranslationLanguageLabels[lang] ?? lang.toUpperCase();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.9),
        border: Border(
          top: BorderSide(color: primary.withValues(alpha: 0.25)),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.translate_rounded, size: 16, color: primary),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(
              isLoading ? 'Перевод на $label...' : 'Перевод на $label',
              style: AppTextStyles.caption(color: AppColors.textSecondary),
            ),
          ),
          TextButton(
            onPressed: onChange,
            child: const Text('Язык'),
          ),
          TextButton(
            onPressed: onDisable,
            child: const Text('Выкл'),
          ),
        ],
      ),
    );
  }
}

class _TopicPanel extends StatelessWidget {
  const _TopicPanel({required this.topics, required this.onSelect});

  final List<String> topics;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final Color primary = Theme.of(context).colorScheme.primary;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.9),
        border: Border(top: BorderSide(color: primary.withValues(alpha: 0.35))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.lightbulb_rounded, size: 18, color: primary),
              const SizedBox(width: AppSpacing.xs),
              Text('Подсказки тем', style: AppTextStyles.title()),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: <Widget>[
              for (final String topic in topics)
                ActionChip(
                  label: Text(topic),
                  labelStyle: AppTextStyles.caption(
                    color: AppColors.textPrimary,
                  ),
                  backgroundColor: primary.withValues(alpha: 0.12),
                  side: BorderSide(color: primary.withValues(alpha: 0.4)),
                  shape: const RoundedRectangleBorder(
                    borderRadius: AppRadius.pillAll,
                  ),
                  onPressed: () => onSelect(topic),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Нижняя панель ввода: закруглённое поле, смайлики, подсказки и отправка.
class _InputBar extends StatefulWidget {
  const _InputBar({
    required this.controller,
    required this.onSend,
    required this.onSuggest,
    required this.onAssistant,
    required this.isAssistantLoading,
    required this.isRecording,
    required this.isSendingVoice,
    required this.recordDurationMs,
    required this.onToggleRecord,
    required this.onCancelRecord,
  });

  final TextEditingController controller;
  final VoidCallback onSend;
  final VoidCallback onSuggest;
  final VoidCallback onAssistant;
  final bool isAssistantLoading;
  final bool isRecording;
  final bool isSendingVoice;
  final int recordDurationMs;
  final VoidCallback onToggleRecord;
  final VoidCallback onCancelRecord;

  @override
  State<_InputBar> createState() => _InputBarState();
}

class _InputBarState extends State<_InputBar> {
  bool _showEmoji = false;

  void _toggleEmoji() => setState(() => _showEmoji = !_showEmoji);

  void _insertEmoji(String emoji) => insertEmoji(widget.controller, emoji);

  void _handleSend() {
    setState(() => _showEmoji = false);
    widget.onSend();
  }

  String _formatDuration(int ms) {
    final int totalSeconds = (ms / 1000).floor();
    final int minutes = totalSeconds ~/ 60;
    final int seconds = totalSeconds % 60;
    final String mm = minutes.toString().padLeft(2, '0');
    final String ss = seconds.toString().padLeft(2, '0');
    return '$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color primary = scheme.primary;

    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        AppSpacing.md,
      ),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.85),
        border: Border(top: BorderSide(color: primary.withValues(alpha: 0.3))),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (_showEmoji && !widget.isRecording)
            EmojiPicker(onSelected: _insertEmoji),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: AppColors.surfaceElevated,
                    borderRadius: AppRadius.pillAll,
                    border: Border.all(color: primary.withValues(alpha: 0.35)),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.xs,
                  ),
                  child: widget.isRecording
                      ? Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: AppSpacing.sm,
                          ),
                          child: Row(
                            children: <Widget>[
                              Icon(
                                Icons.mic_rounded,
                                color: scheme.error,
                                size: 20,
                              ),
                              const SizedBox(width: AppSpacing.xs),
                              Expanded(
                                child: Text(
                                  'Запись... ${_formatDuration(widget.recordDurationMs)}',
                                  style: AppTextStyles.body(
                                    color: scheme.error,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      : TextField(
                          controller: widget.controller,
                          style: AppTextStyles.body(),
                          cursorColor: primary,
                          decoration: InputDecoration(
                            hintText: 'Введите сообщение...',
                            border: InputBorder.none,
                            isDense: true,
                            filled: false,
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: AppSpacing.sm,
                            ),
                            hintStyle: AppTextStyles.body(
                              color: AppColors.textMuted,
                            ),
                          ),
                          minLines: 1,
                          maxLines: 4,
                          textInputAction: kIsWeb ? TextInputAction.send : null,
                          onEditingComplete: () {},
                          onSubmitted: (_) => _handleSend(),
                        ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              if (widget.isRecording) ...<Widget>[
                _NeonIconButton(
                  icon: Icons.close_rounded,
                  tooltip: 'Отменить запись',
                  onTap: widget.onCancelRecord,
                ),
                const SizedBox(width: AppSpacing.sm),
                _NeonSendButton(onTap: widget.onToggleRecord),
              ] else ...<Widget>[
                _NeonIconButton(
                  icon: Icons.emoji_emotions_outlined,
                  tooltip: 'Смайлики',
                  onTap: _toggleEmoji,
                ),
                const SizedBox(width: AppSpacing.sm),
                _NeonIconButton(
                  icon: Icons.lightbulb_outline_rounded,
                  tooltip: 'РўРµРјС‹ РґР»СЏ СЂР°Р·РіРѕРІРѕСЂР°',
                  onTap: widget.onSuggest,
                ),
                const SizedBox(width: AppSpacing.sm),
                _NeonIconButton(
                  icon: Icons.auto_awesome_rounded,
                  tooltip: 'РР-РїРѕРјРѕС‰РЅРёРє',
                  onTap: widget.isAssistantLoading ? () {} : widget.onAssistant,
                ),
                const SizedBox(width: AppSpacing.sm),                _NeonIconButton(
                  icon: widget.isSendingVoice
                      ? Icons.hourglass_top_rounded
                      : Icons.mic_rounded,
                  tooltip: 'Голосовое сообщение',
                  onTap: widget.isSendingVoice ? () {} : widget.onToggleRecord,
                ),
                const SizedBox(width: AppSpacing.sm),
                _NeonSendButton(onTap: _handleSend),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _NeonIconButton extends StatelessWidget {
  const _NeonIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color primary = Theme.of(context).colorScheme.primary;
    return Tooltip(
      message: tooltip,
      child: GlowContainer(
        color: primary,
        glowRadius: 12,
        glowOpacity: 0.25,
        borderColor: primary.withValues(alpha: 0.4),
        background: AppColors.surfaceElevated,
        borderRadius: AppRadius.pillAll,
        child: IconButton(
          onPressed: onTap,
          icon: Icon(icon, color: primary),
          iconSize: 22,
        ),
      ),
    );
  }
}

class _NeonSendButton extends StatelessWidget {
  const _NeonSendButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: GlowContainer(
        color: scheme.primary,
        glowRadius: 20,
        glowOpacity: 0.6,
        borderColor: scheme.primary,
        background: scheme.primary,
        borderRadius: AppRadius.pillAll,
        padding: const EdgeInsets.all(AppSpacing.sm + 2),
        child: Icon(Icons.send_rounded, color: scheme.onPrimary, size: 24),
      ),
    );
  }
}
