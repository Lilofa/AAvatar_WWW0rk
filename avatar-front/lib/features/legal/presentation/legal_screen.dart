/// ЮРИДИЧЕСКИЕ ДОКУМЕНТЫ В ПРИЛОЖЕНИИ (152-ФЗ / 436-ФЗ).
///
/// Тексты лежат в assets/legal (копии страниц team-site), поэтому политика и
/// оферта открываются офлайн и не зависят от того, задеплоен ли лендинг.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_theme.dart';

class LegalScreen extends StatelessWidget {
  const LegalScreen({
    super.key,
    required this.title,
    required this.asset,
  });

  final String title;
  final String asset;

  static Future<void> openPrivacy(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => const LegalScreen(
          title: 'Политика конфиденциальности',
          asset: 'assets/legal/privacy.html',
        ),
      ));

  static Future<void> openTerms(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => const LegalScreen(
          title: 'Пользовательское соглашение',
          asset: 'assets/legal/terms.html',
        ),
      ));

  static Future<void> openCookies(BuildContext context) =>
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => const LegalScreen(
          title: 'Политика cookie',
          asset: 'assets/legal/cookies.html',
        ),
      ));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: FutureBuilder<String>(
          future: rootBundle.loadString(asset),
          builder: (context, snap) {
            if (snap.hasError) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Не удалось открыть документ. Проверьте подключение '
                    'или обратитесь в поддержку.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.muted),
                  ),
                ),
              );
            }
            if (!snap.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              child: SelectableText(
                _htmlToText(snap.data!),
                key: const Key('legal_text'),
                style: const TextStyle(
                  fontSize: 15,
                  height: 1.55,
                  color: AppColors.inkSoft,
                ),
              ),
            );
          },
        ),
      );
}

/// Минимальный HTML→текст: документы простые (заголовки/абзацы/списки),
/// поэтому тянуть пакет-рендерер ради них не нужно.
String _htmlToText(String html) {
  var s = html
      .replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), '')
      .replaceAll(
          RegExp(r'<script[\s\S]*?</script>', caseSensitive: false), '');
  s = s.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
  s = s.replaceAll(
      RegExp(r'</(p|h1|h2|h3|h4|li|div|tr|ul|ol)>', caseSensitive: false),
      '\n');
  s = s.replaceAll(RegExp(r'<li[^>]*>', caseSensitive: false), '• ');
  s = s.replaceAll(RegExp(r'<[^>]+>'), '');
  s = s
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&mdash;', '—')
      .replaceAll('&ndash;', '–')
      .replaceAll('&laquo;', '«')
      .replaceAll('&raquo;', '»')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");
  s = s.replaceAll(RegExp(r'[ \t]+\n'), '\n');
  s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return s.trim();
}
