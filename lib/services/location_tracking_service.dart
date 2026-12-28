import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart' hide ServiceStatus;

import 'travel_api.dart';

enum LocationTrackingState {
  idle,
  permissionDenied,
  gpsDisabled,
  acquiring,
  running,
  failed,
}

/// Hasil pemeriksaan izin lokasi tanpa/ dengan dialog sistem.
class LocationPermissionState {
  const LocationPermissionState({
    required this.granted,
    this.permanentlyDenied = false,
  });

  final bool granted;

  /// Android menandai "Don't allow" berulang sebagai USER_FIXED: dialog tidak
  /// akan muncul lagi sampai pengguna membukanya lewat Settings.
  final bool permanentlyDenied;

  static const allowed = LocationPermissionState(granted: true);
  static const refused = LocationPermissionState(granted: false);
  static const blocked =
      LocationPermissionState(granted: false, permanentlyDenied: true);
}

/// Mengelola izin, pembacaan GPS, dan pengiriman lokasi berkala.
///
/// Stream memakai foreground notification Android dan Fused Location Provider.
/// Interval GPS 5 detik saat peta tampil ([setHighFrequency]), 20 detik selain itu;
/// pengiriman ke server dibatasi minimal 15 detik sekali (SRS: maks. 30 detik).
///
/// Pemulihan: status layanan GPS selalu didengarkan. Saat GPS dimatikan,
/// subscription posisi dibuang (bukan dibiarkan mati diam-diam); saat GPS
/// dinyalakan lagi atau izin berubah, stream dibuka ulang. Error stream tidak
/// lagi menjadi `acquisition_failed` permanen — ada retry berjenjang, dan
/// aplikasi yang kembali ke foreground memaksa akuisisi ulang bila perlu.
class LocationTrackingService with WidgetsBindingObserver {
  LocationTrackingService._()
      : _serviceEnabledCheck = _defaultServiceEnabledCheck,
        _permissionAccess = _defaultPermissionAccess,
        _openSettings = _defaultOpenSettings,
        _serviceStatusStreamFactory = _defaultServiceStatusStream,
        _positionStreamFactory = _defaultPositionStream,
        _lastKnownPosition = _defaultLastKnownPosition,
        _currentPosition = _defaultCurrentPosition,
        _accuracyStatus = _defaultAccuracyStatus,
        _reportStatus = null,
        _requestAuxiliaryPermissions = true,
        retryBaseDelay = const Duration(seconds: 5),
        permissionPromptDebounce = const Duration(seconds: 2);

  /// Konstruktor untuk unit test: seluruh akses platform di-inject.
  @visibleForTesting
  LocationTrackingService.forTest({
    required Future<bool> Function() serviceEnabled,
    required Future<LocationPermissionState> Function({required bool request})
        permissionAccess,
    required Stream<ServiceStatus> Function() serviceStatusStream,
    required Stream<Position> Function(LocationSettings settings) positionStream,
    required Future<void> Function(String state) reportStatus,
    Future<bool> Function()? openSettings,
    Future<Position?> Function()? lastKnownPosition,
    Future<Position?> Function()? currentPosition,
    Future<LocationAccuracyStatus> Function()? accuracyStatus,
    this.retryBaseDelay = const Duration(milliseconds: 10),
    this.permissionPromptDebounce = const Duration(milliseconds: 10),
  })  : _serviceEnabledCheck = serviceEnabled,
        _permissionAccess = permissionAccess,
        _openSettings = openSettings ?? _defaultOpenSettings,
        _serviceStatusStreamFactory = serviceStatusStream,
        _positionStreamFactory = positionStream,
        _lastKnownPosition = lastKnownPosition ?? _noPosition,
        _currentPosition = currentPosition ?? _noPosition,
        _accuracyStatus = accuracyStatus ?? _alwaysPrecise,
        _reportStatus = reportStatus,
        _requestAuxiliaryPermissions = false;

  static final LocationTrackingService instance = LocationTrackingService._();

