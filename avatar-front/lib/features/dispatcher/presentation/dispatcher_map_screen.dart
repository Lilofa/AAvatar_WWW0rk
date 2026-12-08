/// КАРТА БРИГАДЫ ДИСПЕТЧЕРА (требование 2.4).
///
/// Источник — realtime-поток order_locations (watchPorterLocations).
/// Чтобы не тащить картографический SDK и API-ключи, координаты раскладываются
/// на схематичной сетке: этого достаточно, чтобы видеть взаимное положение
/// грузчиков и их последние точки. Подложку можно заменить на flutter_map
/// без изменения слоя данных.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/error/app_failure.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/ui/app_widgets.dart';
import '../../../data/orders_repository.dart';
import '../../order_flow/domain/models.dart';

class DispatcherMapScreen extends StatefulWidget {
  const DispatcherMapScreen({
    super.key,
    required this.repository,
    required this.orderId,
  });

  final OrdersRepository repository;
  final String orderId;

  @override
  State<DispatcherMapScreen> createState() => _DispatcherMapScreenState();
}

class _DispatcherMapScreenState extends State<DispatcherMapScreen> {
  StreamSubscription<List<PorterLocation>>? _sub;
  List<PorterLocation>? _points;
  AppFailure? _error;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _listen() {
    _sub?.cancel();
    _sub =
        widget.repository.watchPorterLocations(orderId: widget.orderId).listen(
      (list) {
        if (!mounted) return;
        // Последняя точка каждого грузчика: без «шлейфа» история не нужна.
        final latest = <String, PorterLocation>{};
        for (final p in list) {
          latest.putIfAbsent(p.porterId, () => p);
        }
        setState(() {
          _points = latest.values.toList();
          _error = null;
        });
      },
      onError: (Object e) {
        if (mounted) {
          setState(() => _error = e is AppFailure ? e : Failures.unknown(e));
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Карта бригады'),
          actions: [
            IconButton(
              key: const Key('map_reload'),
              tooltip: 'Обновить',
              onPressed: _listen,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: _body(),
      );

  Widget _body() {
    if (_error != null) {
      return StateView(
        key: const Key('map_error'),
        icon: Icons.cloud_off_outlined,
        color: AppColors.error,
        body: Text(_error!.message),
        action: FilledButton(
          key: const Key('map_retry'),
          onPressed: () {
            setState(() => _error = null);
            _listen();
          },
          child: const Text('Повторить'),
        ),
      );
    }
    final points = _points;
    if (points == null) {
      return const Center(
        child: CircularProgressIndicator(key: Key('map_loading')),
      );
    }
    if (points.isEmpty) {
      return const StateView(
        key: Key('map_empty'),
        icon: Icons.location_off_outlined,
        title: Text('Геоданных пока нет'),
        body: Text(
          'Грузчики ещё не отправляли координаты. Точки появятся здесь '
          'после этапов «Выехал» / «На месте».',
          textAlign: TextAlign.center,
        ),
      );
    }
    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.lg),
              child: _MapCanvas(points: points),
            ),
          ),
        ),
        SizedBox(
          height: 140,
          child: ListView.separated(
            key: const Key('map_list'),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            scrollDirection: Axis.horizontal,
            itemCount: points.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, i) {
              final p = points[i];
              return SizedBox(
                width: 210,
                child: AppCard(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        children: [
                          InitialAvatar(
                            name: p.porterName ?? 'Грузчик',
                            size: 32,
                            background: AppColors.brandYellow,
                            foreground: AppColors.ink,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              p.porterName ?? 'Грузчик',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      MetaItem(
                        icon: Icons.my_location,
                        text:
                            '${p.point.lat.toStringAsFixed(5)}, ${p.point.lng.toStringAsFixed(5)}',
                        color: AppColors.muted,
                      ),
                      const SizedBox(height: 4),
                      MetaItem(
                        icon: Icons.schedule,
                        text: _ago(p.at),
                        color: AppColors.muted,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  String _ago(DateTime at) {
    final diff = DateTime.now().difference(at.toLocal());
    if (diff.inMinutes < 1) return 'только что';
    if (diff.inHours < 1) return '${diff.inMinutes} мин назад';
    if (diff.inDays < 1) return '${diff.inHours} ч назад';
    return '${diff.inDays} дн назад';
  }
}

class _MapCanvas extends StatelessWidget {
  const _MapCanvas({required this.points});

  final List<PorterLocation> points;

  @override
  Widget build(BuildContext context) {
    final lats = points.map((p) => p.point.lat);
    final lngs = points.map((p) => p.point.lng);
    final minLat = lats.reduce((a, b) => math.min(a, b));
    final maxLat = lats.reduce((a, b) => math.max(a, b));
    final minLng = lngs.reduce((a, b) => math.min(a, b));
    final maxLng = lngs.reduce((a, b) => math.max(a, b));
    const pad = 0.0008;
    final latSpan = math.max(maxLat - minLat, pad * 2);
    final lngSpan = math.max(maxLng - minLng, pad * 2);

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        return Stack(
          children: [
            const Positioned.fill(child: CustomPaint(painter: _GridPainter())),
            for (var i = 0; i < points.length; i++)
              _marker(points[i], i, w, h, minLat, maxLat, minLng, maxLng,
                  latSpan, lngSpan),
            Positioned(
              right: 10,
              bottom: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: const Text(
                  'схема · не масштаб',
                  style: TextStyle(color: Colors.white, fontSize: 11),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _marker(
    PorterLocation p,
    int index,
    double w,
    double h,
    double minLat,
    double maxLat,
    double minLng,
    double maxLng,
    double latSpan,
    double lngSpan,
  ) {
    final x = ((p.point.lng - minLng) / lngSpan * (w - 80))
        .clamp(8.0, math.max(8.0, w - 72))
        .toDouble();
    final y = ((maxLat - p.point.lat) / latSpan * (h - 96))
        .clamp(8.0, math.max(8.0, h - 84))
        .toDouble();
    return Positioned(
      left: x,
      top: y,
      child: Semantics(
        label: 'Грузчик ${p.porterName ?? index + 1} на карте',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: AppColors.brandBlue,
                borderRadius: BorderRadius.circular(AppRadius.pill),
                boxShadow: AppShadows.card,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.person_pin_circle,
                      size: 16, color: Colors.white),
                  const SizedBox(width: 4),
                  Text(
                    p.porterName ?? 'Грузчик ${index + 1}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.only(left: 8),
              child: Icon(Icons.place, color: AppColors.error, size: 30),
            ),
          ],
        ),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  const _GridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFFE8EEF6), Color(0xFFDCE6F2)],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, bg);

    final line = Paint()
      ..color = const Color(0xFFB9C7DA)
      ..strokeWidth = 1;
    const step = 42.0;
    for (var x = 0.0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
    }
    for (var y = 0.0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
    }
    final road = Paint()
      ..color = const Color(0xFFF8FAFC)
      ..strokeWidth = 16;
    canvas.drawLine(
      Offset(0, size.height * 0.62),
      Offset(size.width, size.height * 0.5),
      road,
    );
    canvas.drawLine(
      Offset(size.width * 0.42, 0),
      Offset(size.width * 0.5, size.height),
      road,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
