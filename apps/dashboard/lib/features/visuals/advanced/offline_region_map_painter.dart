import 'dart:math' as math;

import 'package:dashboard_visualization_engine/visualization_engine.dart';
import 'package:material_ui/material_ui.dart';

final class OfflineRegionMapPainter extends CustomPainter {
  const OfflineRegionMapPainter({
    required this.regions,
    required this.fill,
    required this.outline,
  });

  final Set<String> regions;
  final Color fill;
  final Color outline;

  static final _paths = <String, Path>{
    for (final region in OfflineRegionGeometry.regions)
      region: _projectRegion(region),
  };

  static Path _projectRegion(String region) {
    final path = Path()..fillType = PathFillType.evenOdd;
    for (final ring in OfflineRegionGeometry.rings(region)) {
      final first = ring.first;
      path.moveTo(first.longitude + 180, 90 - first.latitude);
      for (final point in ring.skip(1)) {
        path.lineTo(point.longitude + 180, 90 - point.latitude);
      }
      path.close();
    }
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width / 360, size.height / 180);
    if (scale <= 0 || !scale.isFinite) return;
    final coast = Paint()
      ..color = outline
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.75 / scale;
    final highlight = Paint()..color = fill;
    canvas.save();
    canvas.translate(
      (size.width - 360 * scale) / 2,
      (size.height - 180 * scale) / 2,
    );
    canvas.scale(scale);
    for (final entry in _paths.entries) {
      if (regions.contains(entry.key)) canvas.drawPath(entry.value, highlight);
      canvas.drawPath(entry.value, coast);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant OfflineRegionMapPainter oldDelegate) =>
      oldDelegate.fill != fill ||
      oldDelegate.outline != outline ||
      oldDelegate.regions.length != regions.length ||
      !oldDelegate.regions.containsAll(regions);
}