  final ValueNotifier<LocationTrackingState> state =
      ValueNotifier<LocationTrackingState>(LocationTrackingState.idle);
  final ValueNotifier<DateTime?> lastSentAt = ValueNotifier<DateTime?>(null);
  final ValueNotifier<Position?> lastPosition = ValueNotifier<Position?>(null);
  final ValueNotifier<String?> lastError = ValueNotifier<String?>(null);
  final ValueNotifier<Position?> lastFix = ValueNotifier<Position?>(null);
  final ValueNotifier<DateTime?> lastServerAt = ValueNotifier<DateTime?>(null);

  /// True bila pengguna hanya memberi izin "Lokasi perkiraan" (Android 12+/iOS):
  /// titik bisa meleset hingga beberapa kilometer. UI menawarkan "Lokasi akurat".
  final ValueNotifier<bool> approximateOnly = ValueNotifier<bool>(false);

  /// Interval & jarak minimal pembaruan GPS.
  /// - Peta terbuka di layar  : cepat (5 detik) supaya titik "Anda" mengikuti gerakan.
  /// - Selain itu / background: hemat baterai (20 detik), seperti sebelumnya.
  static const Duration fastInterval = Duration(seconds: 5);
  static const Duration normalInterval = Duration(seconds: 20);

  final Future<bool> Function() _serviceEnabledCheck;
  final Future<LocationPermissionState> Function({required bool request})
      _permissionAccess;
  final Future<bool> Function() _openSettings;
  final Stream<ServiceStatus> Function() _serviceStatusStreamFactory;
  final Stream<Position> Function(LocationSettings settings) _positionStreamFactory;
  final Future<Position?> Function() _lastKnownPosition;
  final Future<Position?> Function() _currentPosition;
  final Future<LocationAccuracyStatus> Function() _accuracyStatus;
  final Future<void> Function(String state)? _reportStatus;
  final bool _requestAuxiliaryPermissions;

  final Duration retryBaseDelay;

  /// Jeda minimum antar-dialog izin. Satu aksi user = satu permintaan; dialog
  /// yang tertutup tidak boleh langsung memicu dialog baru.
  final Duration permissionPromptDebounce;

  /// True bila OS sudah memblokir dialog (USER_FIXED). UI harus mengarahkan
  /// ke Settings, bukan meminta ulang.
  final ValueNotifier<bool> permissionPermanentlyDenied = ValueNotifier<bool>(false);

  /// True setelah user menolak/menutup dialog — dipakai UI agar tidak
  /// menampilkan rationale berulang tanpa aksi eksplisit.
  final ValueNotifier<bool> permissionPromptDeclined = ValueNotifier<bool>(false);

  /// Jumlah dialog izin yang benar-benar dibuka (untuk test D1).
  @visibleForTesting
  int permissionRequestCount = 0;

  StreamSubscription<Position>? _subscription;
  StreamSubscription<ServiceStatus>? _serviceSubscription;
  Timer? _retryTimer;
  Timer? _watchdogTimer;
  TravelApi? _api;
  bool _started = false;
  bool _starting = false;
  bool _pendingAcquire = false;
  bool _pendingUserInitiated = false;
  int _generation = 0;
  int _retryAttempt = 0;
  DateTime? _lastAttempt;
  bool _observingLifecycle = false;
  bool _observingSession = false;
  bool _highFrequency = false;

  /// Sakelar "Bagikan ke Rombongan". Saat OFF, reporter berhenti mengirim
  /// `POST /me/location` supaya status server tidak kembali menjadi `available`
  /// ±20 detik kemudian (observasi build 14). GPS tetap dibaca untuk SOS.
  bool _sharingEnabled = true;

  bool get sharingEnabled => _sharingEnabled;

  void setSharingEnabled(bool enabled) {
    if (_sharingEnabled == enabled) return;
    _sharingEnabled = enabled;
    if (enabled) _lastAttempt = null; // izinkan pengiriman segera setelah ON
  }

  bool _permissionGranted = false;
  bool _permissionPromptInFlight = false;
  DateTime? _lastPermissionPromptAt;
  bool _reportedPermissionDenied = false;
  bool _auxPermissionsRequested = false;

  bool get isRunning => _subscription != null;

  bool get isHighFrequency => _highFrequency;

  /// Dipanggil halaman peta: true saat peta tampil di layar, false saat ditutup /
  /// aplikasi ke background. Stream dibuka ulang dengan interval yang sesuai
  /// (tanpa dialog izin apa pun).
  void setHighFrequency(bool enabled) {
    if (_highFrequency == enabled) return;
    _highFrequency = enabled;
    if (_started && isRunning) _requestAcquire(immediate: true);
  }

