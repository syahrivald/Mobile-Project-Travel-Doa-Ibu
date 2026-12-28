import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:latlong2/latlong.dart' hide Path;

import 'osm_tile_layer.dart';

/// Peta Interaktif Makkah & Lapangan
/// Menggunakan provider tile peta asli gratis (CartoDB Voyager / OpenStreetMap)
/// Dilengkapi dengan layer marker real-time, polyline rute putus-putus, dan animasi radar SOS
class MapsCanvasView extends StatefulWidget {
  final bool showMuthawwif;
  final bool isSosActive;
  final VoidCallback? onCheckIn;
  final VoidCallback? onRecenter;
  final VoidCallback? onTapMuthawwif;
  final double? userLat;
  final double? userLng;
  final double? muthawwifLat;
  final double? muthawwifLng;
  final List<Map<String, dynamic>> peerMembers;
  final void Function(Map<String, dynamic> peer)? onTapPeer;

  /// Jarak aman dari tepi atas layar ke tombol kontrol peta.
  ///
  /// Header tiap halaman berbeda tinggi (maps_page punya chip profil + kartu
  /// alamat + opsional kartu tracker; maps_track_muthawwif_view hanya punya
  /// satu top bar). Nilai hardcoded `top: 130` dulu menaruh tombol di dalam
  /// area header sehingga tertutup secara hit-test. Sekarang pemanggil
  /// mengukur tinggi header aktual dan meneruskannya lewat parameter ini.
  final double controlsTopInset;

  /// Jarak aman dari tepi bawah, dipakai agar kontrol tidak bertabrakan
  /// dengan tombol Check In / SOS / bottom sheet pada halaman pemanggil.
  final double controlsBottomInset;

  const MapsCanvasView({
    super.key,
    this.showMuthawwif = false,
    this.isSosActive = false,
    this.onCheckIn,
    this.onRecenter,
    this.onTapMuthawwif,
    this.userLat,
    this.userLng,
    this.muthawwifLat,
    this.muthawwifLng,
    this.peerMembers = const [],
    this.onTapPeer,
    this.controlsTopInset = 0,
    this.controlsBottomInset = 200,
  });

  @override
  State<MapsCanvasView> createState() => _MapsCanvasViewState();
}

class _MapsCanvasViewState extends State<MapsCanvasView> with SingleTickerProviderStateMixin {
  late final MapController _mapController;

  /// Peta sudah pernah dipusatkan ke posisi pengguna. Bila posisi baru tersedia
  /// setelah peta tampil (GPS butuh beberapa detik), peta dipusatkan SATU kali;
  /// setelah itu tidak ikut bergerak agar pengguna bebas menggeser peta.
  bool _centeredOnUser = false;
  late final AnimationController _pulseController;

  // Mode Tile Provider (0: OpenStreetMap Standard, 1: CARTO Light)
  int _tileProviderIndex = 0;

  static const _osmUrl = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  // Mode kedua TIDAK memakai host tile lain: `{s}.tile.openstreetmap.fr/hot`
  // menjawab 500 dan `tile.openstreetmap.fr/hot` 404 (uji 10 Des 2026),
  // sedangkan basemaps.cartocdn.com membalas tile ber-watermark pada perangkat
  // uji. Kontras ditingkatkan lewat filter warna pada tile yang sama sehingga
  // hasilnya deterministik dan tidak bergantung server pihak ketiga.
  static const _highContrastMatrix = highContrastMapMatrix;

  // Ka'bah Koordinat Resmi Masjidil Haram
  static const _kabahCoord = LatLng(21.4225, 39.8262);

  LatLng? get _userCoord {
    final lat = widget.userLat;
    final lon = widget.userLng;
    if (lat == null || lon == null) return null;
    if (!lat.isFinite || !lon.isFinite) return null;
    if (lat < -90 || lat > 90 || lon < -180 || lon > 180) return null;
    return LatLng(lat, lon);
  }

  LatLng? get _muthawwifCoord {
    final lat = widget.muthawwifLat;
    final lon = widget.muthawwifLng;
    if (lat == null || lon == null) return null;
    if (!lat.isFinite || !lon.isFinite) return null;
    if (lat < -90 || lat > 90 || lon < -180 || lon > 180) return null;
    return LatLng(lat, lon);
  }

