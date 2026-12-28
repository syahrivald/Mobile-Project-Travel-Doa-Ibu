import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

/// Penaik kontras untuk layar yang dilihat di bawah terik matahari. Tile-nya tetap
/// tile OSM yang sama, jadi tidak bergantung server lain.
const List<double> highContrastMapMatrix = <double>[
  1.45, 0, 0, 0, -52,
  0, 1.45, 0, 0, -52,
  0, 0, 1.45, 0, -52,
  0, 0, 0, 1, 0,
];

/// Lapisan peta OSM untuk halaman pemantauan admin & muthawwif.
class OsmTileLayer extends StatelessWidget {
  const OsmTileLayer({super.key, this.highContrast = false});

  final bool highContrast;

  @override
  Widget build(BuildContext context) {
    final layer = TileLayer(
      urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
      userAgentPackageName: 'com.traveldoaibu.app',
      maxZoom: 19,
    );
    if (!highContrast) return layer;
    return ColorFiltered(
      colorFilter: const ColorFilter.matrix(highContrastMapMatrix),
      child: layer,
    );
  }
}
