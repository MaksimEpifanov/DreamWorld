import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/image_utils.dart';
import '../models/conversation.dart';
import '../models/match.dart';
import '../models/message.dart';
import '../models/photo_album.dart';
import '../models/profile.dart';
import '../models/relationship_status.dart';
import '../repositories/chat_repository.dart';
import '../repositories/firestore_chat_repository.dart';
import '../repositories/firestore_profile_repository.dart';
import '../repositories/match_repository.dart';
import '../repositories/mock_chat_repository.dart';
import '../repositories/mock_match_repository.dart';
import '../repositories/mock_profile_repository.dart';
import '../repositories/profile_photos_repository.dart';
import '../repositories/profile_repository.dart';
import '../repositories/relationship_status_repository.dart';
import '../services/ai_service.dart';
import '../services/call_service.dart';
import '../services/firebase_bootstrap.dart';
import '../services/mock_realtime_service.dart';
import '../services/ai_assistant_service.dart';
import '../services/free_translation_service.dart';
import '../services/groq_ai_assistant_service.dart';
import '../services/http_transcription_service.dart';
import '../services/notification_service.dart';
import '../services/realtime_service.dart';
import '../services/scoring_service.dart';
import '../services/transcription_service.dart';
import '../services/translation_service.dart';
import '../services/user_code.dart';
import 'auth_providers.dart';

/// Идентификатор текущего пользователя: Firebase UID или мок-идентификатор.
final Provider<String> currentUserIdProvider = Provider<String>((Ref ref) {
  final String? uid = ref.watch(currentUserFromAuthProvider)?.id;
  return uid ?? MockProfileRepository.defaultCurrentUserId;
});

/// Шина реалтайм-событий.
///
/// TODO(A7): заменить на `SupabaseRealtimeService` при подключении бэкенда.
final Provider<RealtimeService> realtimeServiceProvider =
    Provider<RealtimeService>((Ref ref) {
      final MockRealtimeService service = MockRealtimeService();
      ref.onDispose(service.dispose);
      return service;
    });

/// ИИ-сервис (совместимость, темы, перевод).
///
/// TODO(A7): заменить на реальный провайдер без правок UI.
final Provider<ScoringService> scoringServiceProvider =
    Provider<ScoringService>((Ref ref) => const ScoringService());

final Provider<AiService> aiServiceProvider = Provider<AiService>(
  (Ref ref) => ref.watch(scoringServiceProvider),
);

/// Единый ИИ-помощник (MVP: Groq/OpenAI-compatible, сменяемый).
final Provider<AiAssistantService> aiAssistantServiceProvider =
    Provider<AiAssistantService>((Ref ref) => GroqAiAssistantService());

/// Сервис автоперевода.
final Provider<TranslationService> translationServiceProvider =
    Provider<TranslationService>(
  (Ref ref) {
    final AiAssistantService assistant = ref.watch(aiAssistantServiceProvider);
    if (assistant is TranslationService) return assistant as TranslationService;
    return FreeTranslationService();
  },
);

/// Сервис расшифровки голосовых сообщений.
final Provider<TranscriptionService> transcriptionServiceProvider =
    Provider<TranscriptionService>(
  (Ref ref) {
    final AiAssistantService assistant = ref.watch(aiAssistantServiceProvider);
    if (assistant is TranscriptionService) {
      return assistant as TranscriptionService;
    }
    return HttpTranscriptionService();
  },
);

/// Сервис звонков (Jitsi Meet).
final Provider<CallService> callServiceProvider = Provider<CallService>(
  (Ref ref) => const JitsiCallService(),
);

/// Сервис локальных уведомлений (звук и баннер о новых сообщениях).
final Provider<NotificationService> localNotificationServiceProvider =
    Provider<NotificationService>(
      (Ref ref) => createNotificationService(),
    );

/// Состояние жизненного цикла приложения: передний план или фон.
///
/// Обновляется наблюдателем в [ChatNotificationListener]. Вынесено в провайдер,
/// чтобы уведомления можно было включать только в фоне и тестировать это.
final StateProvider<AppLifecycleState> appLifecycleStateProvider =
    StateProvider<AppLifecycleState>(
      (Ref ref) =>
          WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed,
    );

