import 'dart:async';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_user.dart';
import '../models/discussion_message.dart';
import '../models/map_spot.dart';
import '../models/planet.dart';
import '../models/planet_chat_message.dart';
import '../models/planet_discussion.dart';
import '../models/planet_event.dart';
import '../models/planet_news.dart';
import '../models/profile.dart';
import '../repositories/discussion_photo_repository.dart';
import '../repositories/firebase_discussion_photo_repository.dart';
import '../repositories/firestore_map_repository.dart';
import '../repositories/firestore_planet_chat_repository.dart';
import '../repositories/firestore_planet_discussion_repository.dart';
import '../repositories/firestore_planet_event_repository.dart';
import '../repositories/firestore_spot_report_repository.dart';
import '../repositories/map_repository.dart';
import '../repositories/mock_discussion_photo_repository.dart';
import '../repositories/mock_map_repository.dart';
import '../repositories/mock_news_repository.dart';
import '../repositories/mock_planet_chat_repository.dart';
import '../repositories/mock_planet_discussion_repository.dart';
import '../repositories/mock_planet_event_repository.dart';
import '../repositories/mock_planet_repository.dart';
import '../repositories/mock_spot_report_repository.dart';
import '../repositories/news_repository.dart';
import '../repositories/planet_chat_repository.dart';
import '../repositories/planet_discussion_repository.dart';
import '../repositories/planet_event_repository.dart';
import '../repositories/planet_repository.dart';
import '../repositories/profile_repository.dart';
import '../repositories/remote_news_repository.dart';
import '../repositories/spot_report_repository.dart';
import '../services/firebase_bootstrap.dart';
import 'app_providers.dart';
import 'auth_providers.dart';

/// Репозиторий планет-сообществ.
final Provider<PlanetRepository> planetRepositoryProvider =
    Provider<PlanetRepository>((Ref ref) => const MockPlanetRepository());

/// Репозиторий отметок на карте планет.
///
/// В рабочей версии отметки хранятся в Firestore и общие для всех участников
/// планеты, в мок-режиме — в памяти.
final Provider<MapRepository> mapRepositoryProvider = Provider<MapRepository>((
  Ref ref,
) {
  final String currentUserId = ref.watch(currentUserIdProvider);
  if (isFirebaseInitialized) {
    final FirestoreMapRepository repository = FirestoreMapRepository(
      currentUserId: currentUserId,
    );
    ref.onDispose(repository.dispose);
    return repository;
  }
  final MockMapRepository repository = MockMapRepository(
    currentUserId: currentUserId,
  );
  ref.onDispose(repository.dispose);
  return repository;
});

/// Счётчик жалоб на авторов заметок карты.
///
/// В рабочей версии общий (Firestore), в мок-режиме — в памяти.
final Provider<SpotReportRepository> spotReportRepositoryProvider =
    Provider<SpotReportRepository>((Ref ref) {
      final String currentUserId = ref.watch(currentUserIdProvider);
      if (isFirebaseInitialized) {
        return FirestoreSpotReportRepository(currentUserId: currentUserId);
      }
      return MockSpotReportRepository(currentUserId: currentUserId);
    });

/// Репозиторий новостной ленты планет.
final Provider<NewsRepository> newsRepositoryProvider =
    Provider<NewsRepository>((Ref ref) => const MockNewsRepository());

final Provider<RemoteNewsRepository> remoteNewsRepositoryProvider =
    Provider<RemoteNewsRepository>((Ref ref) {
      final RemoteNewsRepository repository = RemoteNewsRepository();
      ref.onDispose(repository.dispose);
      return repository;
    });

