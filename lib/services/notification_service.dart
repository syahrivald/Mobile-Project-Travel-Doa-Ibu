import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Layanan manajemen notifikasi darurat lokal untuk aplikasi Travel Doa Ibu.
/// Menggunakan flutter_local_notifications dengan channel prioritas tertinggi.
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _initialized = false;
  void Function(String? payload)? onNotificationTapped;

  /// Inisialisasi konfigurasi notifikasi untuk Android dan iOS.
  Future<void> initialize({void Function(String? payload)? onTapped}) async {
    // Callback selalu diperbarui (mis. setelah ganti akun/role tanpa restart aplikasi).
    onNotificationTapped = onTapped;
    if (_initialized) return;

    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
    const darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );
    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
    );

    try {
      await _plugin.initialize(
        settings: initSettings,
        onDidReceiveNotificationResponse: (response) {
          onNotificationTapped?.call(response.payload);
        },
      );
      _initialized = true;
      // Android 13+: tanpa izin ini notifikasi SOS tidak pernah muncul.
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();

      // QA A-71: aplikasi dibuka dari notifikasi saat proses sebelumnya sudah ditutup.
      // Ketukan pada notifikasi SOS membawa payload `sos:<id>` ke shell (tab Peta).
      final payload = await initialTapPayload();
      if (payload != null) onNotificationTapped?.call(payload);
    } catch (_) {
      // Graceful fallback jika platform belum memiliki ikon bawaan saat testing
    }
  }

  /// Override pembaca detail peluncuran (dipakai unit test).
  @visibleForTesting
  Future<NotificationAppLaunchDetails?> Function()? launchDetailsOverride;

  /// Payload notifikasi yang meluncurkan aplikasi (cold start), bila ada.
  Future<String?> initialTapPayload() async {
    try {
      final launch = launchDetailsOverride != null
          ? await launchDetailsOverride!()
          : await _plugin.getNotificationAppLaunchDetails();
      final payload = launch?.notificationResponse?.payload;
      if ((launch?.didNotificationLaunchApp ?? false) && payload != null) {
        return payload;
      }
    } catch (_) {
      // Detail peluncuran tidak tersedia di platform ini.
    }
    return null;
  }

  /// Menampilkan notifikasi banner sistem (Heads-up) dengan nada dering & getar darurat.
  Future<void> showSosNotification({
    required int id,
    required String jemaahName,
    required String locationText,
    String? groupName,
    String? payload,
  }) async {
    final title = '🚨 SOS DARURAT: $jemaahName';
    final body = groupName != null && groupName.isNotEmpty
        ? '$jemaahName ($groupName) menekan tombol SOS di $locationText.'
        : '$jemaahName menekan tombol SOS di $locationText.';

    const androidDetails = AndroidNotificationDetails(
      'sos_emergency_channel',
      'Peringatan SOS Darurat',
      channelDescription:
          'Pemberitahuan darurat prioritas tinggi ketika jemaah menekan tombol SOS di lapangan.',
      importance: Importance.max,
      priority: Priority.high,
      fullScreenIntent: true,
      enableVibration: true,
      playSound: true,
    );

    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
      interruptionLevel: InterruptionLevel.critical,
    );

    const notificationDetails = NotificationDetails(
      android: androidDetails,
      iOS: darwinDetails,
    );

    try {
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: notificationDetails,
        payload: payload,
      );
    } catch (_) {
      // shortcut: Lewati kegagalan notifikasi native bila berjalan di environment mock/desktop tanpa runner native
    }
  }
}