  LocationSettings _settings() {
    return AndroidSettings(
      accuracy: LocationAccuracy.high,
      // Fused Location Provider (default geolocator): GPS + Wi-Fi + seluler + posisi tersimpan.
      // Dulu dipaksa LocationManager (GPS murni) sehingga fix pertama bisa butuh
      // puluhan detik sampai menit, dan sering gagal di dalam gedung.
      forceLocationManager: false,
      // 0 = tetap berkala walau jemaah diam (SRS: lokasi terkirim maks. tiap 30 detik).
      distanceFilter: 0,
      intervalDuration: _highFrequency ? fastInterval : normalInterval,
      foregroundNotificationConfig: const ForegroundNotificationConfig(
        notificationTitle: 'Doa Ibu — lokasi aktif',
        notificationText: 'Lokasi dikirim berkala untuk keselamatan jemaah.',
        notificationChannelName: 'Pelacakan Lokasi',
        enableWakeLock: true,
        setOngoing: true,
      ),
    );
  }

  /// Posisi cepat saat pelacakan dimulai, sebelum stream mengirim fix pertama:
  /// 1) posisi terakhir yang diketahui HP (seketika, hanya untuk tampilan — tidak
  ///    dikirim ke server karena bisa saja sudah lama);
  /// 2) satu pembacaan posisi saat ini (maks. 10 detik) yang diproses seperti fix biasa.
  Future<void> _primeQuickFix(int generation) async {
    try {
      final known = await _lastKnownPosition();
      if (known != null && _started && generation == _generation && lastPosition.value == null) {
        lastPosition.value = known;
      }
    } catch (_) {}
    try {
      final current = await _currentPosition();
      if (current == null || !_started || generation != _generation) return;
      final existing = lastFix.value?.timestamp;
      if (existing == null || current.timestamp.isAfter(existing)) {
        await _onPosition(current);
      }
    } catch (_) {
      // Timeout / tanpa sinyal: stream tetap berjalan dan akan mengirim fix berikutnya.
    }
  }

  Future<void> _checkAccuracyStatus() async {
    try {
      approximateOnly.value = await _accuracyStatus() == LocationAccuracyStatus.reduced;
    } catch (_) {
      approximateOnly.value = false;
    }
  }

  /// Dipanggil hanya oleh aksi eksplisit user atau alur start yang sudah
  /// disetujui. [userInitiated] = false berarti cek status saja tanpa dialog.
  Future<bool> requestPermissions({bool userInitiated = true}) {
    return _ensurePermission(userInitiated: userInitiated);
  }

  Future<bool> openAppSettings() => _openSettings();

  /// Buka pengaturan lokasi perangkat (ajakan mengaktifkan GPS, QA A-43).
  Future<bool> openLocationSettings() => Geolocator.openLocationSettings();

  Future<bool> _ensurePermission({required bool userInitiated}) async {
    if (_permissionGranted) return true;

    var current = await _permissionAccess(request: false);
    if (current.granted) {
      _markPermissionGranted();
      return true;
    }
    if (current.permanentlyDenied) {
      _markPermissionBlocked();
      return false;
    }
    if (!userInitiated) {
      // Deny dihormati: tidak ada dialog otomatis, termasuk saat resume.
      _markPermissionDenied();
      return false;
    }

    // Satu permintaan per aksi user: cegah dialog ganda bila aksi datang
    // beruntun (mis. tap ganda atau resume saat dialog masih tertutup).
    if (_permissionPromptInFlight) return false;
    final now = DateTime.now();
    final last = _lastPermissionPromptAt;
    if (last != null && now.difference(last) < permissionPromptDebounce) {
      return false;
    }

    _permissionPromptInFlight = true;
    permissionRequestCount++;
    _lastPermissionPromptAt = now;
    try {
      current = await _permissionAccess(request: true);
    } finally {
      _permissionPromptInFlight = false;
    }

    if (current.granted) {
      _markPermissionGranted();
      await _requestAuxiliaryPermissionsOnce();
      return true;
    }
    permissionPromptDeclined.value = true;
    if (current.permanentlyDenied) {
      _markPermissionBlocked();
    } else {
      _markPermissionDenied();
    }
    return false;
  }