/// Время последнего выпуска новостей из манифеста ленты.
final AutoDisposeStreamProvider<DateTime?> newsReleaseTimeProvider =
    StreamProvider.autoDispose<DateTime?>((Ref ref) {
      final RemoteNewsRepository remote = ref.watch(
        remoteNewsRepositoryProvider,
      );
      StreamController<DateTime?>? controller;
      Timer? timer;

      Future<void> load() async {
        if (!kReleaseMode) return;
        final DateTime? released = await remote.fetchGeneratedAt();
        if (controller?.isClosed == false) {
          controller!.add(released);
        }
      }

      controller = StreamController<DateTime?>(
        onListen: () {
          unawaited(load());
          if (!kReleaseMode) return;
          timer = Timer.periodic(const Duration(hours: 1), (_) {
            unawaited(load());
          });
        },
        onCancel: () {
          timer?.cancel();
          timer = null;
        },
      );
      ref.onDispose(() {
        timer?.cancel();
        timer = null;
        if (!controller!.isClosed) {
          controller.close();
        }
      });
      return controller.stream;
    });

/// Репозиторий общего чата планеты.
///
/// В рабочей версии чат общий и живой (Firestore), в мок-режиме — в памяти.
final Provider<PlanetChatRepository> planetChatRepositoryProvider =
    Provider<PlanetChatRepository>((Ref ref) {
      final String currentUserId = ref.watch(currentUserIdProvider);
      if (isFirebaseInitialized) {
        final FirestorePlanetChatRepository repository =
            FirestorePlanetChatRepository(currentUserId: currentUserId);
        ref.onDispose(repository.dispose);
        return repository;
      }
      final MockPlanetChatRepository repository = MockPlanetChatRepository(
        currentUserId: currentUserId,
      );
      ref.onDispose(repository.dispose);
      return repository;
    });

/// Репозиторий событий планеты.
///
/// В рабочей версии события хранятся в Firestore и общие для всех участников,
/// в мок-режиме — в памяти.
final Provider<PlanetEventRepository> planetEventRepositoryProvider =
    Provider<PlanetEventRepository>((Ref ref) {
      final String currentUserId = ref.watch(currentUserIdProvider);
      if (isFirebaseInitialized) {
        final FirestorePlanetEventRepository repository =
            FirestorePlanetEventRepository(currentUserId: currentUserId);
        ref.onDispose(repository.dispose);
        return repository;
      }
      final MockPlanetEventRepository repository = MockPlanetEventRepository(
        currentUserId: currentUserId,
        planets: ref.watch(planetRepositoryProvider).getPlanets(),
      );
      ref.onDispose(repository.dispose);
      return repository;
    });

/// Репозиторий обсуждений планеты.
///
/// В рабочей версии обсуждения и сообщения общие для всех (Firestore),
/// в мок-режиме — в памяти.
final Provider<PlanetDiscussionRepository> planetDiscussionRepositoryProvider =
    Provider<PlanetDiscussionRepository>((Ref ref) {
      final String currentUserId = ref.watch(currentUserIdProvider);
      if (isFirebaseInitialized) {
        final FirestorePlanetDiscussionRepository repository =
            FirestorePlanetDiscussionRepository(currentUserId: currentUserId);
        ref.onDispose(repository.dispose);
        return repository;
      }
      final MockPlanetDiscussionRepository repository =
          MockPlanetDiscussionRepository(currentUserId: currentUserId);
      ref.onDispose(repository.dispose);
      return repository;
    });

/// Загрузка фото сообщений обсуждений.
///
/// В рабочей версии фото сжимаются и сохраняются как data URI в Firestore
/// (бесплатно, без Firebase Storage); в мок-режиме поведение то же.
final Provider<DiscussionPhotoRepository> discussionPhotoRepositoryProvider =
    Provider<DiscussionPhotoRepository>((Ref ref) {
      if (isFirebaseInitialized) {
        return const FirebaseDiscussionPhotoRepository();
      }
      return const MockDiscussionPhotoRepository();
    });

