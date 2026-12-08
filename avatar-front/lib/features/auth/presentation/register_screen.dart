/// ЭКРАН РЕГИСТРАЦИИ ПО SMS.
///
/// Имя + телефон → СМС-код → вход.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/error/app_failure.dart';
import '../../../core/legal/consent_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/ui/app_widgets.dart';
import '../../../data/orders_repository.dart';
import '../../legal/presentation/legal_screen.dart';
import 'login_screen.dart' show isRuPhoneValid, RuPhoneFormatter;

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({
    super.key,
    required this.repository,
    required this.onAuthenticated,
    required this.onBackToLogin,
  });

  final OrdersRepository repository;
  final ValueChanged<AuthResult> onAuthenticated;
  final VoidCallback onBackToLogin;

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _phone = TextEditingController(text: '+7');
  final _code = TextEditingController();
  final _name = TextEditingController();

  bool _codeSent = false;
  bool _busy = false;
  bool _consent = false;
  AppFailure? _error;

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  String get _phoneNormalized {
    final digits = _phone.text.replaceAll(RegExp(r'\D'), '');
    if (digits.startsWith('7') || digits.startsWith('8')) {
      return '+7${digits.substring(1, 11)}';
    }
    return '+7$digits';
  }

  bool get _phoneValid => isRuPhoneValid(_phone.text);

  Future<void> _sendCode() async {
    if (!_consent) {
      setState(() => _error = Failures.validation('consent',
          'Чтобы продолжить, примите политику конфиденциальности и пользовательское соглашение.'));
      return;
    }
    if (_name.text.trim().isEmpty) {
      setState(() => _error = Failures.validation('name', 'Пожалуйста, введите ваше имя.'));
      return;
    }
    if (!_phoneValid) {
      setState(() => _error = Failures.validation(
          'phone', 'Введите номер целиком: +7(983)-355-95-99 — 10 цифр после +7.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repository.sendSmsCode(phone: _phoneNormalized);
      if (mounted) setState(() => _codeSent = true);
    } on AppFailure catch (f) {
      if (mounted) setState(() => _error = f);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verify() async {
    if (_code.text.trim().length < 4) {
      setState(() => _error = Failures.validation('code', 'Код — 4–6 цифр из СМС.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await widget.repository.verifySmsCode(
        phone: _phoneNormalized,
        code: _code.text.trim(),
        fullName: _name.text.trim(),
        consentVersion: kPdConsentVersion,
      );
      if (mounted) widget.onAuthenticated(res);
    } on AppFailure catch (f) {
      if (mounted) setState(() => _error = f);
    } catch (e) {
      if (mounted) setState(() => _error = Failures.server('auth', e.toString()));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppColors.brandBlueDeep,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back, color: Colors.white),
            onPressed: widget.onBackToLogin,
          ),
        ),
        body: BrandSurface(
          child: SafeArea(
            bottom: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: CustomScrollView(
                  slivers: [
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Column(
                        children: [
                          Expanded(child: Center(child: _hero())),
                          _sheet(),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  Widget _hero() => Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BrandMark(size: 76, onDark: true),
            const SizedBox(height: 16),
            const Text(
              'АВАТАР',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: 32,
                fontWeight: FontWeight.w900,
                letterSpacing: 5,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Регистрация',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.95), fontSize: 15),
            ),
          ],
        ),
      );

  Widget _sheet() => Container(
        width: double.infinity,
        padding: EdgeInsets.fromLTRB(
            24, 28, 24, 24 + MediaQuery.paddingOf(context).bottom),
        decoration: const BoxDecoration(
          color: AppColors.background,
          borderRadius:
              BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _codeSent ? 'Введите код' : 'Создать аккаунт',
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _codeSent
                  ? 'Отправили СМС на ${_phone.text}'
                  : 'Имя и телефон — дальше придёт СМС с кодом.',
              style: const TextStyle(color: AppColors.muted, height: 1.35),
            ),
            const SizedBox(height: 20),
            if (!_codeSent) ...[
              TextField(
                key: const Key('register_name'),
                controller: _name,
                textCapitalization: TextCapitalization.words,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                decoration: const InputDecoration(
                  labelText: 'Ваше имя',
                  hintText: 'Иван',
                  prefixIcon: Icon(Icons.person_outline),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('register_phone'),
                controller: _phone,
                keyboardType: TextInputType.phone,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[+\d()\- ]')),
                  _RuPhoneFormatter(),
                ],
                decoration: const InputDecoration(
                  labelText: 'Телефон',
                  hintText: '+7(983)-355-95-99',
                  helperText: 'Формат: +7(983)-355-95-99',
                  prefixIcon: Icon(Icons.phone_outlined),
                ),
              ),
              const SizedBox(height: 12),
              _consentTile(),
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('register_send_code'),
                onPressed: _busy || !_consent ? null : _sendCode,
                child: Text(_busy ? 'Отправляем…' : 'Получить код'),
              ),
            ] else ...[
              TextField(
                key: const Key('register_code'),
                controller: _code,
                autofocus: true,
                keyboardType: TextInputType.number,
                textAlign: TextAlign.center,
                maxLength: 6,
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 10,
                ),
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Код из СМС',
                  counterText: '',
                  floatingLabelAlignment: FloatingLabelAlignment.center,
                ),
              ),
              const SizedBox(height: 20),
              FilledButton(
                key: const Key('register_submit'),
                onPressed: _busy ? null : _verify,
                child: Text(_busy ? 'Проверяем…' : 'Зарегистрироваться'),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                          _codeSent = false;
                          _error = null;
                        }),
                child: const Text('Изменить данные'),
              ),
            ],
            if (_error != null)
              AppBanner(
                key: const Key('register_error'),
                margin: const EdgeInsets.only(top: 16),
                message: _error!.message,
              ),
            const SizedBox(height: 10),
            const _LegalLinks(),
            TextButton(
              key: const Key('register_back_to_login'),
              onPressed: _busy ? null : widget.onBackToLogin,
              child: const Text('Уже есть аккаунт? Войти'),
            ),
          ],
        ),
      );

  Widget _consentTile() => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            key: const Key('register_consent'),
            value: _consent,
            onChanged: _busy
                ? null
                : (v) => setState(() {
                      _consent = v ?? false;
                      if (_consent) _error = null;
                    }),
            visualDensity: VisualDensity.compact,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 9),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    'Я принимаю ',
                    style: TextStyle(fontSize: 12, color: AppColors.muted),
                  ),
                  _legalLink(
                      'политику конфиденциальности', LegalScreen.openPrivacy),
                  const Text(
                    ' и ',
                    style: TextStyle(fontSize: 12, color: AppColors.muted),
                  ),
                  _legalLink(
                      'пользовательское соглашение', LegalScreen.openTerms),
                ],
              ),
            ),
          ),
        ],
      );

  Widget _legalLink(String label, Future<void> Function(BuildContext) open) =>
      TextButton(
        onPressed: _busy ? null : () => open(context),
        style: TextButton.styleFrom(
          minimumSize: Size.zero,
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: AppColors.brandBlue,
            decoration: TextDecoration.underline,
          ),
        ),
        child: Text(label),
      );
}
