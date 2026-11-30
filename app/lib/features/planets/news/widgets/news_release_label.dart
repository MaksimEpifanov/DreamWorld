import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../core/theme/index.dart';
import '../../../../data/providers/planet_providers.dart';

/// Подпись с временем последнего выпуска новостной ленты.
class NewsReleaseLabel extends ConsumerWidget {
  const NewsReleaseLabel({
    super.key,
    this.compact = false,
    this.fallback = 'Лента обновляется раз в день',
  });

  final bool compact;
  final String fallback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DateTime? released = ref.watch(newsReleaseTimeProvider).valueOrNull;
    final TextStyle style = compact
        ? CompactText.caption()
        : AppTextStyles.caption();
    if (released == null) {
      return Text(fallback, style: style);
    }
    return Tooltip(
      message:
          'Выпуск от ${DateFormat('dd.MM.yyyy, HH:mm').format(released.toLocal())}',
      child: Text(
        'Выпуск от ${DateFormat('dd.MM, HH:mm').format(released.toLocal())}',
        style: style,
      ),
    );
  }
}
