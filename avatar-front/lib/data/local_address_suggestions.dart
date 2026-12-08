import '../features/order_flow/domain/models.dart';

const _cityPrefix = 'г. Новосибирск, ';

const _addresses = <String>[
  '$_cityPrefix${'ул. Ленина'}',
  '$_cityPrefix${'ул. Кирова'}',
  '$_cityPrefix${'ул. Советская'}',
  '$_cityPrefix${'ул. Гоголя'}',
  '$_cityPrefix${'ул. Станционная'}',
  '$_cityPrefix${'Красный проспект'}',
  '$_cityPrefix${'ул. Мичурина'}',
  '$_cityPrefix${'ул. Фрунзе'}',
  '$_cityPrefix${'ул. Депутатская'}',
  '$_cityPrefix${'ул. Орджоникидзе'}',
  '$_cityPrefix${'ул. Чаплыгина'}',
  '$_cityPrefix${'ул. Каменская'}',
  '$_cityPrefix${'ул. Серебренниковская'}',
  '$_cityPrefix${'ул. Романова'}',
  '$_cityPrefix${'ул. Ядринцевская'}',
  '$_cityPrefix${'ул. Ермака'}',
  '$_cityPrefix${'ул. Максима Горького'}',
  '$_cityPrefix${'ул. Челюскинцев'}',
  '$_cityPrefix${'ул. Нарымская'}',
  '$_cityPrefix${'ул. Писарева'}',
  '$_cityPrefix${'ул. Некрасова'}',
  '$_cityPrefix${'ул. Щетинкина'}',
  '$_cityPrefix${'ул. Урицкого'}',
  '$_cityPrefix${'ул. Ломоносова'}',
  '$_cityPrefix${'ул. Толстого'}',
  '$_cityPrefix${'ул. Крылова'}',
  '$_cityPrefix${'ул. Державина'}',
  '$_cityPrefix${'ул. Пушкина'}',
  '$_cityPrefix${'ул. Достоевского'}',
  '$_cityPrefix${'ул. Салтыкова-Щедрина'}',
  '$_cityPrefix${'ул. Ипподромская'}',
  '$_cityPrefix${'ул. Пирогова'}',
  '$_cityPrefix${'ул. Восход'}',
  '$_cityPrefix${'ул. Залесского'}',
  '$_cityPrefix${'ул. Кошурникова'}',
  '$_cityPrefix${'ул. Богаткова'}',
  '$_cityPrefix${'ул. Никитина'}',
  '$_cityPrefix${'ул. Галущака'}',
  '$_cityPrefix${'ул. Тургенева'}',
  '$_cityPrefix${'ул. Добролюбова'}',
  '$_cityPrefix${'ул. 1905 года'}',
  '$_cityPrefix${'ул. Пархоменко'}',
  '$_cityPrefix${'ул. Планетная'}',
  '$_cityPrefix${'ул. Победы'}',
  '$_cityPrefix${'ул. Титова'}',
  '$_cityPrefix${'ул. Ватутина'}',
  '$_cityPrefix${'ул. Немировича-Данченко'}',
  '$_cityPrefix${'ул. Сибиряков-Гвардейцев'}',
  '$_cityPrefix${'ул. Мира'}',
  '$_cityPrefix${'ул. Чехова'}',
  '$_cityPrefix${'ул. Забалуева'}',
  '$_cityPrefix${'ул. Халтурина'}',
  '$_cityPrefix${'ул. Римского-Корсакова'}',
  '$_cityPrefix${'ул. Киевская'}',
  '$_cityPrefix${'ул. Дуси Ковальчук'}',
  '$_cityPrefix${'ул. Железнодорожная'}',
  '$_cityPrefix${'ул. Владимировская'}',
  '$_cityPrefix${'ул. Фабричная'}',
  '$_cityPrefix${'ул. Инская'}',
  '$_cityPrefix${'ул. Большевистская'}',
  '$_cityPrefix${'ул. Выборная'}',
  '$_cityPrefix${'ул. Арбузова'}',
  '$_cityPrefix${'ул. Николаева'}',
  '$_cityPrefix${'ул. Лесосечная'}',
  '$_cityPrefix${'ул. Золотодолинская'}',
  '$_cityPrefix${'ул. Морская'}',
  '$_cityPrefix${'ул. Обская'}',
  '$_cityPrefix${'ул. Добровольского'}',
  '$_cityPrefix${'ул. Заозерная'}',
  '$_cityPrefix${'ул. Первомайская'}',
  '$_cityPrefix${'ул. Эйхе'}',
  '$_cityPrefix${'ул. Грибоедова'}',
  '$_cityPrefix${'ул. Кропоткина'}',
  '$_cityPrefix${'ул. Семьи Шамшиных'}',
  '$_cityPrefix${'ул. Военная'}',
  '$_cityPrefix${'ул. Ярославская'}',
  '$_cityPrefix${'ул. Котовского'}',
  '$_cityPrefix${'ул. Пролетарская'}',
  '$_cityPrefix${'ул. Связистов'}',
  '$_cityPrefix${'ул. Заречная'}',
  '$_cityPrefix${'просп. Димитрова'}',
  '$_cityPrefix${'просп. Карла Маркса'}',
  '$_cityPrefix${'ул. Блюхера'}',
  '$_cityPrefix${'ул. Линейная'}',
  '$_cityPrefix${'ул. Тюленина'}',
];

List<AddressSuggestion> localAddressSuggestions(
  String query, {
  int limit = 6,
}) {
  final words = _normalize(query)
      .split(' ')
      .where((w) => w.isNotEmpty && !RegExp(r'^\d').hasMatch(w))
      .toList();
  if (words.isEmpty) return const [];

  final scored = <({int score, int order, AddressSuggestion suggestion})>[];
  for (var i = 0; i < _addresses.length; i++) {
    final address = _addresses[i];
    final haystack = _normalize(address);
    final name = _normalize(address.substring(_cityPrefix.length));
    if (!words.every(haystack.contains)) continue;
    final score = words.every(name.startsWith) ? 0 : 1;
    scored.add((
      score: score,
      order: i,
      suggestion: AddressSuggestion(
        title: address.substring(_cityPrefix.length),
        fullAddress: address,
      ),
    ));
  }

  scored.sort((a, b) {
    final byScore = a.score.compareTo(b.score);
    return byScore != 0 ? byScore : a.order.compareTo(b.order);
  });

  return [for (final item in scored.take(limit)) item.suggestion];
}

String _normalize(String value) => value
    .toLowerCase()
    .replaceAll('ё', 'е')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();
