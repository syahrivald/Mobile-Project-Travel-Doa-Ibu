import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../core/coordinates.dart';
import '../services/travel_api.dart';
import '../services/location_tracking_service.dart';
import 'maps_my_location_sheet.dart';
import 'maps_track_muthawwif_view.dart';
import 'widgets/maps_canvas_view.dart';
import 'widgets/tracker_freshness.dart';

/// Label penugasan jemaah yang jujur membedakan tiga keadaan:
/// tidak punya grup, punya grup tetapi belum ada muthawwif, dan lengkap.
///
/// Nadia (tracker `group: Rombongan A`, tanpa muthawwif) tidak boleh lagi
/// dilabeli "Belum ada penugasan" karena itu menyiratkan tidak punya grup.
String assignmentLabelFor({
  required TrackerStatus? status,
  required String groupId,
  required String muthawwifName,
}) {
  switch (status) {
    case TrackerStatus.unauthorized:
      return 'Tidak punya akses';
    case TrackerStatus.network:
    case TrackerStatus.server:
      return 'Gagal memuat';
    case TrackerStatus.empty:
      return 'Belum ada grup';
    case TrackerStatus.ok:
    case null:
      break;
  }
  if (groupId.isEmpty) return 'Belum ada grup';
  if (muthawwifName.isEmpty) return '$groupId · belum ada muthawwif';
  return groupId;
}

class MapsPage extends StatefulWidget {
  final TravelApi? api;
  final VoidCallback? onBackToHome;

  /// Jarak minimum antar-refetch otomatis tracker (resume aplikasi / tab
  /// kembali aktif). Mencegah spam request saat pengguna berpindah tab atau
  /// membuka-menutup aplikasi berulang kali.
  final Duration trackerRefreshMinInterval;

  /// Sumber waktu yang bisa diganti pada test agar guard 30 detik dapat diuji
  /// tanpa menunggu waktu nyata.
  final DateTime Function()? nowProvider;

  const MapsPage({
    super.key,
    this.api,
    this.onBackToHome,
    this.trackerRefreshMinInterval = const Duration(seconds: 30),
    this.nowProvider,
  });

  @override
  State<MapsPage> createState() => _MapsPageState();
}

class _MapsPageState extends State<MapsPage> with WidgetsBindingObserver {
  static const Color _ink = Color(0xFF1E293B);
  static const Color _muted = Color(0xFF64748B);
  static const Color _green = Color(0xFF10B981);
  static const Color _red = Color(0xFFEF4444);

  // Status Lokasi & Koordinat Lapangan (hanya dari payload tracker).
  // Nilai contoh/default tidak pernah dipakai: bila belum ada data, UI
  // menampilkan "Belum diketahui".
  String _currentAddress = '';
  GeoCoordinate? _trackerLocation;
  GeoCoordinate? _deviceLocation;

  GeoCoordinate? get _activeLocation => _deviceLocation ?? _trackerLocation;
  String get _currentCoords =>
      _trackerLocation?.label ?? GeoCoordinate.unknownLabel;

  // Profil Jemaah & Rombongan (Dinamis dari Backend)
  String _userName = 'Zara';
  String _groupId = '';
  String _muthawwifName = '';
  List<Map<String, dynamic>> _peerMembers = const [];
  bool _hasAssignment = false;

  /// Status tracker terakhir. `null` berarti masih memuat.
  TrackerStatus? _trackerStatus;

  // State SOS & Timer
  bool _isSosActive = false;
  Timer? _sosTimer;
  int _sosDurationSeconds = 0;
  bool _isSendingLocation = false;

  LocationTrackingState _locationState = LocationTrackingState.idle;

  /// Waktu fix dari payload tracker (`last_location.updated_at`).
  ///
  /// Hanya sumber ini yang boleh dipakai untuk label umur dan status Live.
  /// Sebelumnya timestamp ack server lokal menimpa nilai ini sehingga data
  /// berumur 7 menit bisa tampil sebagai "Live Tracking".
  DateTime? _trackerFixAt;

