/// ЭКРАН ВХОДА ПО SMS.
///
/// Ввод телефона → СМС-код. Для регистрации используйте кнопку ниже.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/error/app_failure.dart';
import '../../../core/legal/consent_text.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/ui/app_widgets.dart';
import '../../../data/orders_repository.dart';
import '../../legal/presentation/legal_screen.dart';

/// Валидность российского номера: +7 и ровно 10 цифр после.
bool isRuPhoneValid(String text) {
  final d = text.replaceAll(RegExp(r'\D'), '');
  final core = (d.startsWith('7') || d.startsWith('8')) ? d.substring(1) : d;
  return core.length == 10;
}

/// Маска российского номера: +7(983)-355-95-99.
String formatRuPhone(String raw) {
  var d = raw.replaceAll(RegExp(r'\D'), '');
  if (d.startsWith('7') || d.startsWith('8')) d = d.substring(1);
  if (d.length > 10) d = d.substring(0, 10);
  final b = StringBuffer('+7');
  if (d.isNotEmpty) b.write('(${d.substring(0, d.length > 3 ? 3 : d.length)}');
  if (d.length >= 3) b.write(')');
  if (d.length >= 4) b.write('-${d.substring(3, d.length > 6 ? 6 : d.length)}');
  if (d.length >= 7) b.write('-${d.substring(6, d.length > 8 ? 8 : d.length)}');
  if (d.length >= 9) b.write('-${d.substring(8, d.length)}');
  return b.toString();
}

class RuPhoneFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final formatted = formatRuPhone(newValue.text);
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    required this.repository,
    required this.onAuthenticated,
    this.onGoToRegister,
  });

  final OrdersRepository repository;
  final ValueChanged<AuthResult> onAuthenticated;
  final VoidCallback? onGoToRegister;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _phone = TextEditingController(text: '+7');
  final _code = TextEditingController();

  bool _codeSent = false;
  bool _busy = false;
  bool _consent = false;
  AppFailure? _error;

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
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
      setState(() => _error = Failures.validation(
          'consent',
          'Чтобы продолжить, примите политику конфиденциальности '
              'и пользовательское соглашение.'));
      return;
    }
    if (!_phoneValid) {
      setState(() => _error = Failures.validation('phone',
          'Введите номер целиком: +7(983)-355-95-99 — 10 цифр после +7.'));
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
      setState(() =>
          _error = Failures.validation('code', 'Код — 4–6 цифр из СМС.'));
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
        consentVersion: consentVersion,
      );
      if (mounted) widget.onAuthenticated(res);
    } on AppFailure catch (f) {
      if (mounted) setState(() => _error = f);
    } catch (e) {
      if (mounted) {
        setState(() => _error = Failures.server(e.toString()));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppColors.brandBlueDeep,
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
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 28),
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
              'Используем силу с умом',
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
              _codeSent ? 'Введите код' : 'Вход',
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
                  : 'Введите телефон — пришлём СМС с кодом.',
              style: const TextStyle(color: AppColors.muted, height: 1.35),
            ),
            const SizedBox(height: 20),
            if (!_codeSent) ...[
              TextField(
                key: const Key('login_phone'),
                controller: _phone,
                keyboardType: TextInputType.phone,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[+\d()\- ]')),
                  RuPhoneFormatter(),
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
                key: const Key('login_send_code'),
                onPressed: _busy ? null : _sendCode,
                child: Text(_busy ? 'Отправляем…' : 'Получить код'),
              ),
              const SizedBox(height: 10),
              _legalLinks(),
              const SizedBox(height: 6),
              const Text(
                key: Key('login_worker_hint'),
                'Хотите работать грузчиком? Войдите и подайте заявку '
                'в личном кабинете.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: AppColors.muted),
              ),
            ] else ...[
              TextField(
                key: const Key('login_code'),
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
                key: const Key('login_submit'),
                onPressed: _busy ? null : _verify,
                child: Text(_busy ? 'Проверяем…' : 'Войти'),
              ),
              const SizedBox(height: 8),
              TextButton(
                key: const Key('login_change_phone'),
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
                key: const Key('login_error'),
                margin: const EdgeInsets.only(top: 16),
                message: _error!.message,
              ),
            if (widget.onGoToRegister != null) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                key: const Key('login_go_register'),
                onPressed: _busy ? null : widget.onGoToRegister,
                child: const Text('Зарегистрироваться'),
              ),
            ],
          ],
        ),
      );

  Widget _consentTile() => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            key: const Key('login_consent'),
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
                    'Я даю ',
                    style: TextStyle(fontSize: 12, color: AppColors.muted),
                  ),
                  TextButton(
                    key: const Key('login_consent_open'),
                    onPressed: _busy ? null : _showConsent,
                    style: TextButton.styleFrom(
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 2, vertical: 2),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.brandBlue,
                        decoration: TextDecoration.underline,
                      ),
                    ),
                    child: const Text(
                        'согласие на обработку персональных данных'),
                  ),
                  const Text(
                    ' и подтверждаю, что мне есть 18 лет',
                    style: TextStyle(fontSize: 12, color: AppColors.muted),
                  ),
                ],
              ),
            ),
          ),
        ],
      );

  Widget _legalLinks() => Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Text(
            'Получая код, вы принимаете',
            style: TextStyle(fontSize: 12, color: AppColors.muted),
          ),
          _legalLink('Пользовательское соглашение', LegalScreen.openTerms,
              key: const Key('login_terms_link')),
          const Text(' · ',
              style: TextStyle(fontSize: 12, color: AppColors.muted)),
          _legalLink('Политику конфиденциальности', LegalScreen.openPrivacy,
              key: const Key('login_privacy_link')),
        ],
      );

  Widget _legalLink(
    String label,
    Future<void> Function(BuildContext) open, {
    Key? key,
  }) =>
      TextButton(
        key: key,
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

  Future<void> _showConsent() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          child: ConstrainedBox(
            constraints:
                BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.85),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    consentTitle,
                    style:
                        TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    consentText,
                    style: TextStyle(fontSize: 14, height: 1.45),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const Key('login_consent_accept'),
                    onPressed: () {
                      setState(() {
                        _consent = true;
                        _error = null;
                      });
                      Navigator.pop(ctx);
                    },
                    child: const Text('Согласен(на)'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
