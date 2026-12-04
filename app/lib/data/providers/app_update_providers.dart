import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/config/app_info.dart';
import '../models/app_update_info.dart';
import '../services/app_update_service.dart';

final Provider<AppUpdateService> appUpdateServiceProvider =
    Provider<AppUpdateService>((Ref ref) {
      final AppUpdateService service = AppUpdateService();
      ref.onDispose(service.dispose);
      return service;
    });

final FutureProvider<String> currentAppVersionProvider = FutureProvider<String>(
  (Ref ref) async {
    try {
      final PackageInfo info = await PackageInfo.fromPlatform();
      final String version = info.version.trim();
      final String build = info.buildNumber.trim();
      if (version.isEmpty) return AppInfo.version;
      if (build.isEmpty || build == '0') return version;
      return '$version+$build';
    } catch (_) {
      return AppInfo.version;
    }
  },
);

final FutureProvider<AppUpdateInfo?> appUpdateInfoProvider =
    FutureProvider<AppUpdateInfo?>((Ref ref) async {
      try {
        final String bindingType = WidgetsBinding.instance.runtimeType
            .toString();
        if (bindingType.contains('TestWidgetsFlutterBinding')) {
          return null;
        }
        final String currentVersion = await ref.watch(
          currentAppVersionProvider.future,
        );
        final AppUpdateService service = ref.watch(appUpdateServiceProvider);
        return await service.check(currentVersion: currentVersion);
      } catch (_) {
        return null;
      }
    });

/// Версия, для которой пользователь скрыл баннер обновления на главной.
final StateProvider<String?> dismissedUpdateVersionProvider =
    StateProvider<String?>((Ref ref) => null);