  /// `location_status.state` yang dilaporkan server pada payload tracker
  /// (`gps_disabled`, `acquisition_failed`, `permission_denied`, ...).
  String? _serverLocationState;

  /// Waktu (sumber: [MapsPage.nowProvider]) saat request tracker terakhir
  /// dimulai. Dipakai guard anti-spam refetch otomatis.
  DateTime? _lastTrackerFetchAt;

  /// Sedang memuat ulang tracker di latar (indikator halus di kartu alamat).
  bool _isRefreshingTracker = false;

  /// Status `TickerMode` terakhir. TickerMode menjadi `true` lagi ketika tab
  /// peta kembali aktif; transisi false→true memicu refetch.
  bool _tickerModeEnabled = true;
  bool _didBuildOnce = false;

  DateTime _now() => widget.nowProvider?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadUserAndTrackerData();
    LocationTrackingService.instance.state.addListener(_onLocationStateChanged);
    LocationTrackingService.instance.lastPosition.addListener(_onPositionUpdated);
    LocationTrackingService.instance.permissionPermanentlyDenied
        .addListener(_onPermissionFlagsChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeStartLocation());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    final becameActive = _didBuildOnce && enabled && !_tickerModeEnabled;
    _tickerModeEnabled = enabled;
    _didBuildOnce = true;
    if (becameActive) {
      // Tab peta dibuka kembali: label umur lokasi tidak boleh tertinggal
      // sampai aplikasi di-cold start. Ditunda ke frame berikutnya karena
      // didChangeDependencies berjalan di tengah proses build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _refreshTrackerInBackground();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      _refreshTrackerInBackground();
    }
  }

  /// Refetch tracker dengan guard minimal [MapsPage.trackerRefreshMinInterval].
  ///
  /// Tidak menampilkan spinner besar: data lama tetap tampil dan hanya garis
  /// progres tipis di kartu alamat yang muncul selama request berjalan.
  Future<void> _refreshTrackerInBackground() async {
    if (widget.api == null || _isRefreshingTracker) return;
    final last = _lastTrackerFetchAt;
    if (last != null && _now().difference(last) < widget.trackerRefreshMinInterval) {
      return;
    }
    if (!mounted) return;
    setState(() => _isRefreshingTracker = true);
    try {
      await _loadTracker();
    } finally {
      if (mounted) setState(() => _isRefreshingTracker = false);
    }
  }

  void _onLocationStateChanged() {
    if (!mounted) return;
    setState(() => _locationState = LocationTrackingService.instance.state.value);
  }

  void _onPermissionFlagsChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _onPositionUpdated() {
    if (!mounted) return;
    final pos = LocationTrackingService.instance.lastPosition.value;
    if (pos == null) return;
    final coordinate = GeoCoordinate.tryParse(pos.latitude, pos.longitude);
    if (coordinate == null) return;
    setState(() {
      // Posisi perangkat hanya dipakai untuk pengiriman SOS/check-in.
      // Kartu dan marker tetap memakai `last_location` dari payload agar
      // UI, marker, dan server menunjuk titik yang sama.
      _deviceLocation = coordinate;
    });
  }

  Future<void> _maybeStartLocation({bool force = false}) async {
    if (widget.api?.client.token == null || LocationTrackingService.instance.isRunning) return;
    final service = LocationTrackingService.instance;

    // Hormati deny: rationale tidak muncul lagi sampai user menekan tombol
    // eksplisit (D1). Bila izin diblokir OS, arahkan ke Settings.
    if (service.permissionPermanentlyDenied.value) {
      if (mounted) await _showPermissionSettingsDialog();
      return;
    }
    if (!force && service.permissionPromptDeclined.value) return;

    final enable = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Aktifkan lokasi'),
        content: const Text('Lokasi dipakai untuk keselamatan jemaah dan dikirim berkala saat aplikasi aktif atau di background. Anda bisa menghentikannya lewat pengaturan izin Android.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Nanti'),
          ),
          FilledButton(
            key: const Key('enable-location-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Aktifkan'),
          ),
        ],
      ),
    );
    if (enable != true || !mounted) return;

    // Satu aksi user = satu permintaan izin.
    await service.start(widget.api!, userInitiated: true);
    if (!mounted) return;
    if (service.permissionPermanentlyDenied.value) {
      await _showPermissionSettingsDialog();
    }
  }

  Future<void> _showPermissionSettingsDialog() async {
    final open = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Izin lokasi diblokir'),
        content: const Text(
          'Android tidak lagi menampilkan dialog izin. Buka Pengaturan aplikasi '
          'lalu izinkan Lokasi (Saat menggunakan aplikasi) agar lokasi Anda '
          'dapat dibagikan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Tutup'),
          ),
          FilledButton(
            key: const Key('open-location-settings'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Buka Pengaturan'),
          ),
        ],
      ),
    );
    if (open == true) {
      await LocationTrackingService.instance.openAppSettings();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    LocationTrackingService.instance.state.removeListener(_onLocationStateChanged);
    LocationTrackingService.instance.lastPosition.removeListener(_onPositionUpdated);
    LocationTrackingService.instance.permissionPermanentlyDenied
        .removeListener(_onPermissionFlagsChanged);
    _sosTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadUserAndTrackerData() async {
    final user = TravelApi.currentUser;
    if (user != null) {
      final nameFirst = user.name.split(' ').first;
      setState(() {
        _userName = nameFirst;
      });
    }

    if (widget.api == null) {
      if (mounted) setState(() => _trackerStatus = TrackerStatus.ok);
      return;
    }
    await _loadTracker();
    await _loadMuthawwifAssignment();
  }

  /// Memuat tracker dan menyimpan statusnya apa adanya (tidak menelan error).
  Future<void> _loadTracker() async {
    final api = widget.api;
    if (api == null) return;
    _lastTrackerFetchAt = _now();
    final result = await api.getTracker();
    if (!mounted) return;
    setState(() {
      _trackerStatus = result.status;
      final hasPayload = result.status == TrackerStatus.ok ||
          result.status == TrackerStatus.empty;
      if (hasPayload) {
        _applyTrackerData(result.data);
      } else {
        _peerMembers = const [];
        _groupId = '';
        _trackerLocation = null;
        _currentAddress = '';
        _trackerFixAt = null;
        _serverLocationState = null;
      }
    });
  }

  void _applyTrackerData(Map<String, dynamic> tracker) {
    // Payload terbaru adalah sumber tunggal untuk koordinat kartu & marker.
    // Jangan pertahankan nilai lama bila payload tidak lagi memuat lokasi.
    _trackerLocation = null;
    _currentAddress = '';
    _trackerFixAt = null;
    _serverLocationState = null;
    _groupId = '';
    // Marker anggota ikut dibuang: payload tanpa `members` tidak boleh
    // menyisakan penanda lama dari respons sebelumnya (stale member).
    _peerMembers = const [];

    final rawStatus = tracker['location_status'];
    if (rawStatus is Map) {
      final state = rawStatus['state'];
      if (state is String && state.trim().isNotEmpty) {
        _serverLocationState = state.trim();
      }
    }

    if (tracker['identity'] != null) {
      final idData = tracker['identity'] as Map<String, dynamic>;
      if (idData['name'] != null) {
        _userName = (idData['name'] as String).split(' ').first;
      }
    }
    if (tracker['members'] is List) {
      _peerMembers = (tracker['members'] as List).cast<Map<String, dynamic>>();
    }
    if (tracker['group'] != null) {
      final grp = tracker['group'] as Map<String, dynamic>;
      if (grp['code'] != null) {
        _groupId = grp['code'].toString();
      } else if (grp['name'] != null) {
        _groupId = grp['name'].toString();
      }
    }
    final rawLoc = tracker['last_location'];
    final loc = rawLoc is Map ? rawLoc.cast<String, dynamic>() : null;
    if (loc != null) {
      _trackerLocation = GeoCoordinate.fromJson(loc);
      final updatedAt =
          loc['updated_at'] ?? loc['received_at'] ?? loc['recorded_at'];
      if (updatedAt is String) {
        _trackerFixAt = DateTime.tryParse(updatedAt)?.toLocal();
      }
      if (loc['address'] != null && loc['address'].toString().isNotEmpty) {
        _currentAddress = loc['address'].toString();
      } else if (loc['label'] != null && loc['label'].toString().isNotEmpty) {
        _currentAddress = loc['label'].toString();
      }
    }
  }

  Future<void> _loadMuthawwifAssignment() async {
    try {
      final muth = await widget.api!.myMuthawwif();
      if (!mounted) return;
      setState(() {
        _hasAssignment = muth != null && muth.name.isNotEmpty;
        _muthawwifName = muth?.name ?? '';
      });
    } catch (_) {}
  }

  /// Dipakai tombol "Coba lagi" — hanya untuk network/5xx.
  Future<void> _retryTracker() async {
    if (widget.api == null) return;
    setState(() => _trackerStatus = null);
    await _loadTracker();
  }

  String get _assignmentLabel => assignmentLabelFor(
        status: _trackerStatus,
        groupId: _groupId,
        muthawwifName: _muthawwifName,
      );

  void _triggerSos() {
    final coords = _activeLocation;
    if (coords == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Lokasi belum tersedia. Aktifkan lokasi lalu coba lagi.')),
      );
      return;
    }
    setState(() {
      _isSosActive = true;
      _sosDurationSeconds = 0;
    });

    _sosTimer?.cancel();
    _sosTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() {
        _sosDurationSeconds++;
      });
    });

    // Panggil API Backend POST /api/v1/me/sos
    widget.api?.sendSos(
      latitude: coords.latitude,
      longitude: coords.longitude,
      message: 'Panggilan Darurat Jemaah Lapangan - Mohon Bantuan Mutawwif Segera!',
    );

    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Peringatan SOS Darurat Terkirim ke Mutawwif Rombongan!',
          style: GoogleFonts.poppins(fontWeight: FontWeight.w600),
        ),
        backgroundColor: _red,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  void _cancelSos() {
    _sosTimer?.cancel();
    setState(() {
      _isSosActive = false;
      _sosDurationSeconds = 0;
    });

    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Panggilan Darurat Dibatalkan.',
          style: GoogleFonts.poppins(fontSize: 13),
        ),
        backgroundColor: const Color(0xFF64748B),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _handleCheckIn() async {
    final coords = _activeLocation;
    if (coords == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Lokasi belum tersedia. Check In dinonaktifkan.')),
      );
      return;
    }
    setState(() => _isSendingLocation = true);
    try {
      if (widget.api != null) {
        await widget.api!.sendLocation(
          latitude: coords.latitude,
          longitude: coords.longitude,
          accuracyM: 8.0,
        );
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.check_circle, color: Colors.white, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Check In berhasil dicatat di $_currentAddress',
                    style: GoogleFonts.poppins(fontSize: 12),
                  ),
                ),
              ],
            ),
            backgroundColor: _green,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Check In tersimpan offline pada koordinat ${coords.label}',
              style: GoogleFonts.poppins(fontSize: 12),
            ),
            backgroundColor: const Color(0xFF2563EB),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSendingLocation = false);
    }
  }

  String _formatTimer(int seconds) {
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  /// Gangguan lokasi yang harus terlihat di kartu alamat. Status dari server
  /// (`location_status.state`) dipakai lebih dulu karena layanan lokal bisa
  /// masih `running` beberapa detik setelah GPS dimatikan.
  String? get _locationIssue => locationIssueLabel(
        serverState: _serverLocationState,
        deviceState: _locationState,
      );

  void _showPeerDetail(Map<String, dynamic> peer) {
    final identity = peer['identity'];
    final name = (identity is Map ? identity['name'] as String? ?? '' : '').trim();
    final loc = peer['last_location'];
    final lat = loc is Map ? loc['latitude'] : null;
    final lng = loc is Map ? loc['longitude'] : null;
    final updated = loc is Map ? loc['updated_at'] as String? : null;
    final initials = name.isEmpty
        ? 'J'
        : name
            .split(RegExp(r'\s+'))
            .where((e) => e.isNotEmpty)
            .take(2)
            .map((e) => e[0])
            .join()
            .toUpperCase();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => Padding(
        key: const Key('peer-detail-sheet'),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: const Color(0xFF1F2937),
                  child: Text(
                    initials,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    name.isEmpty ? 'Anggota rombongan' : name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              lat == null || lng == null
                  ? GeoCoordinate.unknownLabel
                  : formatCoordinate(lat, lng),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              updated == null ? 'Waktu belum tersedia' : _peerAgeLabel(updated),
              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPeerListCard() {
    final peers = _peerMembers
        .where((p) => p['identity'] is Map && p['last_location'] is Map)
        .take(4)
        .toList();
    if (peers.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [BoxShadow(color: Color(0x1A000000), blurRadius: 8, offset: Offset(0, 2))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Anggota grup', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
          const SizedBox(height: 6),
          ...peers.asMap().entries.map((entry) {
            final index = entry.key;
            final p = entry.value;
            final identity = p['identity'] as Map;
            final name = (identity['name'] as String? ?? '').trim();
            final updated = (p['last_location'] as Map)['updated_at'] as String?;
            final age = updated == null ? 'waktu belum tersedia' : _peerAgeLabel(updated);
            return Material(
              color: Colors.transparent,
              child: InkWell(
                key: Key('peer-row-$index'),
                borderRadius: BorderRadius.circular(8),
                onTap: () => _showPeerDetail(p),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Row(children: [
                      const Icon(Icons.person_pin_circle, size: 18, color: Color(0xFF1F2937)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          name.isEmpty ? 'Anggota rombongan' : name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(age, style: const TextStyle(fontSize: 10, color: Color(0xFF94A3B8))),
                      const SizedBox(width: 2),
                      const Icon(Icons.chevron_right_rounded, size: 16, color: Color(0xFF94A3B8)),
                    ]),
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  String _peerAgeLabel(String iso) {
    final t = DateTime.tryParse(iso);
    if (t == null) return 'waktu belum tersedia';
    final diff = DateTime.now().difference(t.toLocal());
    if (diff.inMinutes < 1) return 'baru saja';
    if (diff.inMinutes < 60) return '${diff.inMinutes} mnt lalu';
    return '${diff.inHours} jam lalu';
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    // Jarak aman agar tombol pulau (Group, SOS, Person) memiliki ruang minimal 20px
    // di atas navbar mengambang di main.dart (tinggi 57 + margin bawah 17)
    final creamBottomPadding = 94.0 + bottomInset;
    // Tinggi total container krem: padding atas (16) + tinggi tombol SOS (72) + creamBottomPadding
    final creamHeight = 88.0 + creamBottomPadding;
    // Posisi kartu melayang (Check In atau SOS aktif) tepat 16px di atas puncak container krem
    final floatingCardBottom = creamHeight + 16.0;

    return Scaffold(
      backgroundColor: Colors.white,
      body: SizedBox.expand(
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 1. Peta Interaktif Canvas (Tile Provider Gratis CartoDB / OSM)
            Positioned.fill(
              child: MapsCanvasView(
                isSosActive: _isSosActive,
                showMuthawwif: _hasAssignment,
                onTapMuthawwif: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => MapsTrackMuthawwifView(
                        api: widget.api,
                        groupId: _groupId,
                        userLat: _trackerLocation?.latitude,
                        userLng: _trackerLocation?.longitude,
                      ),
                    ),
                  );
                },
                userLat: _trackerLocation?.latitude,
                userLng: _trackerLocation?.longitude,
                peerMembers: _peerMembers,
                onTapPeer: _showPeerDetail,
              ),
            ),

            // 2. Top Header (SOS Mode vs Normal Mode Sesuai Figma 1:1)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_isSosActive) ...[
                        // Floating Banner SOS Terkirim (Sesuai Figma Lampiran SOS Aktif)
                        _buildSosTopBanner(),
                        const SizedBox(height: 10),
                      ] else ...[
                        // Chip Profil Jemaah + Notifikasi + Menu (Sesuai Figma Normal)
                        _buildNormalTopBar(),
                        const SizedBox(height: 12),
                      ],
                      if (_showsTrackerBanner) ...[
                        _buildTrackerStatusCard(),
                        const SizedBox(height: 8),
                      ],
                      // Floating Card Alamat & Live Tracking
                      _buildAddressCard(),
                    ],
                  ),
                ),
              ),
            ),

            // 3. Bottom Cream Container & SOS Action Island (Sesuai Figma 1:1)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: EdgeInsets.fromLTRB(24, 16, 24, creamBottomPadding),
                decoration: const BoxDecoration(
                  color: Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(36)),
                  boxShadow: [
                    BoxShadow(
                      color: Color(0x1F000000),
                      blurRadius: 20,
                      offset: Offset(0, -4),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    // Tombol Kiri: Lacak Rombongan & Mutawwif
                    _buildIslandCircleButton(
                      icon: Icons.groups_rounded,
                      tooltip: 'Lacak Mutawwif & Rombongan',
                      onTap: () {
                        if (!_hasAssignment) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Belum ada penugasan muthawwif untuk akun ini.')),
                          );
                          return;
                        }
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => MapsTrackMuthawwifView(
                              api: widget.api,
                              groupId: _groupId,
                              userLat: _trackerLocation?.latitude,
                              userLng: _trackerLocation?.longitude,
                            ),
                          ),
                        );
                      },
                    ),

                    // Tombol Tengah: SOS Utama (Besar & Merah dengan glow halo)
                    GestureDetector(
                      onTap: _isSosActive ? null : _triggerSos,
                      child: Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(
                          color: _red,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: _red.withValues(alpha: _isSosActive ? 0.35 : 0.45),
                              blurRadius: _isSosActive ? 25 : 20,
                              spreadRadius: _isSosActive ? 6 : 0,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Center(
                          child: _isSosActive
                              ? Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      'SOS',
                                      style: GoogleFonts.poppins(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.white,
                                        height: 1.0,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '✓ Terkirim',
                                      style: GoogleFonts.poppins(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ],
                                )
                              : Text(
                                  'SOS',
                                  textAlign: TextAlign.center,
                                  style: GoogleFonts.poppins(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                        ),
                      ),
                    ),

                    // Tombol Kanan: Lokasi Saya
                    _buildIslandCircleButton(
                      icon: Icons.person_outline,
                      tooltip: 'Lokasi Saya',
                      onTap: () {
                        MapsMyLocationSheet.show(
                          context,
                          api: widget.api,
                          address: _currentAddress,
                          coordinates: _currentCoords,
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),

            // 4. Floating Check In Button (HANYA saat SOS tidak aktif)
            if (!_isSosActive)
              Positioned(
                left: 0,
                right: 0,
                bottom: floatingCardBottom,
                child: Center(
                  child: Material(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(30),
                    elevation: 4,
                    shadowColor: Colors.black.withValues(alpha: 0.15),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(30),
                      onTap: _isSendingLocation ? null : _handleCheckIn,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_isSendingLocation)
                              const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            else
                              const Icon(
                                Icons.check_circle_rounded,
                                color: Color(0xFF3B82F6),
                                size: 18,
                              ),
                            const SizedBox(width: 8),
                            Text(
                              'Check In',
                              style: GoogleFonts.poppins(
                                fontSize: 13,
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

            // 5. Floating SOS Alert Card (HANYA saat SOS aktif - Berada di atas container krem)
            if (_isSosActive)
              Positioned(
                left: 20,
                right: 20,
                bottom: floatingCardBottom,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: _red.withValues(alpha: 0.2)),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x14000000),
                        blurRadius: 16,
                        offset: Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFE4E6),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Center(
                          child: Icon(Icons.warning_amber_rounded, color: _red, size: 22),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    'SOS aktif',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.poppins(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: _ink,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFFE4E6),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    _formatTimer(_sosDurationSeconds),
                                    style: GoogleFonts.poppins(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: _red,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Menunggu respon mutawwif...',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.poppins(
                                fontSize: 11,
                                color: _muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _ink,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          side: const BorderSide(color: Color(0xFFE2E8F0)),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                        onPressed: _cancelSos,
                        child: Text(
                          'Batalkan',
                          style: GoogleFonts.poppins(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: _ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Top Banner saat SOS Aktif Sesuai Figma Prototype
  Widget _buildSosTopBanner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 14,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: const BoxDecoration(
              color: _ink,
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.location_on, color: Colors.white, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'SOS TERKIRIM',
                      style: GoogleFonts.poppins(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: _muted,
                        letterSpacing: 0.5,
                      ),
                    ),
                    Text(
                      'Baru saja',
                      style: GoogleFonts.poppins(
                        fontSize: 11,
                        color: _muted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  'Lokasi Sudah Dikirimkan ke Mutawwif',
                  style: GoogleFonts.poppins(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: _ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Tetap tenang dan tunggu di tempat. $_muthawwifName akan segera menghubungi Anda.',
                  style: GoogleFonts.poppins(
                    fontSize: 11,
                    color: _muted,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Top Bar Normal: Avatar Profil + Bell Notifikasi + Menu Hamburger
  Widget _buildNormalTopBar() {
    return Row(
      children: [
        // Chip Profil Jemaah. `Expanded` + `Align` memberi chip seluruh sisa
        // lebar setelah dua tombol kanan; `Flexible` + `Spacer` sebelumnya
        // membagi rata ruang sehingga label penugasan hanya mendapat ~57 px
        // dan terender "Rombon...".
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(30),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x1A000000),
                  blurRadius: 12,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircleAvatar(
                  radius: 18,
                  backgroundColor: Color(0xFFF1F5F9),
                  child: Icon(Icons.person, color: Color(0xFF64748B), size: 20),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Hi, $_userName',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.poppins(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: _ink,
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              _assignmentLabel,
                              key: const Key('assignment-label'),
                              maxLines: 2,
                              softWrap: true,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.poppins(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: _muted,
                              ),
                            ),
                          ),
                          const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 14,
                            color: _muted,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
        ),
      ),
        const SizedBox(width: 8),

        // Tombol Notifikasi
        _buildTopRoundButton(
          icon: Icons.notifications_none_rounded,
          showBadge: true,
          onTap: () {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Tidak ada notifikasi darurat baru.',
                  style: GoogleFonts.poppins(fontSize: 12),
                ),
                duration: const Duration(seconds: 1),
              ),
            );
          },
        ),
        const SizedBox(width: 8),

        // Tombol Menu Hamburger
        _buildTopRoundButton(
          icon: Icons.menu_rounded,
          onTap: () {
            MapsMyLocationSheet.show(
              context,
              api: widget.api,
              address: _currentAddress,
              coordinates: _currentCoords,
            );
          },
        ),
      ],
    );
  }

  bool get _showsTrackerBanner =>
      _trackerStatus != null && _trackerStatus != TrackerStatus.ok;

  /// Kartu status tracker: membedakan tanpa akses, gagal memuat, dan kosong.
  Widget _buildTrackerStatusCard() {
    final status = _trackerStatus;
    final (Key key, IconData icon, Color color, String title, String subtitle) =
        switch (status) {
          TrackerStatus.unauthorized => (
            const Key('tracker-state-unauthorized'),
            Icons.lock_outline_rounded,
            _red,
            'Tidak punya akses',
            'Akun ini tidak memiliki akses ke data pelacakan rombongan.',
          ),
          TrackerStatus.network || TrackerStatus.server => (
            const Key('tracker-state-error'),
            Icons.cloud_off_rounded,
            const Color(0xFFB45309),
            'Gagal memuat, coba lagi',
            'Periksa koneksi Anda, lalu muat ulang data penugasan.',
          ),
          TrackerStatus.empty => (
            const Key('tracker-state-empty'),
            Icons.groups_outlined,
            _muted,
            'Belum ada grup',
            'Akun ini belum terhubung ke rombongan mana pun.',
          ),
          TrackerStatus.ok || null => (
            const Key('tracker-state-ok'),
            Icons.check_circle_outline_rounded,
            _green,
            '',
            '',
          ),
        };

    if (status == null || status == TrackerStatus.ok) {
      return const SizedBox.shrink();
    }

    return Container(
      key: key,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.25)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 10,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: GoogleFonts.poppins(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: _ink,
                  ),
                ),
                Text(
                  subtitle,
                  style: GoogleFonts.poppins(
                    fontSize: 10,
                    color: _muted,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
          if (status == TrackerStatus.network ||
              status == TrackerStatus.server) ...[
            const SizedBox(width: 6),
            TextButton(
              key: const Key('tracker-retry'),
              onPressed: _retryTracker,
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFF2563EB),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                'Coba lagi',
                style: GoogleFonts.poppins(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Card Alamat & Status Live Tracking
  Widget _buildAddressCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 14,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Indikator halus saat tracker dimuat ulang di latar (resume / tab
          // kembali aktif). Tinggi tetap 2 px agar layout tidak melompat.
          SizedBox(
            height: 2,
            child: _isRefreshingTracker
                ? const LinearProgressIndicator(
                    key: Key('tracker-refresh-indicator'),
                    minHeight: 2,
                    backgroundColor: Color(0xFFE2E8F0),
                    valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF10B981)),
                  )
                : null,
          ),
          const SizedBox(height: 6),
          PresenceTicker(
            builder: (context, now) {
              final issue = _locationIssue;
              final live = issue == null &&
                  isLiveFix(
                    hasLocation: _trackerLocation != null,
                    fixAt: _trackerFixAt,
                    now: now,
                  );
              final headline = locationHeadline(
                issue: issue,
                deviceState: _locationState,
                hasLocation: _trackerLocation != null,
                live: live,
                address: _currentAddress,
              );
              final status = liveStatusLabel(
                live: live,
                fixAt: _trackerFixAt,
                now: now,
              );
              // Wrap: status turun ke baris kedua bila tidak muat, sehingga
              // tidak ada RenderFlex overflow di 360 dp maupun 402 dp.
              return Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 2,
                children: [
                  Text(
                    headline,
                    key: const Key('location-headline'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.poppins(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: _ink,
                    ),
                  ),
                  Text(
                    status,
                    key: const Key('location-status'),
                    maxLines: 1,
                    style: GoogleFonts.poppins(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: live ? _green : _muted,
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 2),
          Text(
            'Coordinates: $_currentCoords',
            style: GoogleFonts.poppins(fontSize: 10, color: _muted),
          ),
          if (_locationIssue == 'Izin lokasi ditolak') ...[
            const SizedBox(height: 2),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('location-permission-action'),
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => _maybeStartLocation(force: true),
                child: Text(
                  LocationTrackingService.instance.permissionPermanentlyDenied.value
                      ? 'Buka Pengaturan izin'
                      : 'Aktifkan izin lokasi',
                  style: GoogleFonts.poppins(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: _green,
                  ),
                ),
              ),
            ),
          ],
          if (_peerMembers.isNotEmpty) ...[
            const SizedBox(height: 6),
            _buildPeerListCard(),
          ],
        ],
      ),
    );
  }

  Widget _buildTopRoundButton({
    required IconData icon,
    required VoidCallback onTap,
    bool showBadge = false,
  }) {
    return Material(
      color: Colors.white,
      shape: const CircleBorder(),
      elevation: 2,
      shadowColor: Colors.black.withValues(alpha: 0.1),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 42,
          height: 42,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(icon, color: _ink, size: 20),
              if (showBadge)
                Positioned(
                  top: 9,
                  right: 9,
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: const BoxDecoration(
                      color: _red,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildIslandCircleButton({
    required IconData icon,
    required VoidCallback onTap,
    required String tooltip,
  }) {
    return Material(
      color: Colors.white,
      shape: const CircleBorder(),
      elevation: 2,
      shadowColor: Colors.black.withValues(alpha: 0.08),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Tooltip(
          message: tooltip,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(icon, color: _ink, size: 22),
          ),
        ),
      ),
    );
  }
}
