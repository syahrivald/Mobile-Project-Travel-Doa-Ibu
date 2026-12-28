import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:qr_flutter/qr_flutter.dart';

import '../core/file_sharing.dart';
import '../models/ticket_order.dart';

/// Halaman E-Tiket Digital (Boarding Pass) sesuai Gambar 1
/// QR hanya dirender dari token tiket yang ditandatangani backend.
class ETicketViewPage extends StatefulWidget {
  const ETicketViewPage({
    super.key,
    required this.ticket});

  final TicketOrder ticket;

  @override
  State<ETicketViewPage> createState() => _ETicketViewPageState();
}

class _ETicketViewPageState extends State<ETicketViewPage> {
  final GlobalKey _cardKey = GlobalKey();
  bool _exporting = false;

  TicketOrder get ticket => widget.ticket;

  String get _fileName => 'E-Tiket-${ticket.bookingCode}.png';

  /// Gambar kartu tiket apa adanya di layar, termasuk QR.
  Future<Uint8List> _captureCard() async {
    final boundary = _cardKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 3);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  Future<void> _export(Future<String?> Function(Uint8List image) action, String failure) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    String? message;
    try {
      message = await action(await _captureCard());
    } catch (_) {
      message = failure;
    }
    if (!mounted) return;
    setState(() => _exporting = false);
    if (message == null) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          // Di atas tombol Bagikan & Unduh, supaya keduanya tidak tertutup.
          margin: EdgeInsets.fromLTRB(20, 0, 20, 84 + MediaQuery.paddingOf(context).bottom),
        ),
      );
  }

  Future<void> _download() => _export((image) async {
        final path = await FileSharing.save(_fileName, image);
        return path == null ? null : 'E-tiket ${ticket.bookingCode} tersimpan.';
      }, 'E-tiket gagal disimpan. Coba lagi.');

  Future<void> _share() => _export((image) async {
        await FileSharing.share(
          text: 'E-Tiket Travel Doa Ibu\n${ticket.packageName}\nKode booking: ${ticket.bookingCode}',
          imageName: _fileName,
          image: image,
        );
        return null;
      }, 'E-tiket gagal dibagikan. Coba lagi.');

  static const Color _gold = Color(0xFFECC485);
  static const Color _ink = Color(0xFF1F1F1F);
  static const Color _bg = Color(0xFFFFF8EC);

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Scaffold(
      backgroundColor: _bg,
      body: Stack(
        children: [
          // Background Header Menara/Kubah Masjid
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 250,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.asset(
                  'assets/images/Background.webp',
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) => Image.asset(
                    'assets/images/Background.png',
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) => Container(color: const Color(0xFF1F1B16)),
                  ),
                ),
                Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.55),
                        _bg.withValues(alpha: 0.1),
                        _bg,
                      ],
                      stops: const [0.0, 0.65, 1.0],
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Konten Utama
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                // Header Navigasi
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12,
                  ),
                  child: Row(
                    children: [
                      InkWell(
                        onTap: () => Navigator.pop(context),
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.1),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: const Icon(Icons.arrow_back, color: _ink, size: 20,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Center(
                          child: Text(
                            'E-Tiket',
                            style: GoogleFonts.poppins(
                              color: _gold,
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 40), // spacer penyeimbang
                    ],
                  ),
                ),

                // Card Tiket Scrollable
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(20, 8, 20, bottomInset + 100),
                    child: Column(
                      children: [
                        RepaintBoundary(key: _cardKey, child: _buildTicketCard(context))]),
                  ),
                ),
              ],
            ),
          ),

          // Floating Action Buttons di Bawah
          Positioned(
            left: 20,
            right: 20,
            bottom: bottomInset > 0 ? bottomInset + 8 : 20,
            child: Row(
              children: [
                // Tombol Bagikan
                Expanded(
                  child: Container(
                    height: 52,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.06),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: _exporting ? null : _share,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.share_outlined, color: _ink, size: 18,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'Bagikan',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.poppins(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                  color: _ink,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),

                // Tombol Unduh E-Tiket
                Expanded(
                  child: Container(
                    height: 52,
                    decoration: BoxDecoration(
                      color: _gold,
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [
                        BoxShadow(
                          color: _gold.withValues(alpha: 0.35),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: _exporting ? null : _download,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.file_download_outlined, color: _ink, size: 18,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'Unduh E-Tiket',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.poppins(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                  color: _ink,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTicketCard(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        children: [
          // BAGIAN ATAS TIKET
          Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Maskapai & Badge Status
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        ticket.airlines.isNotEmpty ? ticket.airlines.join(', ') : ticket.airline,
                        style: GoogleFonts.poppins(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFFD32F2F),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _buildStatusBadge(),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'E-Tiket Perjalanan · Order ID ${ticket.id}',
                  style: GoogleFonts.poppins(
                    fontSize: 12,
                    color: Colors.grey.shade600,
                  ),
                ),
                const SizedBox(height: 22),

                // Visual Rute Penerbangan
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // Berangkat
                    Expanded(
                      flex: 3,
                      child: _buildRouteEnd(
                        title: ticket.hasAirports ? ticket.originCode : 'Berangkat',
                        subtitle: ticket.originCity,
                        schedule: ticket.departureSchedule,
                        alignEnd: false,
                      ),
                    ),

                    // Garis & Ikon Pesawat di Tengah
                    Expanded(
                      flex: 4,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Column(
                          children: [
                            Stack(
                              alignment: Alignment.center,
                              children: [
                                Divider(color: Colors.grey.shade300, thickness: 1.2,
                                ),
                                Container(
                                  padding: const EdgeInsets.all(5),
                                  decoration: const BoxDecoration(
                                    color: Color(0xFFFFF4DE),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.flight_takeoff_rounded,
                                    size: 15,
                                    color: Color(0xFF9E651E),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                ticket.transitInfo,
                                textAlign: TextAlign.center,
                                style: GoogleFonts.poppins(
                                  fontSize: 10,
                                  color: Colors.grey.shade600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    // Tiba / pulang
                    Expanded(
                      flex: 3,
                      child: _buildRouteEnd(
                        title: ticket.hasAirports ? ticket.destinationCode : 'Pulang',
                        subtitle: ticket.destinationCity,
                        schedule: ticket.hasAirports ? ticket.arrivalSchedule : ticket.returnDateFormatted,
                        alignEnd: true,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),

                // Grid Rincian Penumpang (2 Kolom)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Kolom Kiri
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildFieldItem('Penumpang', ticket.passengerName),
                          const SizedBox(height: 14),
                          _buildFieldItem('Penerbangan', ticket.flightCodePair),
                          const SizedBox(height: 14),
                          _buildFieldItem('Kursi', ticket.seatNumber),
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),

                    // Kolom Kanan
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildFieldItem('Kode Booking', ticket.bookingCode),
                          const SizedBox(height: 14),
                          _buildFieldItem('Tipe Kamar', ticket.roomType),
                          const SizedBox(height: 14),
                          _buildFieldItem('Bagasi', ticket.baggageWeight),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // PEMISAH DENGAN NOTCH BULAT DI KIRI & KANAN
          _buildNotchDivider(),

          // BAGIAN BAWAH TIKET (QR Code)
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.grey.shade200, width: 1.5),
                  ),
                  child: SizedBox(
                    width: 190,
                    height: 190,
                    child: ticket.qrToken == null
                        ? const Center(
                            child: Padding(
                              padding: EdgeInsets.all(16),
                              child: Text(
                                'QR resmi belum diterbitkan untuk pesanan ini.',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          )
                        : QrImageView(
                            data: ticket.qrToken!,
                            version: QrVersions.auto,
                            errorCorrectionLevel: QrErrorCorrectLevel.M,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  ticket.qrToken == null
                      ? 'E-tiket tersedia setelah pesanan dikonfirmasi'
                      : 'Tunjukkan QR resmi ini saat check-in',
                  style: GoogleFonts.poppins(
                    fontSize: 12,
                    color: Colors.grey.shade600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  ticket.ticketNumber.isEmpty
                      ? 'Nomor tiket belum diterbitkan'
                      : 'No. Tiket ${ticket.ticketNumber}',
                  style: GoogleFonts.poppins(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: _ink,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusBadge() {
    final (label, background, foreground, icon) = ticket.isCancelled
        ? ('Dibatalkan', const Color(0xFFFDE8E8), const Color(0xFF991B1B), Icons.cancel_rounded)
        : ticket.isCompleted || ticket.statusGroup == 'completed'
            ? ('Selesai', const Color(0xFFE2E3E5), const Color(0xFF383D41), Icons.done_all_rounded)
            : ticket.isConfirmed || ticket.qrToken != null
                ? ('Dikonfirmasi', const Color(0xFFE8F5E9), const Color(0xFF2E7D32), Icons.check_circle_rounded)
                : ('Belum dikonfirmasi', const Color(0xFFFFF3CD), const Color(0xFF856404), Icons.schedule_rounded);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: foreground),
          const SizedBox(width: 4),
          Text(
            label,
            style: GoogleFonts.poppins(fontSize: 11, fontWeight: FontWeight.w600, color: foreground),
          ),
        ],
      ),
    );
  }

  /// Satu sisi perjalanan. Jam hanya tampil bila memang ada di data.
  Widget _buildRouteEnd({
    required String title,
    required String subtitle,
    required String schedule,
    required bool alignEnd,
  }) {
    final parts = schedule.split(' - ');
    return Column(
      crossAxisAlignment: alignEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            title,
            style: GoogleFonts.poppins(
              fontSize: ticket.hasAirports ? 24 : 15,
              fontWeight: FontWeight.w800,
              color: _ink,
            ),
          ),
        ),
        if (subtitle.isNotEmpty)
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.poppins(fontSize: 11, color: Colors.grey.shade600),
          ),
        const SizedBox(height: 4),
        if (parts.length > 1)
          Text(
            parts[1],
            style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: _ink),
          ),
        Text(
          parts.first,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: alignEnd ? TextAlign.right : TextAlign.left,
          style: GoogleFonts.poppins(fontSize: 11, color: Colors.grey.shade600),
        ),
      ],
    );
  }

  Widget _buildFieldItem(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.poppins(
            fontSize: 11,
            color: Colors.grey.shade500),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: GoogleFonts.poppins(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: _ink,
          ),
        ),
      ],
    );
  }

  Widget _buildNotchDivider() {
    return SizedBox(
      height: 28,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Garis Putus-putus
          LayoutBuilder(
            builder: (context, constraints) {
              const dashWidth = 6.0;
              const dashSpace = 4.0;
              final width = constraints.maxWidth - 40; // menyisakan jarak notch
              final count = (width / (dashWidth + dashSpace)).floor();
              return Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(
                  count,
                  (_) => Container(
                    width: dashWidth,
                    height: 1.5,
                    margin: const EdgeInsets.symmetric(horizontal: dashSpace / 2,
                    ),
                    color: Colors.grey.shade300,
                  ),
                ),
              );
            },
          ),
          // Notch Kiri (lingkaran yang memotong kartu menyatu dengan background)
          Positioned(
            left: -14,
            child: Container(
              width: 28,
              height: 28,
              decoration: const BoxDecoration(
                color: _bg,
                shape: BoxShape.circle,
              ),
            ),
          ),
          // Notch Kanan
          Positioned(
            right: -14,
            child: Container(
              width: 28,
              height: 28,
              decoration: const BoxDecoration(
                color: _bg,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
