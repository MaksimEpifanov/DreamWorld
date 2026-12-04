class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.releaseUrl,
    required this.downloadUrl,
  });

  final String currentVersion;
  final String latestVersion;
  final String releaseUrl;
  final String downloadUrl;

  bool get hasUpdate => _isNewer(latestVersion, currentVersion);

  static bool _isNewer(String latest, String current) {
    final List<int> latestParts = _parse(latest);
    final List<int> currentParts = _parse(current);
    for (int i = 0; i < 3; i++) {
      final int l = i < latestParts.length ? latestParts[i] : 0;
      final int c = i < currentParts.length ? currentParts[i] : 0;
      if (l > c) return true;
      if (l < c) return false;
    }
    return false;
  }

  static List<int> _parse(String version) {
    final String cleaned = version.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final String withoutBuild = cleaned.split('+').first;
    return withoutBuild
        .split('.')
        .map((String part) {
          final RegExpMatch? match = RegExp(r'\d+').firstMatch(part);
          return int.tryParse(match?.group(0) ?? '0') ?? 0;
        })
        .toList(growable: false);
  }
}
