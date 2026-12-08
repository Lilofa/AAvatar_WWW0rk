/// ПРОФИЛЬ И НАСТРОЙКИ (релиз 1.0.0, зона Артёма).
///
/// Здесь живут требования 152-ФЗ и 436-ФЗ: документы, возрастная маркировка,
/// удаление аккаунта. Плюс скрытая точка входа в debug-панель (5 тапов по
/// версии) и контакт поддержки из app_settings (без хардкода в UI).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/error/app_failure.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/ui/app_widgets.dart';
import '../../../data/mock_orders_repository.dart';
import '../../../data/orders_repository.dart';
import '../../../data/supabase/mappers.dart';
import '../../debug/presentation/debug_screen.dart';
import '../../legal/presentation/legal_screen.dart';
import '../../order_flow/domain/enums.dart';
import '../../order_flow/domain/models.dart';

const String _appVersion = '1.0.0';
const String _ageRating = '12+';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.repository,
    this.onSignedOut,
  });

  final OrdersRepository repository;

  /// Mock-режим: сбрасывает локальный флаг авторизации в AuthGate.
  /// В live сессию закрывает сам репозиторий (auth.signOut).
  final VoidCallback? onSignedOut;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  UserProfile? _profile;
  PorterProfile? _porter;
  Map<String, String> _settings = const {};
  AppFailure? _error;
  final bool _busy = false;

  int _versionTaps = 0;
  Timer? _tapTimer;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tapTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final profile = await widget.repository.watchCurrentUser().first;
      if (!mounted) return;
      PorterProfile? porter;
      if (profile != null && profile.isPorter) {
        porter = await widget.repository.getPorterProfile(userId: profile.id);
      }
      Map<String, String> settings = const {};
      try {
        settings = await widget.repository.appSettings();
      } on AppFailure {
        // Настройки не критичны: профиль должен открываться и без бэкенда.
      }
      if (!mounted) return;
      setState(() {
        _profile = profile;
        _porter = porter;
        _settings = settings;
      });
    } on AppFailure catch (f) {
      if (mounted) setState(() => _error = f);
    }
  }

  void _openDebug() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => DebugScreen(repository: widget.repository),
    ));
  }

  void _onVersionTap() {
    _versionTaps++;
    _tapTimer?.cancel();
    _tapTimer = Timer(const Duration(seconds: 2), () => _versionTaps = 0);
    if (_versionTaps < 5) return;
    _versionTaps = 0;
    final isMock = widget.repository is MockOrdersRepository;
    final isAdmin = _profile?.has(UserRole.admin) ?? false;
    if (!isMock && !isAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Панель управления доступна администратору')),
      );
      return;
    }
    _openDebug();
  }

  Future<void> _copySupport(String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Контакт скопирован')),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Профиль')),
        body: _body(),
      );

  Widget _body() {
    if (_error != null) {
      return StateView(
        key: const Key('profile_error'),
        icon: Icons.cloud_off_outlined,
        color: AppColors.error,
        body: Text(_error!.message),
        action: FilledButton(
          onPressed: () {
            setState(() => _error = null);
            _load();
          },
          child: const Text('Повторить'),
        ),
      );
    }
    final profile = _profile;
    if (profile == null) {
      return const Center(
        child: CircularProgressIndicator(key: Key('profile_loading')),
      );
    }
    final support = _settings['support_contact']?.trim() ?? '';
    return ListView(
      key: const Key('profile_list'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        _header(profile),
        if (profile.has(UserRole.admin)) ...[
          const SizedBox(height: 20),
          const SectionTitle('Администрирование'),
          AppCard(
            padding: EdgeInsets.zero,
            child: ListTile(
              key: const Key('profile_admin'),
              leading: const Icon(Icons.admin_panel_settings_outlined),
              title: const Text('Админ-панель'),
              subtitle: const Text('Пользователи, дедлайны и журнал действий'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _openDebug,
            ),
          ),
        ],
        const SizedBox(height: 20),
        const SectionTitle('Документы'),
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.privacy_tip_outlined),
                title: const Text('Политика конфиденциальности'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => LegalScreen.openPrivacy(context),
              ),
              const Divider(height: 1, indent: 56),
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: const Text('Пользовательское соглашение'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => LegalScreen.openTerms(context),
              ),
              const Divider(height: 1, indent: 56),
              ListTile(
                leading: const Icon(Icons.cookie_outlined),
                title: const Text('Политика cookie'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => LegalScreen.openCookies(context),
              ),
            ],
          ),
        ),
        if (support.isNotEmpty) ...[
          const SizedBox(height: 20),
          const SectionTitle('Поддержка'),
          AppCard(
            padding: EdgeInsets.zero,
            child: ListTile(
              key: const Key('profile_support'),
              leading: const Icon(Icons.support_agent),
              title: const Text('Связаться с поддержкой'),
              subtitle: Text(support),
              trailing: const Icon(Icons.copy, size: 18),
              onTap: () => _copySupport(support),
            ),
          ),
        ],
        const SizedBox(height: 20),
        const SectionTitle('О приложении'),
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              ListTile(
                key: const Key('profile_version'),
                leading: const Icon(Icons.info_outline),
                title: const Text('Версия'),
                trailing: const Text(_appVersion,
                    style: TextStyle(
                        color: AppColors.muted, fontWeight: FontWeight.w600)),
                onTap: _onVersionTap,
              ),
              const Divider(height: 1, indent: 56),
              const ListTile(
                leading: Icon(Icons.child_care_outlined),
                title: Text('Возрастной рейтинг'),
                trailing: Text(_ageRating,
                    style: TextStyle(
                        color: AppColors.muted, fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        AppCard(
          padding: EdgeInsets.zero,
          child: ListTile(
            key: const Key('profile_logout'),
            enabled: !_busy,
            leading: const Icon(Icons.logout, color: AppColors.ink),
            title: const Text('Выйти'),
            onTap: _busy
                ? null
                : () {
                    widget.onSignedOut?.call();
                  },
          ),
        ),
      ],
    );
  }

  Widget _header(UserProfile p) {
    final porter = _porter;
    return BrandSurface(
      key: const Key('profile_header'),
      borderRadius: BorderRadius.circular(AppRadius.lg),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              InitialAvatar(
                name: p.name,
                size: 56,
                background: AppColors.brandYellow,
                foreground: AppColors.ink,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      maskPhone(p.phone),
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.92),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final r in p.roles) _roleChip(r)],
          ),
          if (porter != null) ...[
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _stat('${porter.rating}', 'рейтинг', Icons.star_rounded),
                _stat('${porter.completedCount}', 'выполнено',
                    Icons.check_circle_outline),
                _stat('${porter.failCount}', 'срывов', Icons.report_outlined),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _stat(String value, String label, IconData icon) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: AppColors.brandYellow),
            const SizedBox(width: 5),
            Text(
              value,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w800),
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                  fontSize: 12, color: Colors.white.withValues(alpha: 0.92)),
            ),
          ],
        ),
      );

  Widget _roleChip(UserRole r) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: Text(
          switch (r) {
            UserRole.porter => 'грузчик',
            UserRole.client => 'заказчик',
            UserRole.dispatcher => 'диспетчер',
            UserRole.admin => 'админ',
          },
          style: const TextStyle(
              fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white),
        ),
      );
}
