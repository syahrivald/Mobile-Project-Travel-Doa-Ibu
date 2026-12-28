import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/external_launcher.dart';
import '../../core/group_label.dart';
import '../../models/admin_tracking_models.dart';
import '../../services/travel_api.dart';
import '../sos/sos_pages.dart';

/// Modal Alert Pop-up Darurat ketika jemaah pertama kali mengaktifkan SOS (Gambar 2).
class AdminSosAlertDialog extends StatelessWidget {
  const AdminSosAlertDialog({
    super.key,
    required this.alert,
    required this.onViewLocation,
    required this.onCallJemaah,
    this.onCallMuthawwif,
    this.isMuthawwif = false,
    this.onDirections,
    this.api,
  });

  final AdminSosAlert alert;
  final VoidCallback onViewLocation;
  final VoidCallback onCallJemaah;

  /// Aksi "Hubungi Muthawwif" untuk penonton non-muthawwif (admin/jemaah).
  /// Untuk akun muthawwif sendiri tombol berubah menjadi "Hubungi Admin".
  final VoidCallback? onCallMuthawwif;
  final bool isMuthawwif;
  final VoidCallback? onDirections;

  /// Bila diisi, popup menampilkan aksi penanganan (acknowledge/resolve)
  /// yang benar-benar memanggil backend.
  final TravelApi? api;

  static const Color _red = Color(0xFFD32F2F);
  static const Color _gold = Color(0xFFECC485);
  static const Color _creamBg = Color(0xFFFFF9F0);
  static const Color _ink = Color(0xFF1F1F1F);

  @override
  Widget build(BuildContext context) {
    final distanceStr = alert.distanceToMuthawwifMeters != null
        ? '${GeodesicHelper.formatDistance(alert.distanceToMuthawwifMeters!)} dari mutawwif'
        : 'Jarak ke muthawwif belum diketahui';

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(28),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.15),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        padding: const EdgeInsets.all(24),
        // Layar pendek (mis. 360x640 dp) tidak muat satu kolom penuh: tanpa
        // scroll, isi meluap ~94 px dan tombol "Tangani Laporan" berada di
        // luar kotak dialog sehingga tidak bisa ditekan.
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
            // 1. Icon Berdenyut Merah
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                color: _red.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: const BoxDecoration(
                    color: _red,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.warning_rounded,
                    color: Colors.white,
                    size: 36,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),

            // 2. Headline Title & Subtitle
            Text(
              'SOS Darurat!',
              style: GoogleFonts.poppins(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: _red,
              ),
            ),
            const SizedBox(height: 6),
            Text.rich(
              TextSpan(
                style: GoogleFonts.poppins(fontSize: 14, color: _ink),
                children: [
                  TextSpan(
                    text: alert.jemaahName,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const TextSpan(text: ' menekan tombol SOS'),
                ],
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),

            // 3. Info Details Card (Krem)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: _creamBg,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFFF3E5D8)),
              ),
              child: Column(
                children: [
                  _buildDetailRow(
                    icon: Icons.people_outline_rounded,
                    text:
                        '${groupDisplayLabel(alert.groupName)} · ${alert.muthawwifName ?? 'Muthawwif belum tersedia'}',
                  ),
                  const SizedBox(height: 12),
                  _buildDetailRow(
                    icon: Icons.location_on_outlined,
                    text: alert.locationText,
                  ),
                  const SizedBox(height: 12),
                  _buildDetailRow(
                    icon: Icons.navigation_outlined,
                    text: distanceStr,
                  ),
                  const SizedBox(height: 12),
                  _buildDetailRow(
                    icon: Icons.access_time_rounded,
                    text: 'Dikirim ${alert.timeAgo}',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // 4. Tombol Utama: Lihat Lokasi Jemaah
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton.icon(
                onPressed: onViewLocation,
                icon: const Icon(Icons.location_on_outlined, size: 20, color: _ink),
                label: Text(
                  'Lihat Lokasi Jemaah',
                  style: GoogleFonts.poppins(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: _ink,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _gold,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),

            // 5. Tombol Sekunder: Telepon Jemaah & Hubungi Muthawwif/Admin.
            // Akun muthawwif tidak boleh diarahkan menghubungi dirinya sendiri:
            // kontaknya adalah admin travel (nomor WA publik `/settings`).
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onCallJemaah,
                    icon: const Icon(Icons.phone_outlined, size: 16, color: _ink),
                    label: Text(
                      'Telepon Jemaah',
                      style: GoogleFonts.poppins(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _ink,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      side: BorderSide(color: Colors.grey.shade300),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('sos-contact-officer'),
                    onPressed: isMuthawwif
                        ? () => _contactAdmin(context)
                        : onCallMuthawwif,
                    icon: Icon(
                      isMuthawwif
                          ? Icons.support_agent_outlined
                          : Icons.shield_outlined,
                      size: 16,
                      color: _ink,
                    ),
                    label: Text(
                      isMuthawwif ? 'Hubungi Admin' : 'Hubungi Mutawwif',
                      style: GoogleFonts.poppins(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _ink,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      side: BorderSide(color: Colors.grey.shade300),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (api != null) SosHandlingActions(api: api!, report: alert),
            if (api != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => SosListPage(api: api!),
                      ),
                    );
                  },
                  child: const Text('Semua laporan SOS'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Hubungi admin travel lewat WhatsApp publik (`/settings` → whatsapp_number).
  /// Tidak mengarang nomor: bila nomor belum tersedia, pengguna diberi tahu.
  Future<void> _contactAdmin(BuildContext context) async {
    String? raw;
    final api = this.api;
    if (api != null) {
      try {
        final settings = await api.settings();
        raw = (settings['whatsapp_number'] ?? '').toString();
      } catch (_) {
        raw = null;
      }
    }
    if (!context.mounted) return;
    if (raw == null || raw.trim().isEmpty) {
      ScaffoldMessenger.maybeOf(context)
        ?..clearSnackBars()
        ..showSnackBar(
          const SnackBar(content: Text('Nomor WhatsApp admin belum tersedia.')),
        );
      return;
    }
    await ExternalLauncher.whatsapp(context, raw, name: 'Admin Travel Doa Ibu');
  }

  Widget _buildDetailRow({required IconData icon, required String text}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: const Color(0xFF8D6E63)),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: GoogleFonts.poppins(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: _ink,
              height: 1.3,
            ),
          ),
        ),
      ],
    );
  }
}