/// Каталог планет.
///
/// В рабочей версии число участников берётся из реальных анкет, поэтому
/// под планетами не показываются выдуманные значения.
final Provider<List<Planet>> planetsProvider = Provider<List<Planet>>((
  Ref ref,
) {
  final List<Planet> base = ref.watch(planetRepositoryProvider).getPlanets();
  if (!isFirebaseInitialized) return base;
  return base
      .map(
        (Planet planet) => planet.copyWith(
          memberCount: ref.watch(planetMemberCountProvider(planet.id)),
        ),
      )
      .toList(growable: false);
});

/// Избранные планеты на главной (до 7).
///
/// Сначала планеты, подходящие по интересам профиля (если они есть), затем
/// список дополняется остальными планетами каталога — чтобы на главной
/// всегда было до 7 орбит.
final Provider<List<Planet>> featuredPlanetsProvider = Provider<List<Planet>>((
  Ref ref,
) {
  const int featuredCount = 7;
  final List<Planet> all = ref.watch(planetsProvider);
  final List<String> interests =
      ref.watch(currentProfileProvider).valueOrNull?.interestNames ??
      const <String>[];

  final List<Planet> matched = interests.isEmpty
      ? <Planet>[]
      : all
            .where((Planet planet) => planet.keywords.any(interests.contains))
            .toList(growable: false);

  final List<Planet> result = <Planet>[...matched];
  for (final Planet planet in all) {
    if (result.length >= featuredCount) break;
    if (!result.any((Planet p) => p.id == planet.id)) {
      result.add(planet);
    }
  }
  return result.take(featuredCount).toList(growable: false);
});

/// Планеты «других интересов» — всё, что не попало в избранные (до 4).
final Provider<List<Planet>> otherPlanetsProvider = Provider<List<Planet>>((
  Ref ref,
) {
  final List<Planet> all = ref.watch(planetsProvider);
  final Set<String> featured = ref
      .watch(featuredPlanetsProvider)
      .map((Planet planet) => planet.id)
      .toSet();
  return all
      .where((Planet planet) => !featured.contains(planet.id))
      .toList(growable: false);
});

/// Планета по идентификатору.
final ProviderFamily<Planet?, String> planetByIdProvider =
    Provider.family<Planet?, String>(
      (Ref ref, String id) => ref.watch(planetRepositoryProvider).byId(id),
    );

/// Все анкеты сообщества: реальные пользователи Firebase (включая текущего)
/// или демо-подбор в мок-режиме.
final Provider<AsyncValue<List<Profile>>> communityProfilesProvider =
    Provider<AsyncValue<List<Profile>>>((Ref ref) {
      final AsyncValue<List<Profile>> others = ref.watch(
        discoveryProfilesProvider,
      );
      final Profile? me = ref.watch(currentProfileProvider).valueOrNull;
      return others.whenData((List<Profile> list) => <Profile>[?me, ...list]);
    });

/// Сколько участников реально вступило в планету.
///
/// В мок-режиме остаются демонстрационные числа из каталога, в рабочей
/// версии — фактическое количество анкет с этой планетой.
final ProviderFamily<int, String> planetMemberCountProvider =
    Provider.family<int, String>((Ref ref, String id) {
      if (!isFirebaseInitialized) {
        return ref.watch(planetByIdProvider(id))?.memberCount ?? 0;
      }
      final List<Profile> all =
          ref.watch(communityProfilesProvider).valueOrNull ?? const <Profile>[];
      return all
          .where((Profile profile) => profile.joinedPlanetIds.contains(id))
          .length;
    });