/// Репозиторий профилей.
final Provider<ProfileRepository> profileRepositoryProvider =
    Provider<ProfileRepository>((Ref ref) {
      final String currentUserId = ref.watch(currentUserIdProvider);
      final RealtimeService realtime = ref.watch(realtimeServiceProvider);
      if (isFirebaseInitialized) {
        final FirestoreProfileRepository repository =
            FirestoreProfileRepository(
              currentUserId: currentUserId,
              realtime: realtime,
            );
        ref.onDispose(repository.dispose);
        return repository;
      }
      final MockProfileRepository repository = MockProfileRepository(
        currentUserId: currentUserId,
        realtime: realtime,
      );
      ref.onDispose(repository.dispose);
      return repository;
    });

/// Репозиторий мэтчей.
final Provider<MatchRepository> matchRepositoryProvider =
    Provider<MatchRepository>((Ref ref) {
      final MockMatchRepository repository = MockMatchRepository(
        profileRepository: ref.watch(profileRepositoryProvider),
        aiService: ref.watch(aiServiceProvider),
        currentUserId: ref.watch(currentUserIdProvider),
        realtime: ref.watch(realtimeServiceProvider),
      );
      ref.onDispose(repository.dispose);
      return repository;
    });

/// Репозиторий чатов.
final Provider<ChatRepository> chatRepositoryProvider =
    Provider<ChatRepository>((Ref ref) {
      final String currentUserId = ref.watch(currentUserIdProvider);
      if (isFirebaseInitialized) {
        final FirestoreChatRepository repository = FirestoreChatRepository(
          currentUserId: currentUserId,
        );
        ref.onDispose(repository.dispose);
        return repository;
      }
      final MockChatRepository repository = MockChatRepository(
        currentUserId: currentUserId,
        realtime: ref.watch(realtimeServiceProvider),
      );
      ref.onDispose(repository.dispose);
      return repository;
    });

/// Поток текущего профиля.
final StreamProvider<Profile?> currentProfileProvider =
    StreamProvider<Profile?>(
      (Ref ref) => ref.watch(profileRepositoryProvider).watchCurrentProfile(),
    );

/// Локальная фототека текущего пользователя.
final Provider<ProfilePhotosRepository> profilePhotosRepositoryProvider =
    Provider<ProfilePhotosRepository>((Ref ref) {
      final LocalProfilePhotosRepository repository =
          LocalProfilePhotosRepository(
            userId: ref.watch(currentUserIdProvider),
          );
      ref.onDispose(repository.dispose);
      return repository;
    });

/// Альбомы с фотографиями текущего пользователя.
final StreamProvider<List<PhotoAlbum>> photoAlbumsProvider =
    StreamProvider<List<PhotoAlbum>>(
      (Ref ref) => ref.watch(profilePhotosRepositoryProvider).watchAlbums(),
    );

/// Идентификатор фото, выбранного главным (аватаром).
final FutureProvider<String?> mainPhotoIdProvider = FutureProvider<String?>((
  Ref ref,
) => ref.watch(profilePhotosRepositoryProvider).getMainPhotoId());

/// data URI главного фото для аватара на всех экранах.
///
/// Сначала берём явно выбранное фото, затем первое загруженное.
final FutureProvider<String?> mainProfilePhotoProvider =
    FutureProvider<String?>((Ref ref) async {
      final ProfilePhotosRepository repository =
          ref.watch(profilePhotosRepositoryProvider);
      final String? mainId = await ref.watch(mainPhotoIdProvider.future);
      if (mainId != null) {
        final AlbumPhoto? main = await repository.findPhoto(mainId);
        if (main != null) return main.dataUri;
      }
      final List<PhotoAlbum> albums = await ref.watch(photoAlbumsProvider.future);
      for (final PhotoAlbum album in albums) {
        if (album.photos.isNotEmpty) return album.photos.first.dataUri;
      }
      return null;
    });

