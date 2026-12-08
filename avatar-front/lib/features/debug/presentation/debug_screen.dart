/// СКРЫТАЯ DEBUG/ADMIN-ПАНЕЛЬ (релиз 1.0.0).
///
/// Открывается 5 тапами по версии в «Профиле». Обычный пользователь её не
/// видит, а админ-операции всё равно валидируются на бэкенде (RPC + RLS).
library;

import 'package:flutter/material.dart';

import '../../../core/error/app_failure.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/ui/app_widgets.dart';
import '../../../data/orders_repository.dart';

class DebugScreen extends StatefulWidget {
  const DebugScreen({super.key, required this.repository});

  final OrdersRepository repository;

  @override
  State<DebugScreen> createState() => _DebugScreenState();
}

class _DebugScreenState extends State<DebugScreen> {
  final _phone = TextEditingController();
  List<AuditEntry>? _audit;
  AppFailure? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadAudit();
  }

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _loadAudit() async {
    try {
      final rows = await widget.repository.recentAuditLog(limit: 40);
      if (mounted) setState(() => _audit = rows);
    } on AppFailure catch (f) {
      if (mounted) setState(() => _error = f);
    }
  }

  Future<void> _run(Future<void> Function() action, String okText) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(okText)));
      await _loadAudit();
    } on AppFailure catch (f) {
      if (mounted) setState(() => _error = f);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _makeAdmin() async {
    final phone = _phone.text.trim();
    if (phone.isEmpty) {
      setState(() => _error =
          Failures.validation('phone', 'Введите телефон пользователя.'));
      return;
    }
    await _run(
      () => widget.repository.makeAdmin(phone: phone),
      'Роль admin выдана (если пользователь существует)',
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Админ-панель')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            if (_error != null)
              AppBanner(
                key: const Key('debug_error'),
                margin: const EdgeInsets.only(bottom: 12),
                message: _error!.message,
              ),
            const SectionTitle('Админ-действия'),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const Key('debug_phone'),
                    controller: _phone,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Телефон пользователя',
                      hintText: '+7(983)-355-95-99',
                      prefixIcon: Icon(Icons.person_add_alt),
                    ),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    key: const Key('debug_make_admin'),
                    onPressed: _busy ? null : _makeAdmin,
                    icon: const Icon(Icons.admin_panel_settings_outlined),
                    label: const Text('Выдать роль admin'),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    key: const Key('debug_process_deadlines'),
                    onPressed: _busy
                        ? null
                        : () => _run(
                              widget.repository.processOrderDeadlines,
                              'Обработка дедлайнов выполнена',
                            ),
                    icon: const Icon(Icons.timer_outlined),
                    label: const Text('Запустить обработку дедлайнов'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            SectionTitle(
              'Журнал действий',
              trailing: IconButton(
                key: const Key('debug_audit_reload'),
                tooltip: 'Обновить',
                onPressed: _busy ? null : _loadAudit,
                icon: const Icon(Icons.refresh),
              ),
            ),
            if (_audit == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_audit!.isEmpty)
              const AppCard(
                color: AppColors.surfaceAlt,
                child: Row(
                  children: [
                    Icon(Icons.history, color: AppColors.faint),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text('Записей пока нет.',
                          style: TextStyle(color: AppColors.muted)),
                    ),
                  ],
                ),
              )
            else
              AppCard(
                key: const Key('debug_audit_list'),
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (var i = 0; i < _audit!.length; i++) ...[
                      if (i > 0) const Divider(height: 1, indent: 16),
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.bolt, size: 18),
                        title: Text(
                          _audit![i].action,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '${_audit![i].entity}'
                          '${_audit![i].entityId == null ? '' : ' · ${_audit![i].entityId}'}',
                        ),
                        trailing: Text(
                          _fmt(_audit![i].createdAt),
                          style: const TextStyle(
                              fontSize: 11, color: AppColors.muted),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      );

  String _fmt(DateTime? d) {
    if (d == null) return '';
    final l = d.toLocal();
    return '${l.day.toString().padLeft(2, '0')}.'
        '${l.month.toString().padLeft(2, '0')} '
        '${l.hour.toString().padLeft(2, '0')}:'
        '${l.minute.toString().padLeft(2, '0')}';
  }
}