/// Участники планеты.
///
/// В рабочей версии — только реальные пользователи, которые вступили в неё.
/// В мок-режиме остаётся демонстрационная подборка по интересам, чтобы
/// приложение было непустым без бэкенда.
final ProviderFamily<AsyncValue<List<Profile>>, String> planetMembersProvider =
    Provider.family<AsyncValue<List<Profile>>, String>((Ref ref, String id) {
      final Planet? planet = ref.watch(planetByIdProvider(id));

      if (planet == null) {
        return const AsyncValue<List<Profile>>.data(<Profile>[]);
      }

      if (isFirebaseInitialized) {
        return ref
            .watch(communityProfilesProvider)
            .whenData(
              (List<Profile> all) => all
                  .where(
                    (Profile profile) => profile.joinedPlanetIds.contains(id),
                  )
                  .toList(growable: false),
            );
      }

      final AsyncValue<List<Profile>> profiles = ref.watch(
        discoveryProfilesProvider,
      );
      return profiles.whenData((List<Profile> all) {
        final List<Profile> matched = all
            .where(
              (Profile profile) =>
                  profile.interestNames.any(planet.keywords.contains),
            )
            .toList(growable: false);
        return matched.isEmpty ? all : matched;
      });
    });

/// Вступление в планету и выход из неё.
///
/// Список планет хранится в анкете пользователя (`joinedPlanetIds`), поэтому
/// он общий для сайта и приложения и не требует отдельного бэкенда.
class PlanetMembershipController {
  PlanetMembershipController(this._ref);

  final Ref _ref;

  /// Вступает в планету или выходит из неё. Возвращает новое состояние.
  Future<bool> toggle(String planetId) async {
    final ProfileRepository repository = _ref.read(profileRepositoryProvider);
    Profile? me =
        await repository.getCurrentProfile() ??
        _ref.read(currentProfileProvider).valueOrNull;
    // Если анкеты ещё нет (новый аккаунт без заполнения профиля), создаём её
    // из аккаунта, чтобы вступление работало сразу.
    if (me == null) {
      final AppUser? account = _ref.read(currentUserFromAuthProvider);
      final String accountName = account?.name.trim() ?? '';
      me = Profile(
        id: _ref.read(currentUserIdProvider),
        name: accountName.isEmpty ? 'Пользователь' : accountName,
        age: 18,
        createdAt: DateTime.now(),
      );
    }
    final Set<String> joined = me.joinedPlanetIds.toSet();
    final bool nowJoined = !joined.remove(planetId);
    if (nowJoined) joined.add(planetId);
    await repository.saveProfile(
      me.copyWith(joinedPlanetIds: joined.toList(growable: false)),
    );
    // Обновляем поток анкеты, чтобы кнопка сразу стала «Вы уже присоединились».
    _ref.invalidate(currentProfileProvider);
    return nowJoined;
  }
}

/// Контроллер вступления в планеты.
final Provider<PlanetMembershipController> planetMembershipControllerProvider =
    Provider<PlanetMembershipController>(
      (Ref ref) => PlanetMembershipController(ref),
    );

/// Отметки на карте планеты.
///
/// В рабочей версии — живой поток из Firestore: добавленную одним участником
/// отметку сразу видят остальные. В мок-режиме — сгенерированная карта.
final StreamProviderFamily<List<MapSpot>, String> planetMapSpotsProvider =
    StreamProvider.family<List<MapSpot>, String>((Ref ref, String id) {
      final Planet? planet = ref.watch(planetByIdProvider(id));
      if (planet == null) {
        return Stream<List<MapSpot>>.value(const <MapSpot>[]);
      }
      return ref.watch(mapRepositoryProvider).watchSpots(planet);
    });

/// События планеты.
///
/// В рабочей версии — живой поток из Firestore: созданное одним участником
/// событие и поданные заявки сразу видят остальные. В мок-режиме — память.
final StreamProviderFamily<List<PlanetEvent>, String> planetEventsProvider =
    StreamProvider.family<List<PlanetEvent>, String>((Ref ref, String id) {
      final Planet? planet = ref.watch(planetByIdProvider(id));
      if (planet == null) {
        return Stream<List<PlanetEvent>>.value(const <PlanetEvent>[]);
      }
      return ref.watch(planetEventRepositoryProvider).watchEvents(planet);
    });

