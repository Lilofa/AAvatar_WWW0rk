/// ОТМЕНА ЗАКАЗА С ПРИЧИНОЙ (требование 2.1).
///
/// Причина уходит в cancelOrder(reason) — бэкенд сохраняет её в orders.comment
/// и в журнале, чтобы у диспетчера была картина отказов.
library;

import 'package:flutter/material.dart';

import '../../../core/error/app_failure.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/orders_repository.dart';

class CancelOrderSheet extends StatelessWidget {
  const CancelOrderSheet({super.key, required this.onSelected});

  final ValueChanged<String> onSelected;

  static const reasons = <String>[
    'Передумал(а)',
    'Не нашли грузчиков',
    'Изменились планы',
    'Ошибка в заказе',
    'Другое',
  ];

  /// Показывает причины и, если выбрана, отменяет заказ.
  /// Возвращает true, если отмена прошла успешно.
  static Future<bool> show(
    BuildContext context, {
    required OrdersRepository repository,
    required String orderId,
  }) async {
    final reason = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => CancelOrderSheet(
        onSelected: (value) => Navigator.pop(ctx, value),
      ),
    );
    if (reason == null || !context.mounted) return false;
    try {
      await repository.cancelOrder(orderId: orderId, reason: reason);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Заказ отменён')),
        );
      }
      return true;
    } on AppFailure catch (f) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(f.message)),
        );
      }
      return false;
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Почему отменяем заказ?',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Причина поможет диспетчеру быстрее подобрать замену.',
                style: TextStyle(color: AppColors.muted, height: 1.35),
              ),
              const SizedBox(height: 12),
              for (final r in reasons)
                ListTile(
                  key: Key('cancel_reason_$r'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.radio_button_unchecked, size: 20),
                  title: Text(r),
                  onTap: () => onSelected(r),
                ),
              const SizedBox(height: 4),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Оставить заказ'),
              ),
            ],
          ),
        ),
      );
}