  void _markPermissionGranted() {
    _permissionGranted = true;
    _reportedPermissionDenied = false;
    permissionPermanentlyDenied.value = false;
    permissionPromptDeclined.value = false;
  }

  void _markPermissionDenied() {
    _permissionGranted = false;
    state.value = LocationTrackingState.permissionDenied;
    if (!_reportedPermissionDenied) {
      _reportedPermissionDenied = true;
      unawaited(_emitStatus('permission_denied'));
    }
  }

  void _markPermissionBlocked() {
    _permissionGranted = false;
    permissionPermanentlyDenied.value = true;
    permissionPromptDeclined.value = true;
    _markPermissionDenied();
  }

  /// Izin background & notifikasi bukan pemicu dialog storm: hanya diminta
  /// sekali, setelah izin utama diberikan lewat aksi user.
  Future<void> _requestAuxiliaryPermissionsOnce() async {
    if (!_requestAuxiliaryPermissions || _auxPermissionsRequested) return;
    _auxPermissionsRequested = true;
    try {
      if (await Permission.locationAlways.isDenied) {
        await Permission.locationAlways.request();
      }
      if (await Permission.notification.isDenied) {
        await Permission.notification.request();
      }
    } catch (_) {
      // Izin tambahan bersifat opsional; kegagalan tidak menghentikan GPS.
    }
  }

  Future<void> start(TravelApi api, {bool userInitiated = false}) async {
    _api = api;
    _started = true;
    _ensureSessionListener();
    _ensureServiceStatusListener();
    _ensureLifecycleObserver();
    // Di perangkat nyata, siaran status layanan bisa tidak terkirim saat GPS
    // atau izin dimatikan dari panel pengaturan. Polling ringan memastikan
    // status "GPS nonaktif"/izin ditolak tetap muncul (QA A-41/A-43).
    if (_requestAuxiliaryPermissions) _ensureWatchdog();
    await _acquire(userInitiated: userInitiated);
  }

