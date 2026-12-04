import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dreem_world/core/config/app_info.dart';
import 'package:dreem_world/core/theme/index.dart';
import 'package:dreem_world/data/models/app_update_info.dart';
import 'package:dreem_world/data/providers/app_update_providers.dart';
import 'package:dreem_world/features/settings/settings_screen.dart';

void main() {
  testWidgets('SettingsScreen показывает темы, приватность и версию', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    PackageInfo.setMockInitialValues(
      appName: 'Dreem World',
      packageName: 'com.dreemworld.app.dreem_world',
      version: '1.1.19',
      buildNumber: '21',
      buildSignature: '',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          currentAppVersionProvider.overrideWith(
            (Ref ref) async => '1.1.19+21',
          ),
          appUpdateInfoProvider.overrideWith(
            (Ref ref) async => const AppUpdateInfo(
              currentVersion: '1.1.19+21',
              latestVersion: '1.1.18',
              releaseUrl: 'https://example.com/release',
              downloadUrl: 'https://example.com/app.apk',
            ),
          ),
        ],
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Настройки'), findsOneWidget);
    expect(find.text('Тема оформления'), findsOneWidget);
    expect(find.text('Приватность'), findsOneWidget);
    expect(find.text('О приложении'), findsOneWidget);
    expect(find.text(AppInfo.version), findsAtLeastNWidgets(1));
    expect(find.text('Выйти'), findsOneWidget);
  });

  testWidgets('переключатель приватности меняет состояние', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    PackageInfo.setMockInitialValues(
      appName: 'Dreem World',
      packageName: 'com.dreemworld.app.dreem_world',
      version: '1.1.19',
      buildNumber: '21',
      buildSignature: '',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          currentAppVersionProvider.overrideWith(
            (Ref ref) async => '1.1.19+21',
          ),
          appUpdateInfoProvider.overrideWith((Ref ref) async => null),
        ],
        child: MaterialApp(
          theme: AppTheme.of(AppThemeName.neonViolet),
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final Finder switchTile = find.widgetWithText(
      SwitchListTile,
      'Показывать мой город',
    );
    final SwitchListTile before = tester.widget<SwitchListTile>(switchTile);
    expect(before.value, isFalse);

    await tester.tap(switchTile);
    await tester.pumpAndSettle();

    final SwitchListTile after = tester.widget<SwitchListTile>(switchTile);
    expect(after.value, isTrue);
  });
}
