import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../core/api_client.dart';
import '../core/coordinates.dart';
import '../services/sos_intent.dart';
import '../services/travel_api.dart';
import '../services/location_tracking_service.dart';
import 'maps_my_location_sheet.dart';
import 'maps_track_muthawwif_view.dart';
import 'sos/sos_pages.dart';
import 'widgets/maps_canvas_view.dart';
import 'widgets/tracker_freshness.dart';

/// Keadaan pengiriman SOS dari perangkat ke server. Banner tidak boleh
/// mengatakan "terkirim" sebelum server benar-benar mengonfirmasi.
enum SosDeliveryPhase { sending, sent, failed }

/// Pesan ramah saat pembatalan SOS gagal — dibedakan per sebab supaya pengguna
/// tahu apakah harus login ulang, menunggu, atau mencoba lagi (BUG-038).
String sosCancelErrorMessage(ApiException e) {
  final code = e.statusCode;
  if (code == null) {
    return e.message.isNotEmpty
        ? e.message
        : 'Tidak dapat terhubung ke server. SOS masih aktif — coba lagi.';
  }
  if (code == 401) {
    return 'Sesi Anda berakhir. Silakan masuk kembali, lalu batalkan SOS.';
  }
  if (code == 403) {
    return 'Hanya akun jemaah yang dapat membatalkan SOS.';
  }
  if (code == 429) {
    return e.message.isNotEmpty
        ? e.message
        : 'Terlalu banyak percobaan. Coba lagi sebentar.';
  }
  if (code >= 500) {
    return 'Server sedang bermasalah ($code). SOS masih aktif — coba lagi beberapa saat.';
  }
  return e.message.isNotEmpty ? e.message : 'SOS belum dibatalkan. Coba lagi.';
}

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

  /// Waktu fix GPS perangkat terakhir (timestamp dari GPS, bukan waktu terima).
  DateTime? _deviceFixAt;

  GeoCoordinate? get _activeLocation => _deviceLocation ?? _trackerLocation;

  /// Titik "Anda" di peta: posisi PALING BARU antara GPS perangkat dan
  /// `last_location` server. GPS perangkat biasanya lebih baru (dulu marker
  /// hanya memakai salinan server sehingga tertinggal sampai halaman dibuka ulang).
  /// Saat izin lokasi ditolak / GPS mati, tidak ada titik yang ditampilkan seolah
  /// posisi saat ini (QA A-41); lokasi terakhir tetap terbaca di kartu beserta umurnya.
  GeoCoordinate? get _markerLocation {
    if (_locationState == LocationTrackingState.permissionDenied ||
        _locationState == LocationTrackingState.gpsDisabled) {
      return null;
    }
    final device = _deviceLocation;
    final server = _trackerLocation;
    if (device == null) return server;
    if (server == null) return device;
    final deviceAt = _deviceFixAt;
    final serverAt = _trackerFixAt;
    if (deviceAt == null) return server;
    if (serverAt == null) return device;
    return deviceAt.isAfter(serverAt) ? device : server;
  }

  /// Lokasi anggota rombongan (dari server) diperbarui berkala selama peta tampil.
  Timer? _trackerRefreshTimer;
  bool _approximateWarned = false;
  String get _currentCoords =>
      _trackerLocation?.label ?? GeoCoordinate.unknownLabel;

  // Profil Jemaah & Rombongan (Dinamis dari Backend)
  String _userName = 'Jemaah';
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
  bool _sosSending = false;
  /// Permintaan batal SOS sedang dikirim ke server — tombol dinonaktifkan agar
  /// tidak mengirim pembatalan ganda.
  bool _sosCancelling = false;
  SosDeliveryPhase? _sosDeliveryPhase;
  double? _deviceAccuracyM;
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

  /// Waktu status server itu berlaku (`location_status.updated_at` atau
  /// `updated_at` payload). Dipakai agar status lama tidak menimpa observasi
  /// lokal yang lebih baru (F-3).
  DateTime? _serverLocationStateAt;

  /// Waktu (sumber: [MapsPage.nowProvider]) saat request tracker terakhir
  /// dimulai. Dipakai guard anti-spam refetch otomatis.
  DateTime? _lastTrackerFetchAt;

  /// Sedang memuat ulang tracker di latar (indikator halus di kartu alamat).
  bool _isRefreshingTracker = false;

  /// Status `TickerMode` terakhir. TickerMode menjadi `true` lagi ketika tab
  /// peta kembali aktif; transisi false→true memicu refetch.
  bool _tickerModeEnabled = true;
  bool _didBuildOnce = false;

  /// Mengukur tinggi header aktual (chip profil + kartu tracker + kartu
  /// alamat) supaya tombol kontrol peta bisa diletakkan tepat di bawahnya.
  ///
  /// Sebelumnya `MapsCanvasView` memakai `top: 130` hardcoded. Header di sini
  /// setinggi ±182 px tanpa kartu tracker dan ±254 px saat kartu itu muncul,
  /// jadi tombol layers/zoom/recenter berada DI DALAM area header dan tertutup
  /// oleh Stack child berikutnya — tidak terlihat dan tidak bisa di-tap.
  final GlobalKey _headerKey = GlobalKey();
  double _headerHeight = 0;

  void _measureHeader() {
    final ctx = _headerKey.currentContext;
    if (ctx == null) return;
    final box = ctx.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    // Tinggi header sudah termasuk SafeArea karena key dipasang pada Column
    // yang berada DI DALAM SafeArea.
    final top = MediaQuery.of(context).padding.top;
    final h = box.size.height + top + 12;
    if ((h - _headerHeight).abs() > 0.5) {
      setState(() => _headerHeight = h);
    }
  }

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
    LocationTrackingService.instance.approximateOnly.addListener(_onApproximateChanged);
    // Peta tampil: GPS cepat (5 detik) & lokasi rombongan diperbarui tiap 30 detik.
    LocationTrackingService.instance.setHighFrequency(true);
    _trackerRefreshTimer = Timer.periodic(widget.trackerRefreshMinInterval, (_) {
      if (mounted && _tickerModeEnabled) _refreshTrackerInBackground();
    });
    final known = LocationTrackingService.instance.lastPosition.value;
    if (known != null) {
      _deviceLocation = GeoCoordinate.tryParse(known.latitude, known.longitude);
      _deviceFixAt = known.timestamp;
      _deviceAccuracyM = known.accuracy > 0 ? known.accuracy : null;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeStartLocation());
    WidgetsBinding.instance.addPostFrameCallback((_) => _resumePendingSos());
  }

  /// Tawarkan pengiriman ulang intent SOS dari sesi/restart sebelumnya.
  ///
  /// Kebijakan: TIDAK PERNAH mengirim otomatis. Intent yang masih segar
  /// (< [SosPendingPolicy.defaultMaxResumeAge]) ditampilkan lewat sheet
  /// konfirmasi; intent basi dibuang tanpa dikirim karena konteks daruratnya
  /// sudah tidak dapat dipercaya.
  Future<void> _resumePendingSos() async {
    final api = widget.api;
    if (api == null || api.client.token == null) return;
    // Selaras dengan _triggerSos: bila profil belum termuat tetapi token ada,
    // intent tetap tersimpan pada userId 0.
    final userId = TravelApi.currentUser?.id ?? 0;
    final sender = SosSender(api);
    final pending = sender.pendingFor(userId);
    if (pending == null) return;

    const policy = SosPendingPolicy();
    final decision = policy.decide(pending, now: _now());
    if (!mounted) return;
    if (decision == SosPendingDecision.stale) {
      sender.discardPending(userId);
      _showSosSnack(
        'SOS lama (${sosIntentAgeLabel(pending, now: _now())}) tidak dikirim '
        'ulang otomatis. Ketuk SOS bila masih darurat.',
        background: const Color(0xFFB3261E),
      );
      return;
    }

    final resume = await confirmResumeSos(context, pending, now: _now());
    if (!mounted) return;
    if (resume == false) {
      sender.discardPending(userId);
      return;
    }
    if (resume != true) return; // ditutup tanpa memilih: biarkan intent

    setState(() => _sosSending = true);
    final outcome = await sender.resumePending(
      userId,
      userConfirmed: true,
      policy: policy,
      now: _now(),
    );
    if (!mounted) return;
    setState(() => _sosSending = false);
    if (outcome == null) return;
    if (outcome.isSuccess) {
      _showSosSnack(
        outcome.status == SosSendStatus.replayed
            ? 'SOS sebelumnya sudah pernah diterima server.'
            : 'SOS sebelumnya sudah terkirim ke server. Petugas akan menindaklanjuti.',
        background: _red,
      );
      return;
    }
    if (outcome.status == SosSendStatus.expired) {
      sender.discardPending(userId);
    }
    _showSosSnack(
      outcome.message ?? 'SOS belum terkirim. Coba lagi.',
      background: const Color(0xFFB3261E),
    );
  }

  void _showSosSnack(String message, {required Color background}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: GoogleFonts.poppins()),
        backgroundColor: background,
        duration: const Duration(seconds: 4),
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    final becameActive = _didBuildOnce && enabled && !_tickerModeEnabled;
    if (_didBuildOnce && enabled != _tickerModeEnabled) {
      // Tab peta disembunyikan/ditampilkan lagi: sesuaikan interval GPS.
      LocationTrackingService.instance.setHighFrequency(enabled);
    }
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
      LocationTrackingService.instance.setHighFrequency(_tickerModeEnabled);
      _refreshTrackerInBackground();
    } else if (state == AppLifecycleState.paused) {
      // Background: kembali ke interval hemat baterai.
      LocationTrackingService.instance.setHighFrequency(false);
    }
  }

  /// Izin "Lokasi perkiraan" saja: titik bisa meleset beberapa kilometer.
  void _onApproximateChanged() {
    if (!mounted || _approximateWarned || !LocationTrackingService.instance.approximateOnly.value) return;
    _approximateWarned = true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 8),
        content: const Text('Lokasi akurat belum aktif, titik Anda bisa meleset beberapa kilometer.'),
        action: SnackBarAction(
          label: 'Aktifkan',
          onPressed: () => LocationTrackingService.instance.openAppSettings(),
        ),
      ),
    );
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
      _deviceFixAt = pos.timestamp;
      _deviceAccuracyM = pos.accuracy > 0 ? pos.accuracy : null;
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
    LocationTrackingService.instance.approximateOnly.removeListener(_onApproximateChanged);
    LocationTrackingService.instance.setHighFrequency(false);
    _trackerRefreshTimer?.cancel();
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
    var data = result.data;
    if (result.status == TrackerStatus.ok) {
      // Lokasi sesama anggota grup diambil dari endpoint terpisah (MBE-014);
      // kegagalan endpoint grup tidak mengubah status tracker pribadi.
      final groupResult = await api.getGroupTracker();
      if (groupResult.status == TrackerStatus.ok) {
        final members = groupResult.data['members'];
        if (members is List) {
          data = <String, dynamic>{...result.data, 'members': members};
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _trackerStatus = result.status;
      final hasPayload = result.status == TrackerStatus.ok ||
          result.status == TrackerStatus.empty;
      if (hasPayload) {
        _applyTrackerData(data);
      } else {
        _peerMembers = const [];
        _groupId = '';
        _trackerLocation = null;
        _currentAddress = '';
        _trackerFixAt = null;
        _serverLocationState = null;
    _serverLocationStateAt = null;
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
    _serverLocationStateAt = null;
    _groupId = '';
    _peerMembers = const [];

    final rawStatus = tracker['location_status'];
    if (rawStatus is Map) {
      final state = rawStatus['state'];
      if (state is String && state.trim().isNotEmpty) {
        _serverLocationState = state.trim();
        final ts = rawStatus['updated_at'] ?? tracker['updated_at'];
        _serverLocationStateAt =
            ts is String ? DateTime.tryParse(ts) : null;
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

  Future<void> _triggerSos() async {
    if (_sosSending) return;
    final deviceFix = _deviceLocation;
    final coords = deviceFix ?? _trackerLocation;
    // Saat jatuh ke lokasi tracker (GPS perangkat tidak tersedia), bawa waktu
    // fix aslinya agar server bisa menandai lokasi usang; jangan mengaku "now".
    final recordedAt = deviceFix != null ? DateTime.now() : _trackerFixAt;
    // Konfirmasi dulu (PRD S4: "Uji konfirmasi dan pembatalan sebelum kirim")
    // supaya satu ketukan tidak langsung mengirim SOS; status aktif baru tampil
    // setelah pengguna memilih Kirim SOS.
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Kirim panggilan darurat?'),
        content: Text(
          coords != null
              ? 'Lokasi Anda akan ikut dikirim ke muthawwif dan admin travel. Gunakan hanya saat darurat.'
              : 'Lokasi belum tersedia, jadi SOS dikirim tanpa lokasi. Muthawwif dan admin travel tetap menerima laporan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Kirim SOS'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _sosSending) return;
    setState(() {
      _isSosActive = true;
      _sosDurationSeconds = 0;
      _sosSending = true;
      _sosDeliveryPhase = SosDeliveryPhase.sending;
    });

    _sosTimer?.cancel();
    _sosTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() {
        _sosDurationSeconds++;
      });
    });

    // Intent dipersistenkan: retry (bahkan setelah restart) memakai key+payload
    // identik, bukan posisi GPS terbaru.
    final sender = SosSender(widget.api!);
    final outcome = await sender.send(
      userId: TravelApi.currentUser?.id ?? 0,
      latitude: coords?.latitude,
      longitude: coords?.longitude,
      accuracyM: deviceFix != null ? _deviceAccuracyM : null,
      locationRecordedAt: recordedAt,
      unavailableReason: coords == null ? 'unavailable' : null,
      message: 'Panggilan Darurat Jemaah Lapangan - Mohon Bantuan Mutawwif Segera!',
    );
    if (!outcome.isSuccess) {
      if (!mounted) return;
      _sosTimer?.cancel();
      setState(() {
        _sosSending = false;
        _sosDeliveryPhase = SosDeliveryPhase.failed;
      });
      _showSosSnack(
        outcome.message ?? 'SOS belum terkirim. Coba lagi.',
        background: const Color(0xFFB3261E),
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _sosSending = false;
      _sosDeliveryPhase = SosDeliveryPhase.sent;
    });
    _showSosSnack(
      coords == null
          ? 'SOS terkirim tanpa lokasi. Petugas akan menghubungi Anda.'
          : 'SOS terkirim ke server. Petugas akan menindaklanjuti.',
      background: _red,
    );
  }

  /// UX-12: Batalkan SOS harus dikonfirmasi dulu — satu ketukan tidak boleh
  /// menghentikan panggilan darurat yang sedang aktif.
  ///
  /// BUG-038: pembatalan WAJIB dikirim ke server (`POST /me/sos/cancel`) supaya
  /// laporan ditutup (`resolved`) dan tidak lagi muncul sebagai SOS aktif di
  /// muthawwif/admin. Bila server menolak/tak terjangkau, SOS tetap aktif dan
  /// pengguna diberi pesan + jalan coba lagi — bukan "berhasil" palsu.
  Future<void> _cancelSos() async {
    if (_sosCancelling) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Batalkan panggilan darurat?'),
        content: const Text(
          'Tanda SOS akan dihentikan dan petugas tidak lagi menerima panggilan aktif. '
          'Pilih "Lanjutkan SOS" bila Anda masih membutuhkan pertolongan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Lanjutkan SOS'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: _red),
            child: const Text('Ya, Batalkan'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final api = widget.api;
    Map<String, dynamic>? result;
    if (api != null) {
      setState(() => _sosCancelling = true);
      try {
        result = await api.cancelSos();
      } on ApiException catch (e) {
        if (!mounted) return;
        setState(() => _sosCancelling = false);
        _showSosSnack(
          sosCancelErrorMessage(e),
          background: const Color(0xFFB3261E),
        );
        return;
      } catch (_) {
        if (!mounted) return;
        setState(() => _sosCancelling = false);
        _showSosSnack(
          'Tidak dapat terhubung ke server. SOS masih aktif — periksa koneksi lalu coba lagi.',
          background: const Color(0xFFB3261E),
        );
        return;
      }
    }
    if (!mounted) return;

    _sosTimer?.cancel();
    setState(() {
      _sosCancelling = false;
      _isSosActive = false;
      _sosDurationSeconds = 0;
      _sosSending = false;
      _sosDeliveryPhase = null;
    });

    // Tampilkan status BARU dari server (mis. "Selesai") supaya pengguna tahu
    // laporan benar-benar ditutup — bukan sekadar hilang dari layar.
    final statusLabel = (result?['status_label'] ?? result?['status'] ?? '').toString().trim();
    final serverMessage = (result?['message'] ?? '').toString().trim();
    final text = statusLabel.isNotEmpty
        ? 'Panggilan Darurat Dibatalkan. Status di server: $statusLabel.'
        : (serverMessage.isNotEmpty ? serverMessage : 'Panggilan Darurat Dibatalkan.');

    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text, style: GoogleFonts.poppins(fontSize: 13)),
        backgroundColor: const Color(0xFF64748B),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  /// UX-12: Check In butuh lokasi terdeteksi DAN grup keberangkatan; tanpa
  /// keduanya tombol dinonaktifkan (bukan aktif lalu gagal).
  bool get _canCheckIn => _activeLocation != null && _groupId.isNotEmpty;

  Future<void> _handleCheckIn() async {
    final coords = _activeLocation;
    if (!_canCheckIn || coords == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _groupId.isEmpty
                ? 'Check In nonaktif: akun ini belum terhubung ke grup keberangkatan.'
                : 'Lokasi belum tersedia. Check In dinonaktifkan.',
          ),
        ),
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
        serverStateAt: _serverLocationStateAt,
        deviceState: _locationState,
        forSelf: true,
        now: _now(),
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

    // Ukur tinggi header SETELAH frame ini selesai dilayout, supaya tombol
    // kontrol peta tidak perlu menebak. Dijalankan tiap build karena tinggi
    // header berubah saat kartu tracker muncul/hilang atau banner SOS tampil.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measureHeader();
    });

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
                controlsTopInset: _headerHeight > 0 ? _headerHeight : 200,
                // Tinggi panel krem diukur dari rumus yang sama dengan
                // container-nya (bukan angka 200 yang dulu hardcoded dan
                // membuat kolom kontrol menjorok ke dalam panel).
                controlsBottomInset: creamHeight + 8,
                onTapMuthawwif: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => MapsTrackMuthawwifView(
                        api: widget.api,
                        groupId: _groupId,
                        userLat: _markerLocation?.latitude,
                        userLng: _markerLocation?.longitude,
                      ),
                    ),
                  );
                },
                userLat: _markerLocation?.latitude,
                userLng: _markerLocation?.longitude,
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
                  key: _headerKey,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Column(
                    key: const Key('maps-header-column'),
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
                      label: 'Lacak Mutawwif/\nRombongan',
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
                      onTap: (_isSosActive &&
                              _sosDeliveryPhase != SosDeliveryPhase.failed)
                          ? null
                          : _triggerSos,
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
                                      _sosDeliveryPhase ==
                                              SosDeliveryPhase.failed
                                          ? 'Gagal'
                                          : _sosDeliveryPhase ==
                                                  SosDeliveryPhase.sending
                                              ? 'Mengirim'
                                              : '✓ Terkirim',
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
                      label: 'Lokasi Saya',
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
                      onTap: (_isSendingLocation || !_canCheckIn) ? null : _handleCheckIn,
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
                              Icon(
                                Icons.check_circle_rounded,
                                color: _canCheckIn
                                    ? const Color(0xFF3B82F6)
                                    : const Color(0xFF94A3B8),
                                size: 18,
                              ),
                            const SizedBox(width: 8),
                            Text(
                              'Check In',
                              style: GoogleFonts.poppins(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: _canCheckIn
                                    ? const Color(0xFF3B82F6)
                                    : const Color(0xFF94A3B8),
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
                              _sosDeliveryPhase == SosDeliveryPhase.failed
                                  ? 'Belum terkirim — ketuk SOS untuk mencoba lagi'
                                  : _sosDeliveryPhase ==
                                          SosDeliveryPhase.sending
                                      ? 'Mengirim laporan ke server...'
                                      : 'Menunggu respon muthawwif',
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
                        onPressed: _sosDeliveryPhase == SosDeliveryPhase.failed
                            ? _triggerSos
                            : (_sosCancelling ? null : _cancelSos),
                        child: Text(
                          _sosDeliveryPhase == SosDeliveryPhase.failed
                              ? 'Coba lagi'
                              : 'Batalkan',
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

  /// Top Banner saat SOS Aktif Sesuai Figma Prototype.
  /// Teks mengikuti keadaan pengiriman yang sebenarnya, bukan selalu "terkirim".
  Widget _buildSosTopBanner() {
    final phase = _sosDeliveryPhase;
    final failed = phase == SosDeliveryPhase.failed;
    final sending = phase == SosDeliveryPhase.sending;
    final tag = failed
        ? 'BELUM TERKIRIM'
        : sending
            ? 'MENGIRIM SOS...'
            : 'SOS TERKIRIM';
    final headline = failed
        ? 'SOS tersimpan di perangkat'
        : sending
            ? 'Menghubungi server...'
            : _activeLocation == null
                ? 'Laporan darurat diterima server'
                : 'Lokasi Sudah Dikirimkan ke Mutawwif';
    // UX-12: jangan menyisakan subjek kosong ("… akan segera menghubungi Anda")
    // ketika muthawwif belum ditugaskan — pakai petugas travel sebagai subjek.
    final responder = _muthawwifName.trim().isNotEmpty ? _muthawwifName.trim() : 'Petugas travel';
    final body = failed
        ? 'Ketuk SOS lagi untuk mengirim ulang laporan yang sama. Jangan tutup aplikasi.'
        : sending
            ? 'Tetap tenang. Laporan sedang dikirim ke server.'
            : 'Tetap tenang dan tunggu di tempat. $responder akan segera menghubungi Anda.';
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
                      tag,
                      style: GoogleFonts.poppins(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: failed ? const Color(0xFFB3261E) : _muted,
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
                  headline,
                  style: GoogleFonts.poppins(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: _ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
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
            'Data rombongan belum tersedia',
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
              final permissionDenied = issue == 'Izin lokasi ditolak';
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
              // Saat izin ditolak, lokasi terakhir tidak boleh tampil seolah
              // posisi saat ini (QA A-41): tampilkan "Lokasi tidak tersedia".
              final status = permissionDenied
                  ? 'Lokasi tidak tersedia'
                  : liveStatusLabel(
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
          if (_locationIssue != 'Izin lokasi ditolak')
            Text(
              'Koordinat: $_currentCoords',
              style: GoogleFonts.poppins(fontSize: 10, color: _muted),
            ),
          if (_locationIssue == 'GPS nonaktif') ...[
            const SizedBox(height: 2),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('location-gps-action'),
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => LocationTrackingService.instance.openLocationSettings(),
                child: Text(
                  'Aktifkan GPS',
                  style: GoogleFonts.poppins(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: _green,
                  ),
                ),
              ),
            ),
          ],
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
    required String label,
    required VoidCallback onTap,
    required String tooltip,
  }) {
    // UX-12: tombol ikon saja tidak jelas bagi pengguna awam — tampilkan label
    // teks di bawah ikon (tooltip tetap tersedia untuk aksesibilitas).
    return Tooltip(
      message: tooltip,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Material(
            color: Colors.white,
            shape: const CircleBorder(),
            elevation: 2,
            shadowColor: Colors.black.withValues(alpha: 0.08),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: SizedBox(
                width: 48,
                height: 48,
                child: Icon(icon, color: _ink, size: 22),
              ),
            ),
          ),
          const SizedBox(height: 4),
          SizedBox(
            width: 96,
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.poppins(
                fontSize: 9,
                fontWeight: FontWeight.w600,
                height: 1.15,
                color: _ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