  /// Koordinat anggota rombongan yang valid, atau null bila payload tidak
  /// memuat lokasi yang bisa dipakai. Marker anggota hanya dirender dari data
  /// nyata — tidak ada titik contoh.
  LatLng? _peerCoord(Map<String, dynamic> peer) {
    final loc = peer['last_location'];
    if (loc is! Map) return null;
    final lat = loc['latitude'];
    final lng = loc['longitude'];
    if (lat is! num || lng is! num) return null;
    final latD = lat.toDouble();
    final lngD = lng.toDouble();
    if (!latD.isFinite || !lngD.isFinite) return null;
    if (latD < -90 || latD > 90 || lngD < -180 || lngD > 180) return null;
    return LatLng(latD, lngD);
  }

  String _peerName(Map<String, dynamic> peer) {
    final identity = peer['identity'];
    final raw = identity is Map ? identity['name'] as String? ?? '' : '';
    return raw.trim().isEmpty ? 'rombongan' : raw.trim();
  }

  String _peerInitials(Map<String, dynamic> peer) {
    final name = _peerName(peer);
    if (name == 'rombongan') return 'J';
    return name
        .split(RegExp(r'\s+'))
        .where((e) => e.isNotEmpty)
        .take(2)
        .map((e) => e[0])
        .join()
        .toUpperCase();
  }

  LatLng? get _midpointCoord {
    final user = _userCoord;
    final muthawwif = _muthawwifCoord;
    if (user != null && muthawwif != null) {
      return LatLng(
        (user.latitude + muthawwif.latitude) / 2,
        (user.longitude + muthawwif.longitude) / 2,
      );
    }
    return user ?? muthawwif;
  }

  /// Jarak garis lurus antara jemaah dan muthawwif, hanya bila kedua titik
  /// berasal dari data nyata. Tidak ada nilai jarak contoh.
  double? get _distanceKm {
    final user = _userCoord;
    final muthawwif = _muthawwifCoord;
    if (user == null || muthawwif == null) return null;
    const earthRadiusKm = 6371.0;
    final dLat = (muthawwif.latitude - user.latitude) * math.pi / 180.0;
    final dLon = (muthawwif.longitude - user.longitude) * math.pi / 180.0;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(user.latitude * math.pi / 180.0) *
            math.cos(muthawwif.latitude * math.pi / 180.0) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return earthRadiusKm * c;
  }

