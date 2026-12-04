import 'package:dreem_world/data/models/app_update_info.dart';
import 'package:dreem_world/data/services/app_update_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('AppUpdateInfo', () {
    test('определяет, что новая версия доступна', () {
      const AppUpdateInfo info = AppUpdateInfo(
        currentVersion: '1.1.18+20',
        latestVersion: 'v1.1.19',
        releaseUrl: 'https://example.com/release',
        downloadUrl: 'https://example.com/app.apk',
      );

      expect(info.hasUpdate, isTrue);
    });

    test('не показывает обновление для той же или старой версии', () {
      const AppUpdateInfo same = AppUpdateInfo(
        currentVersion: '1.1.18+20',
        latestVersion: 'v1.1.18',
        releaseUrl: 'https://example.com/release',
        downloadUrl: 'https://example.com/app.apk',
      );
      const AppUpdateInfo older = AppUpdateInfo(
        currentVersion: '1.2.0+21',
        latestVersion: 'v1.1.19',
        releaseUrl: 'https://example.com/release',
        downloadUrl: 'https://example.com/app.apk',
      );

      expect(same.hasUpdate, isFalse);
      expect(older.hasUpdate, isFalse);
    });
  });

  group('AppUpdateService', () {
    test('разбирает последний релиз GitHub', () async {
      final MockClient client = MockClient((http.Request request) async {
        expect(request.url.path, contains('/releases/latest'));
        return http.Response(
          '{"tag_name":"v1.2.0","html_url":"https://github.com/MaksimEpifanov/DreamWorld/releases/tag/v1.2.0","assets":[{"name":"app-release.apk","browser_download_url":"https://example.com/app-release.apk"}]}',
          200,
        );
      });
      final AppUpdateService service = AppUpdateService(client: client);

      final AppUpdateInfo? info = await service.check(
        currentVersion: '1.1.18+20',
      );

      expect(info, isNotNull);
      expect(info!.latestVersion, 'v1.2.0');
      expect(info.hasUpdate, isTrue);
      expect(info.downloadUrl, 'https://example.com/app-release.apk');
      service.dispose();
    });

    test('возвращает null при ошибке', () async {
      final MockClient client = MockClient((_) async => http.Response('', 500));
      final AppUpdateService service = AppUpdateService(client: client);

      final AppUpdateInfo? info = await service.check(
        currentVersion: '1.1.18+20',
      );

      expect(info, isNull);
      service.dispose();
    });
  });
}