  void _ensureWatchdog() {
    if (_watchdogTimer != null) return;
    _watchdogTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      unawaited(_watchdogTick());
    });
  }

  Future<void> _watchdogTick() async {
    if (!_started) return;
    final enabled = await _serviceEnabledCheck();
    if (!_started) return;
    if (!enabled) {
      if (state.value != LocationTrackingState.gpsDisabled &&
          state.value != LocationTrackingState.permissionDenied) {
        _onServiceStatus(ServiceStatus.disabled);
      }
      return;
    }
    if (state.value == LocationTrackingState.gpsDisabled) {
      _retryAttempt = 0;
      _lastAttempt = null;
      _requestAcquire(immediate: true);
      return;
    }
    if (state.value == LocationTrackingState.running ||
        state.value == LocationTrackingState.acquiring) {
      final permission = await _permissionAccess(request: false);
      if (!_started) return;
      if (!permission.granted) {
        _generation++;
        await _cancelPositionStream();
        if (permission.permanentlyDenied) {
          _markPermissionBlocked();
        } else {
          _markPermissionDenied();
        }
      }
    }
  }

  /// Dipakai unit test untuk memicu pemeriksaan status perangkat tanpa timer.
  @visibleForTesting
  Future<void> pollDeviceState() => _watchdogTick();

  /// Pelacakan hanya untuk akun yang menyetujuinya: begitu akun keluar (logout
  /// atau sesi ditolak server), GPS dan notifikasi "lokasi aktif" dihentikan.
  void _ensureSessionListener() {
    if (_observingSession) return;
    TravelApi.userNotifier.addListener(_onSessionChanged);
    _observingSession = true;
  }

  void _onSessionChanged() {
    if (TravelApi.userNotifier.value == null) unawaited(stop());
  }

  void _ensureServiceStatusListener() {
    if (_serviceSubscription != null) return;
    _serviceSubscription = _serviceStatusStreamFactory().listen(
      _onServiceStatus,
      onError: (Object error) {
        // Status layanan bukan alur kritis; stream posisi tetap dicoba.
        lastError.value = error.toString();
      },
      cancelOnError: false,
    );
  }

  void _ensureLifecycleObserver() {
    if (_observingLifecycle) return;
    WidgetsBinding.instance.addObserver(this);
    _observingLifecycle = true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_started || state != AppLifecycleState.resumed) return;
    // Kembali dari pengaturan izin/GPS: paksa stream baru bila belum ada fix
    // segar. Ini juga memulihkan stream yang dibekukan OS saat background.
    //
    // PENTING (D1): resume TIDAK boleh membuka dialog izin. Dialog yang
    // ditutup memicu resume; bila resume meminta izin lagi, satu deny bisa
    // berubah menjadi puluhan dialog (36×/18,8 s pada audit). Karena itu
    // _acquire() di sini selalu memakai jalur cek status tanpa prompt.
    final fix = lastFix.value?.timestamp;
    final fresh = fix != null && DateTime.now().difference(fix) < const Duration(seconds: 60);
    if (isRunning && fresh) return;
    _requestAcquire(immediate: true);
  }

  Future<void> _acquire({bool userInitiated = false}) async {
    if (!_started) return;
    if (_starting) {
      _pendingAcquire = true;
      _pendingUserInitiated = _pendingUserInitiated || userInitiated;
      return;
    }
    _starting = true;
    final generation = ++_generation;
    try {
      if (!await _serviceEnabledCheck()) {
        if (!_started || generation != _generation) return;
        state.value = LocationTrackingState.gpsDisabled;
        _lastAttempt = null;
        await _emitStatus('gps_disabled');
        return;
      }
      if (!await _ensurePermission(userInitiated: userInitiated)) {
        if (!_started || generation != _generation) return;
        state.value = LocationTrackingState.permissionDenied;
        _lastAttempt = null;
        return;
      }
      if (!_started || generation != _generation) return;

      await _cancelPositionStream();
      if (!_started || generation != _generation) return;

      if (state.value != LocationTrackingState.running) {
        state.value = LocationTrackingState.acquiring;
      }
      _subscription = _positionStreamFactory(_settings())
          .listen(_onPosition, onError: _onStreamError, cancelOnError: false);
      unawaited(_checkAccuracyStatus());
      if (lastFix.value == null ||
          DateTime.now().difference(lastFix.value!.timestamp) > const Duration(seconds: 60)) {
        unawaited(_primeQuickFix(generation));
      }
    } catch (e) {
      if (!_started || generation != _generation) return;
      lastError.value = e.toString();
      state.value = LocationTrackingState.failed;
      await _emitStatus('acquisition_failed');
      _scheduleRetry();
    } finally {
      _starting = false;
      if (_pendingAcquire) {
        _pendingAcquire = false;
        final pendingUser = _pendingUserInitiated;
        _pendingUserInitiated = false;
        if (_started) unawaited(_acquire(userInitiated: pendingUser));
      }
    }
  }

  void _onServiceStatus(ServiceStatus status) {
    if (status == ServiceStatus.disabled) {
      _generation++;
      state.value = LocationTrackingState.gpsDisabled;
      _lastAttempt = null;
      _retryTimer?.cancel();
      _retryTimer = null;
      unawaited(_cancelPositionStream());
      unawaited(_emitStatus('gps_disabled'));
      return;
    }
    if (!_started) return;
    // Saat start awal, stream status sering langsung mengirim "enabled".
    // Jangan buka stream kedua bila akuisisi sedang berjalan atau sudah ada.
    if (_starting || isRunning) return;
    // GPS/permission kembali aktif: reset backoff lalu buka stream baru.
    _retryAttempt = 0;
    _lastAttempt = null;
    _requestAcquire(immediate: true);
  }

  void _requestAcquire({required bool immediate}) {
    _retryTimer?.cancel();
    _retryTimer = null;
    if (immediate) {
      if (_starting) {
        _pendingAcquire = true;
      } else {
        unawaited(_acquire());
      }
      return;
    }
    _scheduleRetry();
  }

  void _scheduleRetry() {
    if (!_started || _retryTimer?.isActive == true) return;
    _retryAttempt = math.min<int>(_retryAttempt + 1, 6);
    final baseMs = math.max<int>(1, retryBaseDelay.inMilliseconds);
    final delayMs = math.min<int>(30000, baseMs * (1 << (_retryAttempt - 1)));
    _retryTimer = Timer(Duration(milliseconds: delayMs), () {
      _retryTimer = null;
      if (_started) unawaited(_acquire());
    });
  }

  Future<void> _onPosition(Position position) async {
    _retryAttempt = 0;
    _retryTimer?.cancel();
    _retryTimer = null;
    lastPosition.value = position;
    lastFix.value = position;
    if (state.value != LocationTrackingState.running) {
      state.value = LocationTrackingState.running;
    }
    // Berbagi dimatikan lewat pengalih: jangan kirim lokasi ke server. Bila
    // tetap dikirim, backend mencatat status `available` sehingga pengalih
    // tampak menyala lagi padahal pengguna sudah mematikannya.
    if (!_sharingEnabled) return;
    final now = DateTime.now();
    if (_lastAttempt != null && now.difference(_lastAttempt!) < const Duration(seconds: 15)) {
      return;
    }
    _lastAttempt = now;
    try {
      final response = await _api?.sendLocation(
        latitude: position.latitude,
        longitude: position.longitude,
        accuracyM: position.accuracy,
        recordedAt: position.timestamp,
      );
      if (response == null || response.isEmpty) {
        throw StateError('Server tidak mengonfirmasi penerimaan lokasi.');
      }
      lastSentAt.value = DateTime.now();
      final ack = response['received_at'] ?? response['updated_at'] ?? response['recorded_at'];
      if (ack is String) {
        final parsed = DateTime.tryParse(ack)?.toLocal();
        if (parsed != null) lastServerAt.value = parsed;
      }
      lastError.value = null;
    } catch (e) {
      lastError.value = e.toString();
    }
  }

  Future<void> _onStreamError(Object error) async {
    lastError.value = error.toString();
    state.value = LocationTrackingState.failed;
    _lastAttempt = null;
    await _cancelPositionStream();
    await _emitStatus('acquisition_failed');
    _scheduleRetry();
  }

  Future<void> _emitStatus(String stateName) async {
    final report = _reportStatus;
    if (report != null) {
      await report(stateName);
      return;
    }
    try {
      await _api?.sendLocationStatus(state: stateName);
    } catch (_) {}
  }

  Future<void> _cancelPositionStream() async {
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
  }

  Future<void> stop() async {
    _started = false;
    _generation++;
    _retryTimer?.cancel();
    _retryTimer = null;
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    _pendingAcquire = false;
    if (_observingSession) {
      TravelApi.userNotifier.removeListener(_onSessionChanged);
      _observingSession = false;
    }
    _lastAttempt = null;
    // Dilepas dari field dulu: start() berikutnya boleh berjalan sebelum
    // pembatalan stream lama selesai tanpa ikut terhapus.
    final subscription = _subscription;
    final serviceSubscription = _serviceSubscription;
    _subscription = null;
    _serviceSubscription = null;
    if (_observingLifecycle) {
      WidgetsBinding.instance.removeObserver(this);
      _observingLifecycle = false;
    }
    state.value = LocationTrackingState.idle;
    await subscription?.cancel();
    await serviceSubscription?.cancel();
  }
}

Future<bool> _defaultServiceEnabledCheck() => Geolocator.isLocationServiceEnabled();

Future<LocationPermissionState> _defaultPermissionAccess({required bool request}) async {
  var status = await Permission.location.status;
  if (!status.isGranted && request) {
    status = await Permission.location.request();
  }
  return LocationPermissionState(
    granted: status.isGranted,
    permanentlyDenied: status.isPermanentlyDenied,
  );
}

Future<bool> _defaultOpenSettings() => openAppSettings();

Stream<ServiceStatus> _defaultServiceStatusStream() => Geolocator.getServiceStatusStream();

Stream<Position> _defaultPositionStream(LocationSettings settings) =>
    Geolocator.getPositionStream(locationSettings: settings);

Future<Position?> _defaultLastKnownPosition() => Geolocator.getLastKnownPosition();

Future<Position?> _defaultCurrentPosition() => Geolocator.getCurrentPosition(
      locationSettings: AndroidSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 10),
      ),
    );

Future<LocationAccuracyStatus> _defaultAccuracyStatus() => Geolocator.getLocationAccuracy();

Future<Position?> _noPosition() async => null;

Future<LocationAccuracyStatus> _alwaysPrecise() async => LocationAccuracyStatus.precise;
