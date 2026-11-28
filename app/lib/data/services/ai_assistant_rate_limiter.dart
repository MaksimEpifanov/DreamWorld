class AiAssistantRateLimiter {
  AiAssistantRateLimiter({
    this.maxRequests = 30,
    this.window = const Duration(minutes: 10),
  });

  final int maxRequests;
  final Duration window;
  final List<DateTime> _timestamps = <DateTime>[];

  bool tryConsume() {
    final DateTime now = DateTime.now();
    _timestamps.removeWhere(
      (DateTime t) => now.difference(t) > window,
    );
    if (_timestamps.length >= maxRequests) return false;
    _timestamps.add(now);
    return true;
  }

  int get remaining {
    final DateTime now = DateTime.now();
    _timestamps.removeWhere(
      (DateTime t) => now.difference(t) > window,
    );
    final int left = maxRequests - _timestamps.length;
    return left < 0 ? 0 : left;
  }
}