  @override
  void initState() {
    super.initState();
    _mapController = MapController();
    _centeredOnUser = _userCoord != null;
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    if (widget.isSosActive) {
      _pulseController.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant MapsCanvasView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final user = _userCoord;
    if (!_centeredOnUser && user != null && !widget.showMuthawwif) {
      _centeredOnUser = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        try {
          _mapController.move(user, 16.5);
        } catch (_) {
          // Peta belum siap; tombol pusatkan tetap bisa dipakai.
        }
      });
    }
    if (widget.peerMembers.isNotEmpty &&
        !identical(oldWidget.peerMembers, widget.peerMembers)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final points = <LatLng>[];
        final user = _userCoord;
        if (user != null) points.add(user);
        for (final peer in widget.peerMembers) {
          final coord = _peerCoord(peer);
          if (coord != null) points.add(coord);
        }
        if (points.isEmpty) return;
        final lat = points.map((p) => p.latitude).reduce((a, b) => a + b) / points.length;
        final lng = points.map((p) => p.longitude).reduce((a, b) => a + b) / points.length;
        try {
          _mapController.move(LatLng(lat, lng), 15.2);
        } catch (_) {
          // Peta belum siap; posisi awal tetap dipakai.
        }
      });
    }
    if (widget.isSosActive && !_pulseController.isAnimating) {
      _pulseController.repeat();
    } else if (!widget.isSosActive && _pulseController.isAnimating) {
      _pulseController.stop();
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _mapController.dispose();
    super.dispose();
  }

  void _zoomIn() {
    final curZoom = _mapController.camera.zoom;
    _mapController.move(_mapController.camera.center, (curZoom + 0.8).clamp(3.0, 19.0));
  }

  void _zoomOut() {
    final curZoom = _mapController.camera.zoom;
    _mapController.move(_mapController.camera.center, (curZoom - 0.8).clamp(3.0, 19.0));
  }

  void _recenter() {
    final user = _userCoord;
    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Lokasi belum tersedia.')),
      );
      return;
    }
    _mapController.move(user, 16.5);
    widget.onRecenter?.call();
  }

  /// Kontrol peta versi kompak untuk layar yang tidak menyisakan ruang
  /// vertikal (mis. 360x640 dp dengan header tinggi + panel bawah).
  /// Bottom sheet adalah route overlay, jadi seluruh kontrol berada di atas
  /// header maupun panel dan tetap bisa ditekan.
  void _openCompactControls(BuildContext sheetHost) {
    showModalBottomSheet<void>(
      context: sheetHost,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        void close() => Navigator.of(sheetCtx).pop();
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: Colors.black12,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _buildControlButton(
                      key: const Key('map-control-zoom-in'),
                      icon: Icons.add_rounded,
                      tooltip: 'Perbesar',
                      onTap: () {
                        close();
                        _zoomIn();
                      },
                    ),
                    _buildControlButton(
                      key: const Key('map-control-zoom-out'),
                      icon: Icons.remove_rounded,
                      tooltip: 'Perkecil',
                      onTap: () {
                        close();
                        _zoomOut();
                      },
                    ),
                    _buildControlButton(
                      key: const Key('map-control-layers'),
                      icon: Icons.layers_rounded,
                      tooltip: 'Mode Kontras Peta',
                      onTap: () {
                        close();
                        _toggleTileProvider();
                      },
                    ),
                    _buildControlButton(
                      key: const Key('map-control-recenter'),
                      icon: Icons.my_location_rounded,
                      tooltip: 'Pusatkan ke Lokasi Saya',
                      onTap: () {
                        close();
                        _recenter();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'Kontrol peta',
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Jumlah tile yang gagal dimuat pada sesi ini; dipakai untuk diagnosis
  /// (URL, status, kamera) tanpa menelan error diam-diam.
  int _tileErrorCount = 0;

  void _toggleTileProvider() {
    // Simpan kamera: mengganti urlTemplate membangun ulang TileLayer dan pada
    // perangkat uji kamera kembali ke initialCenter (laut di 0,0) sehingga
    // peta tampak kosong. Kamera dipulihkan setelah frame berikutnya.
    final center = _mapController.camera.center;
    final zoom = _mapController.camera.zoom;
    setState(() {
      _tileProviderIndex = (_tileProviderIndex + 1) % 2;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _mapController.move(center, zoom);
    });
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _tileProviderIndex == 0
              ? 'Peta: tampilan normal'
              : 'Peta: kontras tinggi (filter warna)',
          style: GoogleFonts.poppins(fontSize: 12),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// Tile OSM yang sama; mode kedua menaikkan kontras lewat filter warna.
  Widget _buildTileLayer() {
    final layer = TileLayer(
      urlTemplate: _osmUrl,
      subdomains: const [],
      userAgentPackageName: 'com.traveldoaibu.app',
      maxZoom: 19,
      errorTileCallback: (tile, error, stackTrace) {
        _tileErrorCount++;
        final cam = _mapController.camera;
        debugPrint(
          'TILE_ERROR count=$_tileErrorCount '
          'z=${tile.coordinates.z} x=${tile.coordinates.x} y=${tile.coordinates.y} '
          'center=${cam.center.latitude.toStringAsFixed(4)},'
          '${cam.center.longitude.toStringAsFixed(4)} zoom=${cam.zoom.toStringAsFixed(2)} '
          'error=$error',
        );
      },
    );
    if (_tileProviderIndex == 0) return layer;
    return ColorFiltered(
      colorFilter: const ColorFilter.matrix(_highContrastMatrix),
      child: layer,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // 1. Engine Peta Asli Gratis (FlutterMap)
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: widget.showMuthawwif
                ? (_midpointCoord ?? _kabahCoord)
                : (_userCoord ?? _kabahCoord),
            initialZoom: widget.showMuthawwif ? 16.0 : 16.5,
            minZoom: 4.0,
            maxZoom: 19.0,
            interactionOptions: const InteractionOptions(
              flags: InteractiveFlag.all,
            ),
          ),
          children: [
            // Tile Layer Peta Dunia Nyata (100% Bebas API Key)
            _buildTileLayer(),

            // Polyline Rute Lacak Mutawwif (Putus-putus Biru)
            if (widget.showMuthawwif && _userCoord != null && _muthawwifCoord != null)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: [_userCoord!, _muthawwifCoord!],
                    strokeWidth: 3.5,
                    color: const Color(0xFF3B82F6),
                    pattern: StrokePattern.dashed(segments: const [8, 5]),
                  ),
                ],
              ),

            // Marker layer dekoratif (Ka'bah, Mutawwif, jarak, posisi user).
            //
            // Marker anggota TIDAK ikut di layer ini: layer ini berada di
            // bawah layer marker anggota (lihat layer terakhir di children).
            // Sebelumnya marker anggota berada di urutan pertama sehingga
            // marker "Anda • Jemaah" (150x150) dan label Ka'bah menutupi dan
            // menelan tap marker anggota yang koordinatnya bertumpuk.
            MarkerLayer(
              key: const Key('map-marker-layer-decoration'),
              markers: [
                // Marker Ka'bah di Masjidil Haram
                Marker(
                  point: _kabahCoord,
                  width: 90,
                  height: 60,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: const Color(0xFFEAB308), width: 1.5),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x33000000),
                              blurRadius: 6,
                              offset: Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Center(
                          child: Container(
                            width: 22,
                            height: 4,
                            color: const Color(0xFFEAB308),
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(4),
                          boxShadow: const [
                            BoxShadow(color: Color(0x1A000000), blurRadius: 4),
                          ],
                        ),
                        child: Text(
                          'Ka\'bah',
                          style: GoogleFonts.poppins(
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF1E293B),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Marker Mutawwif (hanya bila koordinat payload tersedia)
                if (widget.showMuthawwif && _muthawwifCoord != null)
                  Marker(
                    point: _muthawwifCoord!,
                    width: 120,
                    height: 95,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.onTapMuthawwif,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Tag Pill "Mutawaf"
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF10B981),
                              borderRadius: BorderRadius.circular(12),
                              boxShadow: const [
                                BoxShadow(color: Color(0x1F000000), blurRadius: 4),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.shield, color: Colors.white, size: 10),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    'Mutawaf',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.poppins(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 3),
                          // Avatar Lingkaran Hijau
                          Container(
                            width: 46,
                            height: 46,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: const Color(0xFF10B981), width: 3),
                              color: Colors.white,
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x26000000),
                                  blurRadius: 8,
                                  offset: Offset(0, 4),
                                ),
                              ],
                            ),
                            child: const CircleAvatar(
                              backgroundColor: Color(0xFFE2E8F0),
                              child: Icon(Icons.person, color: Color(0xFF10B981), size: 26),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                // Badge Jarak Mengambang di Titik Tengah Rute (jarak dihitung
                // dari koordinat payload, bukan angka contoh).
                if (_midpointCoord != null && _distanceKm != null)
                  Marker(
                    point: _midpointCoord!,
                    width: 110,
                    height: 36,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x1F000000),
                            blurRadius: 8,
                            offset: Offset(0, 3),
                          ),
                        ],
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.directions_walk_rounded, color: Color(0xFF3B82F6), size: 16),
                          const SizedBox(width: 4),
                          Text(
                            '${_distanceKm!.toStringAsFixed(1).replaceAll('.', ',')} km',
                            style: GoogleFonts.poppins(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFF1E293B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                // Marker Posisi User (Jemaah) — hanya dari payload
                if (_userCoord != null)
                  Marker(
                    point: _userCoord!,
                  width: 150,
                  height: 150,
                  child: AnimatedBuilder(
                    animation: _pulseController,
                    builder: (context, child) {
                      final val = _pulseController.value;
                      return Stack(
                        alignment: Alignment.center,
                        children: [
                          // Gelombang Sinyal Merah Darurat jika SOS Aktif
                          if (widget.isSosActive)
                            Container(
                              width: 60 + (val * 85),
                              height: 60 + (val * 85),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: const Color(0xFFEF4444).withValues(alpha: 0.35 * (1.0 - val)),
                                border: Border.all(
                                  color: const Color(0xFFEF4444).withValues(alpha: 0.6 * (1.0 - val)),
                                  width: 2,
                                ),
                              ),
                            ),

                          // Sight Cone Radar Arah Pandang (Sudut ke arah Ka'bah)
                          Transform.rotate(
                            angle: -math.pi / 4,
                            child: CustomPaint(
                              size: const Size(90, 90),
                              painter: _SightConePainter(),
                            ),
                          ),

                          // Lingkaran Denyut Biru Radar Normal
                          if (!widget.isSosActive)
                            Container(
                              width: 38 + (val * 32),
                              height: 38 + (val * 32),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: const Color(0xFF3B82F6).withValues(alpha: 0.25 * (1.0 - val)),
                                border: Border.all(
                                  color: const Color(0xFF3B82F6).withValues(alpha: 0.45 * (1.0 - val)),
                                  width: 1.5,
                                ),
                              ),
                            ),

                          // Avatar Utama Jemaah
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.white,
                                  border: Border.all(
                                    color: widget.isSosActive ? const Color(0xFFEF4444) : const Color(0xFFF59E0B),
                                    width: 3,
                                  ),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color(0x26000000),
                                      blurRadius: 8,
                                      offset: Offset(0, 4),
                                    ),
                                  ],
                                ),
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    const CircleAvatar(
                                      radius: 18,
                                      backgroundColor: Color(0xFF0F172A),
                                      child: Icon(Icons.person, color: Colors.white, size: 22),
                                    ),
                                    // Dot Pin Posisi
                                    Positioned(
                                      bottom: 0,
                                      right: 0,
                                      child: Container(
                                        width: 12,
                                        height: 12,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: widget.isSosActive ? const Color(0xFFEF4444) : const Color(0xFF10B981),
                                          border: Border.all(color: Colors.white, width: 2),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 3),
                              // Label "Anda • Jemaah"
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFEF3C7),
                                  borderRadius: BorderRadius.circular(10),
                                  boxShadow: const [
                                    BoxShadow(color: Color(0x14000000), blurRadius: 4),
                                  ],
                                ),
                                child: Text(
                                  'Anda • Jemaah',
                                  style: GoogleFonts.poppins(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w700,
                                    color: const Color(0xFF92400E),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),

            // Marker layer anggota rombongan — child TERAKHIR FlutterMap.
            //
            // Urutan children menentukan urutan hit-test: Stack menguji child
            // terakhir lebih dulu. Dengan layer ini di paling atas, tap pada
            // marker anggota tidak lagi ditelan tile/marker dekoratif atau
            // gesture pan/zoom peta yang berada di bawahnya.
            MarkerLayer(
              key: const Key('map-marker-layer-peers'),
              markers: [
                for (final (index, peer) in widget.peerMembers.indexed)
                  if (_peerCoord(peer) != null)
                    Marker(
                      point: _peerCoord(peer)!,
                      width: 64,
                      height: 64,
                      child: Semantics(
                        button: true,
                        label: 'Anggota ${_peerName(peer)}',
                        child: GestureDetector(
                          key: Key('peer-marker-$index'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => widget.onTapPeer?.call(peer),
                          child: SizedBox.expand(
                            child: Center(
                              child: Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF1F2937),
                                  shape: BoxShape.circle,
                                  border: Border.all(color: Colors.white, width: 2),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color(0x33000000),
                                      blurRadius: 6,
                                      offset: Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: Center(
                                  child: Text(
                                    _peerInitials(peer),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
              ],
            ),
          ],
        ),

        // 2. Tombol Navigasi Mengambang di Kanan (Ganti Layer, Zoom +, Zoom -, Kompas)
        //
        // Posisi dihitung dari inset yang diteruskan halaman pemanggil, bukan
        // angka hardcoded. Dulu `top: 130` menaruh kolom ini di bawah header
        // maps_page (yang tingginya ±182 px tanpa kartu tracker, ±254 px
        // dengannya) sehingga seluruh tombol tertutup dan tidak bisa di-tap.
        //
        // Layar kecil (mis. 360x640 dp: header 320 dp + panel krem 253 dp)
        // menyisakan pita peta ±67 dp, tidak cukup untuk kolom 222 dp. Karena
        // itu tata letak dipilih dari ruang yang benar-benar tersedia: kolom
        // vertikal bila muat, kalau tidak jadi baris horizontal di atas panel.
        Positioned.fill(
          child: LayoutBuilder(
            builder: (context, constraints) {
              const double btnSize = 48.0;
              const double gapMain = 12.0;
              const double gapSmall = 6.0;
              const double columnHeight =
                  btnSize * 4 + gapMain + gapSmall + gapMain; // 222 dp

              final double topInset =
                  widget.controlsTopInset.clamp(0.0, constraints.maxHeight);
              final double bottomInset =
                  widget.controlsBottomInset.clamp(0.0, constraints.maxHeight);
              final double available =
                  constraints.maxHeight - topInset - bottomInset;

              final bool vertical = available >= columnHeight;
              final double blockHeight = vertical ? columnHeight : btnSize;
              const double blockWidth = btnSize;

              // Jangan pernah melewati batas bawah: kalau tidak muat, geser ke atas.
              final double maxTop =
                  constraints.maxHeight - bottomInset - blockHeight;
              final double top = (vertical && topInset <= maxTop)
                  ? topInset
                  : maxTop.clamp(0.0, constraints.maxHeight);

              final double right = (constraints.maxWidth - blockWidth)
                  .clamp(0.0, constraints.maxWidth) < 16.0
                  ? 4.0
                  : 16.0;

              final List<Widget> buttons = <Widget>[
                // Ganti Provider Tile (CartoDB / OSM)
                _buildControlButton(
                  key: const Key('map-control-layers'),
                  icon: Icons.layers_rounded,
                  tooltip: 'Ganti Provider Peta',
                  onTap: _toggleTileProvider,
                ),
                // Zoom In (+)
                _buildControlButton(
                  key: const Key('map-control-zoom-in'),
                  icon: Icons.add_rounded,
                  tooltip: 'Perbesar',
                  onTap: _zoomIn,
                ),
                // Zoom Out (-)
                _buildControlButton(
                  key: const Key('map-control-zoom-out'),
                  icon: Icons.remove_rounded,
                  tooltip: 'Perkecil',
                  onTap: _zoomOut,
                ),
                // Recenter Kompas / Lokasi Jemaah
                _buildControlButton(
                  key: const Key('map-control-recenter'),
                  icon: Icons.my_location_rounded,
                  tooltip: 'Pusatkan ke Lokasi Saya',
                  onTap: _recenter,
                ),
              ];

              final Widget controls = vertical
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        buttons[0],
                        const SizedBox(height: gapMain),
                        buttons[1],
                        const SizedBox(height: gapSmall),
                        buttons[2],
                        const SizedBox(height: gapMain),
                        buttons[3],
                      ],
                    )
                  // Ruang tidak cukup untuk kolom (layar 360x640: pita peta hanya
                  // ±67 dp dan pil Check In menutupi sisa kanan). Satu tombol
                  // kompak membuka bottom sheet berisi keempat kontrol; sheet
                  // adalah route overlay sehingga berada di atas header & panel.
                  : Builder(
                      builder: (ctx) => _buildControlButton(
                        key: const Key('map-controls-compact'),
                        icon: Icons.tune_rounded,
                        tooltip: 'Kontrol Peta',
                        onTap: () => _openCompactControls(ctx),
                      ),
                    );

              return Stack(
                children: [
                  Positioned(
                    right: right,
                    top: top,
                    child: controls,
                  ),
                ],
              );
            },
          ),
        ),

        // 3. Tombol Check In Mengambang (Opsional dari parameter)
        if (widget.onCheckIn != null && !widget.showMuthawwif && !widget.isSosActive)
          Positioned(
            left: 0,
            right: 0,
            bottom: 230,
            child: Center(
              child: Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                elevation: 3,
                shadowColor: Colors.black.withValues(alpha: 0.15),
                child: InkWell(
                  onTap: widget.onCheckIn,
                  borderRadius: BorderRadius.circular(20),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.check_circle_rounded, color: Color(0xFF3B82F6), size: 18),
                        const SizedBox(width: 6),
                        Text(
                          'Check In',
                          style: GoogleFonts.poppins(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF3B82F6),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildControlButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    Key? key,
  }) {
    return Material(
      key: key,
      color: Colors.white,
      shape: const CircleBorder(),
      elevation: 3,
      shadowColor: Colors.black.withValues(alpha: 0.12),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Tooltip(
          message: tooltip,
          child: SizedBox(
            width: 42,
            height: 42,
            child: Icon(icon, color: const Color(0xFF1E293B), size: 20),
          ),
        ),
      ),
    );
  }
}

/// Painter Radar Sight Cone (Arah Pandang Jemaah)
class _SightConePainter extends CustomPainter {
  /// Cone ini murni dekoratif. Tanpa override ini `RenderCustomPaint`
  /// menganggap seluruh kotak 90x90 sebagai area ter-hit dan menelan tap
  /// menuju marker anggota yang berada di dekat posisi user.
  @override
  bool hitTest(Offset position) => false;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFF3B82F6).withValues(alpha: 0.35),
          const Color(0xFF3B82F6).withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: 45));

    final path = Path()
      ..moveTo(center.dx, center.dy)
      ..arcTo(
        Rect.fromCircle(center: center, radius: 45),
        -math.pi / 4,
        math.pi / 2,
        false,
      )
      ..close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
