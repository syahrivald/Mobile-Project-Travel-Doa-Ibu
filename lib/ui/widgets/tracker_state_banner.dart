import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../services/travel_api.dart';

/// Banner status tracker untuk konsumen sekunder peta.
///
/// Konsumen sekunder sebelumnya diam ketika tracker gagal dimuat: peta tetap
/// tampil tanpa penjelasan, seolah grup memang kosong. Banner ini membedakan
/// empat keadaan yang sebelumnya melebur menjadi satu: tidak punya akses,
/// gangguan jaringan, kegagalan server, dan grup tanpa anggota.
///
/// Setiap instance memakai [scope] agar test dan QA bisa menunjuk elemen yang
/// tepat, mis. `track-muthawwif-state-unauthorized`,
/// `my-location-state-network`, `muthawwif-maps-retry`.
class TrackerStateBanner extends StatelessWidget {
  const TrackerStateBanner({
    super.key,
    required this.status,
    required this.scope,
    this.onRetry,
  });

  final TrackerStatus? status;

  /// Awalan key, unik per layar.
  final String scope;

  /// Hanya ditampilkan untuk gangguan sementara (jaringan/5xx).
  final Future<void> Function()? onRetry;

  static const Color _ink = Color(0xFF1E293B);
  static const Color _muted = Color(0xFF64748B);
  static const Color _red = Color(0xFFEF4444);
  static const Color _amber = Color(0xFFB45309);

  String get _stateName => switch (status) {
        TrackerStatus.unauthorized => 'unauthorized',
        TrackerStatus.network => 'network',
        TrackerStatus.server => 'server',
        TrackerStatus.empty => 'empty',
        TrackerStatus.ok || null => 'ok',
      };

  @override
  Widget build(BuildContext context) {
    final current = status;
    if (current == null || current == TrackerStatus.ok) {
      return const SizedBox.shrink();
    }

    final (IconData icon, Color color, String title, String subtitle) =
        switch (current) {
      TrackerStatus.unauthorized => (
          Icons.lock_outline_rounded,
          _red,
          'Tidak punya akses',
          'Sesi atau peran akun ini tidak berhak melihat data pelacakan.',
        ),
      TrackerStatus.network => (
          Icons.wifi_off_rounded,
          _amber,
          'Tidak dapat terhubung',
          'Periksa koneksi internet lalu coba lagi.',
        ),
      TrackerStatus.server => (
          Icons.cloud_off_rounded,
          _amber,
          'Server bermasalah',
          'Data pelacakan gagal dimuat dari server.',
        ),
      TrackerStatus.empty => (
          Icons.groups_outlined,
          _muted,
          'Belum ada data',
          'Belum ada anggota rombongan untuk ditampilkan.',
        ),
      TrackerStatus.ok => (
          Icons.check_circle_outline_rounded,
          _muted,
          '',
          '',
        ),
    };

    final retry = onRetry;
    return Container(
      key: Key('$scope-state-$_stateName'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.28)),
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
          if (retry != null &&
              (current == TrackerStatus.network ||
                  current == TrackerStatus.server)) ...[
            const SizedBox(width: 6),
            TextButton(
              key: Key('$scope-retry'),
              onPressed: () => retry(),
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
}