/// Добавляет фото в первый альбом и делает его главным.
Future<void> saveMainProfilePhoto(WidgetRef ref, String dataUri) async {
  final Uint8List? bytes = decodeDataUri(dataUri);
  final Uint8List? compressed = bytes == null ? null : await compressImageBytes(bytes);
  final String photoUri =
      compressed == null ? dataUri : encodeImageToDataUri(compressed);

  final ProfilePhotosRepository repository =
      ref.read(profilePhotosRepositoryProvider);
  final List<PhotoAlbum> albums = await repository.loadAlbums();
  final PhotoAlbum album = albums.isEmpty
      ? await repository.createAlbum('Мои фото')
      : albums.first;
  final List<AlbumPhoto> added = await repository.addPhotos(
    album.id,
    <String>[photoUri],
  );
  if (added.isEmpty) return;
  await repository.setMainPhotoId(added.first.id);
  ref.invalidate(mainPhotoIdProvider);
  ref.invalidate(mainProfilePhotoProvider);
}

/// Ключ `shared_preferences` с отметкой «анкету пропустили».
///
/// Нужен, чтобы не показывать экран создания анкеты повторно тем, кто нажал
/// «Пропустить».
String profileSetupDismissedKey(String userId) =>
    'profile_setup_dismissed_$userId';

/// Заполнена ли анкета текущего пользователя (для редиректа после входа).
///
/// Возвращает `true`, если анкета содержит данные (или пользователь от неё
/// отказался), и `false`, если анкеты ещё нет. Техническая заготовка без
/// интересов и описания считается незаполненной — иначе пользователь не попадёт
/// на экран создания анкеты. Никогда не бросает — при сбое не блокирует вход.
final FutureProvider<bool> hasSavedProfileProvider = FutureProvider<bool>((
  Ref ref,
) async {
  final String uid = ref.watch(currentUserIdProvider);
  final bool isRealUser =
      uid.isNotEmpty && uid != MockProfileRepository.defaultCurrentUserId;
  if (isRealUser) {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(profileSetupDismissedKey(uid)) == true) return true;
    } catch (_) {
      // Локальное хранилище недоступно — продолжаем по анкете.
    }
  }
  try {
    final Profile? profile = await ref
        .watch(profileRepositoryProvider)
        .getCurrentProfile()
        .timeout(const Duration(seconds: 8), onTimeout: () => null);
    if (profile == null) return false;
    if (!isRealUser) return true;
    return profile.hasSetupContent;
  } catch (_) {
    return !isRealUser;
  }
});

/// Гарантирует, что у вошедшего пользователя есть анкета в Firestore.
///
/// Новый аккаунт после регистрации сразу получает профиль с именем из анкеты
/// регистрации, а локальная (старая) анкета синхронизируется с облаком. Без
/// профиля не работают участники планет, поиск по ID и чаты.
final FutureProvider<Profile?> profileBootstrapProvider =
    FutureProvider<Profile?>((Ref ref) async {
      if (!isFirebaseInitialized) return null;
      final String uid = ref.watch(currentUserIdProvider);
      if (uid.isEmpty || uid == MockProfileRepository.defaultCurrentUserId) {
        return null;
      }
      final ProfileRepository repository = ref.watch(profileRepositoryProvider);
      try {
        final Profile? existing = await repository.getCurrentProfile();
        if (existing != null) {
          if (existing.name.trim().isNotEmpty) {
            await repository.saveProfile(existing);
          }
          ref.invalidate(hasSavedProfileProvider);
          return existing;
        }
        final String accountName =
            ref.read(currentUserFromAuthProvider)?.name.trim() ?? '';
        final Profile profile = Profile(
          id: uid,
          name: accountName.isEmpty ? 'Пользователь' : accountName,
          age: 18,
          createdAt: DateTime.now(),
        );
        await repository.saveProfile(profile);
        ref.invalidate(hasSavedProfileProvider);
        return profile;
      } catch (_) {
        return null;
      }
    });

/// Поток каталога реальных профилей.
///
/// Используется подбором, контактами и подсчётом участников планет, поэтому
/// берём с запасом: на бесплатном тарифе это не увеличивает число чтений
/// (слушатель коллекции получает её целиком).
final StreamProvider<List<Profile>> discoveryProfilesProvider =
    StreamProvider<List<Profile>>(
      (Ref ref) => ref
          .watch(profileRepositoryProvider)
          .watchDiscoveryProfiles(limit: 200),
    );

