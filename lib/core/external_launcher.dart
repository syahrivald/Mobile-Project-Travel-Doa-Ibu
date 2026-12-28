import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart' as launcher;

/// Membuka aplikasi lain: telepon, WhatsApp, peta, dan tautan.
///
/// Tidak pernah berpura-pura berhasil: bila nomor tidak ada atau aplikasinya
/// tidak bisa dibuka, pengguna diberi tahu.
class ExternalLauncher {
  ExternalLauncher._();

  /// Dapat diganti pada test.
  static Future<bool> Function(Uri uri, launcher.LaunchMode mode) open = _open;

  static Future<bool> _open(Uri uri, launcher.LaunchMode mode) =>
      launcher.launchUrl(uri, mode: mode);

  /// Kembali ke peluncur asli (dipakai test setelah mengganti [open]).
  static void reset() => open = _open;

  static Uri? phoneUri(String? phone) {
    final value = phone?.trim() ?? '';
    // Nomor yang disamarkan server ("0812****") tidak bisa dihubungi.
    if (value.contains('*') || value.contains('•')) return null;
    final digits = value.replaceAll(RegExp(r'[^0-9+]'), '');
    if (digits.replaceAll('+', '').length < 6) return null;
    return Uri(scheme: 'tel', path: digits);
  }

  static Uri? whatsappUri(String? phone) {
    final tel = phoneUri(phone);
    if (tel == null) return null;
    var digits = tel.path.replaceAll('+', '');
    if (digits.startsWith('0')) {
      digits = '62${digits.substring(1)}';
    } else if (digits.startsWith('8')) {
      digits = '62$digits';
    }
    return Uri.parse('https://wa.me/$digits');
  }

  static Uri directionsUri(double latitude, double longitude) => Uri.https(
        'www.google.com',
        '/maps/dir/',
        {'api': '1', 'destination': '$latitude,$longitude', 'travelmode': 'walking'},
      );

  static Future<bool> call(BuildContext context, String? phone, {required String name}) =>
      _launch(
        context,
        phoneUri(phone),
        missing: 'Nomor telepon $name belum tersedia.',
        failed: 'Aplikasi telepon tidak dapat dibuka.',
      );

  static Future<bool> whatsapp(BuildContext context, String? phone, {required String name}) =>
      _launch(
        context,
        whatsappUri(phone),
        missing: 'Nomor WhatsApp $name belum tersedia.',
        failed: 'WhatsApp tidak dapat dibuka.',
      );

  static Future<bool> directions(BuildContext context, double? latitude, double? longitude) =>
      _launch(
        context,
        latitude == null || longitude == null ? null : directionsUri(latitude, longitude),
        missing: 'Lokasi tujuan belum tersedia.',
        failed: 'Aplikasi peta tidak dapat dibuka.',
      );

  /// Menampilkan satu titik di aplikasi peta.
  static Future<bool> showLocation(BuildContext context, double? latitude, double? longitude) =>
      _launch(
        context,
        latitude == null || longitude == null
            ? null
            : Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': '$latitude,$longitude'}),
        missing: 'Lokasi tujuan belum tersedia.',
        failed: 'Aplikasi peta tidak dapat dibuka.',
      );

  static Future<bool> _launch(
    BuildContext context,
    Uri? uri, {
    required String missing,
    required String failed,
  }) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    void tell(String message) {
      if (messenger == null || !messenger.mounted) return;
      messenger
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(message)));
    }

    if (uri == null) {
      tell(missing);
      return false;
    }
    try {
      if (await open(uri, launcher.LaunchMode.externalApplication)) return true;
    } catch (_) {
      // Tidak ada aplikasi yang menangani tautan ini.
    }
    tell(failed);
    return false;
  }
}
