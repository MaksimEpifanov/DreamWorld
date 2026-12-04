import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/app_update_info.dart';

class AppUpdateService {
  AppUpdateService({http.Client? client, this.repo = _defaultRepo})
    : _client = client ?? http.Client();

  static const String _defaultRepo = 'MaksimEpifanov/DreamWorld';
  static const String latestApkUrl =
      'https://github.com/MaksimEpifanov/DreamWorld/releases/latest/download/app-release.apk';

  final http.Client _client;
  final String repo;

  void dispose() => _client.close();

  Future<AppUpdateInfo?> check({required String currentVersion}) async {
    try {
      final Uri uri = Uri.parse(
        'https://api.github.com/repos/$repo/releases/latest',
      );
      final http.Response response = await _client
          .get(
            uri,
            headers: const <String, String>{
              'Accept': 'application/vnd.github+json',
              'X-GitHub-Api-Version': '2022-11-28',
            },
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      final Map<String, dynamic> json =
          jsonDecode(response.body) as Map<String, dynamic>;
      final String tag = (json['tag_name'] as String? ?? '').trim();
      if (tag.isEmpty) return null;
      final String releaseUrl =
          (json['html_url'] as String? ?? '').trim().isEmpty
          ? 'https://github.com/$repo/releases/latest'
          : (json['html_url'] as String).trim();
      final String downloadUrl = _extractApkUrl(json) ?? latestApkUrl;
      return AppUpdateInfo(
        currentVersion: currentVersion,
        latestVersion: tag,
        releaseUrl: releaseUrl,
        downloadUrl: downloadUrl,
      );
    } catch (_) {
      return null;
    }
  }

  String? _extractApkUrl(Map<String, dynamic> json) {
    final Object? assetsRaw = json['assets'];
    if (assetsRaw is! List) return null;
    for (final Object? asset in assetsRaw) {
      if (asset is! Map) continue;
      final Map<String, dynamic> map = asset.cast<String, dynamic>();
      final String name = (map['name'] as String? ?? '').toLowerCase();
      final String url = (map['browser_download_url'] as String? ?? '').trim();
      if (url.isNotEmpty && name.endsWith('.apk')) return url;
    }
    return null;
  }
}