/// Обсуждения планеты.
///
/// В рабочей версии — живой поток из Firestore, в мок-режиме — память.
final StreamProviderFamily<List<PlanetDiscussion>, String>
planetDiscussionsProvider =
    StreamProvider.family<List<PlanetDiscussion>, String>((Ref ref, String id) {
      final Planet? planet = ref.watch(planetByIdProvider(id));
      if (planet == null) {
        return Stream<List<PlanetDiscussion>>.value(const <PlanetDiscussion>[]);
      }
      return ref
          .watch(planetDiscussionRepositoryProvider)
          .watchDiscussions(planet);
    });

/// Ключ потока сообщений одного обсуждения.
final class DiscussionMessagesKey {
  const DiscussionMessagesKey({
    required this.planetId,
    required this.discussionId,
  });

  final String planetId;
  final String discussionId;

  @override
  bool operator ==(Object other) =>
      other is DiscussionMessagesKey &&
      other.planetId == planetId &&
      other.discussionId == discussionId;

  @override
  int get hashCode => Object.hash(planetId, discussionId);
}

/// Сообщения обсуждения: живой поток, как у чата планеты.
final StreamProviderFamily<List<DiscussionMessage>, DiscussionMessagesKey>
discussionMessagesProvider =
    StreamProvider.family<List<DiscussionMessage>, DiscussionMessagesKey>((
      Ref ref,
      DiscussionMessagesKey key,
    ) {
      return ref
          .watch(planetDiscussionRepositoryProvider)
          .watchMessages(key.planetId, key.discussionId);
    });

/// Сообщения общего чата планеты.
///
/// Живой поток: написанное одним участником сразу видят остальные.
final StreamProviderFamily<List<PlanetChatMessage>, String>
planetChatMessagesProvider =
    StreamProvider.family<List<PlanetChatMessage>, String>((
      Ref ref,
      String id,
    ) {
      final Planet? planet = ref.watch(planetByIdProvider(id));
      if (planet == null) {
        return Stream<List<PlanetChatMessage>>.value(
          const <PlanetChatMessage>[],
        );
      }
      return ref.watch(planetChatRepositoryProvider).watchMessages(planet);
    });

/// Лента новостей планеты с загрузкой готового выпуска раз в день.
///
/// Сначала отдаётся кэш или демонстрационная лента, затем — свежие новости.
final StreamProviderFamily<List<PlanetNewsItem>, String> planetNewsProvider =
    StreamProvider.family<List<PlanetNewsItem>, String>((Ref ref, String id) {
      final Planet? planet = ref.watch(planetByIdProvider(id));
      if (planet == null) {
        return Stream<List<PlanetNewsItem>>.value(const <PlanetNewsItem>[]);
      }

      final NewsRepository repository = ref.watch(newsRepositoryProvider);
      final RemoteNewsRepository remote = ref.watch(
        remoteNewsRepositoryProvider,
      );
      return _remoteNews(remote, repository, planet);
    });

Stream<List<PlanetNewsItem>> _remoteNews(
  RemoteNewsRepository remote,
  NewsRepository fallback,
  Planet planet,
) {
  StreamController<List<PlanetNewsItem>>? controller;
  Timer? timer;

  void emitFallback() => controller?.add(
    remote.cached(planet.id) ?? fallback.newsFor(planet, now: DateTime.now()),
  );

  Future<void> load() async {
    if (!kReleaseMode) return;
    final List<PlanetNewsItem>? fresh = await remote.fetch(planet);
    if (fresh != null && controller?.isClosed == false) {
      controller!.add(fresh);
    }
  }

  controller = StreamController<List<PlanetNewsItem>>(
    onListen: () {
      emitFallback();
      unawaited(load());
      timer = Timer.periodic(const Duration(hours: 1), (_) {
        unawaited(load());
      });
    },
    onCancel: () {
      timer?.cancel();
      timer = null;
    },
  );

  return controller.stream;
}