final Provider<AsyncValue<List<ScoredProfile>>>
rankedDiscoveryProfilesProvider = Provider<AsyncValue<List<ScoredProfile>>>((
  Ref ref,
) {
  final AsyncValue<Profile?> meAsync = ref.watch(currentProfileProvider);
  final AsyncValue<List<Profile>> candidatesAsync = ref.watch(
    discoveryProfilesProvider,
  );
  final Object? error = meAsync.error ?? candidatesAsync.error;
  if (error != null) {
    return AsyncValue<List<ScoredProfile>>.error(
      error,
      meAsync.stackTrace ?? candidatesAsync.stackTrace ?? StackTrace.empty,
    );
  }
  if (meAsync.isLoading || candidatesAsync.isLoading) {
    return const AsyncValue<List<ScoredProfile>>.loading();
  }
  final Profile? me = meAsync.valueOrNull;
  if (me == null) {
    return const AsyncValue<List<ScoredProfile>>.data(<ScoredProfile>[]);
  }
  return AsyncValue<List<ScoredProfile>>.data(
    ref
        .watch(scoringServiceProvider)
        .rank(me, candidatesAsync.valueOrNull ?? const <Profile>[]),
  );
});

/// Поиск анкет по публичному ID пользователя (`DW-XXXX-XXXX`).
///
/// Неполный или неизвестный код возвращает пустой список.
final FutureProviderFamily<List<Profile>, String> profileSearchProvider =
    FutureProvider.family<List<Profile>, String>((Ref ref, String query) async {
      final String normalized = UserCode.normalize(query);
      if (normalized.length != UserCode.length) return const <Profile>[];
      try {
        return await ref
            .watch(profileRepositoryProvider)
            .findByUserCode(normalized);
      } catch (_) {
        return const <Profile>[];
      }
    });

/// Анкета другого пользователя по идентификатору (для просмотра профиля).
///
/// Данные берём из живого потока анкет ([discoveryProfilesProvider]), а не
/// одиночным запросом: одиночный `FutureProvider` кэшируется на всю сессию и
/// после заполнения анкеты собеседником экран профиля продолжал показывать
/// устаревшую пустую анкету (только имя и возраст), хотя список контактов
/// обновлялся. Если анкеты нет в потоке (например, он выходит за лимит подбора),
/// дочитываем документ напрямую.
final FutureProviderFamily<Profile?, String> userProfileProvider =
    FutureProvider.family<Profile?, String>((Ref ref, String id) async {
      if (id.isEmpty) return null;
      final List<Profile> live = await ref.watch(
        discoveryProfilesProvider.future,
      );
      for (final Profile profile in live) {
        if (profile.id == id) return profile;
      }
      return ref.watch(profileRepositoryProvider).getProfileById(id);
    });

/// Поток мэтчей.
final StreamProvider<List<Match>> matchesProvider = StreamProvider<List<Match>>(
  (Ref ref) => ref.watch(matchRepositoryProvider).watchMatches(),
);

/// Поток диалогов.
final StreamProvider<List<Conversation>> conversationsProvider =
    StreamProvider<List<Conversation>>(
      (Ref ref) => ref.watch(chatRepositoryProvider).watchConversations(),
    );

/// Поток сообщений диалога.
final StreamProviderFamily<List<Message>, String> messagesProvider =
    StreamProvider.family<List<Message>, String>(
      (Ref ref, String conversationId) =>
          ref.watch(chatRepositoryProvider).watchMessages(conversationId),
    );

/// Процент совместимости текущего пользователя с [other].
final FutureProviderFamily<int, Profile> compatibilityProvider =
    FutureProvider.family<int, Profile>((Ref ref, Profile other) async {
      final Profile? me = await ref
          .watch(profileRepositoryProvider)
          .getCurrentProfile();
      if (me == null) return 0;
      return ref.watch(aiServiceProvider).computeCompatibility(me, other);
    });

/// Репозиторий статуса отношений участников.
final Provider<RelationshipStatusRepository>
relationshipStatusRepositoryProvider = Provider<RelationshipStatusRepository>(
  (Ref ref) => const MockRelationshipStatusRepository(),
);

/// Статус отношений участника по его идентификатору.
final ProviderFamily<RelationshipStatus, String> relationshipStatusProvider =
    Provider.family<RelationshipStatus, String>(
      (Ref ref, String profileId) =>
          ref.watch(relationshipStatusRepositoryProvider).statusFor(profileId),
    );
