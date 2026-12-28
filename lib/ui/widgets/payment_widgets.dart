import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

/// Bagian tampilan bersama halaman pembayaran (palet sama dengan halaman lain).
class PaymentColors {
  PaymentColors._();

  static const Color gold = Color(0xFFECC485);
  static const Color goldDark = Color(0xFF8B6B23);
  static const Color goldSoft = Color(0xFFFFF7EB);
  static const Color ink = Color(0xFF1F1F1F);
  static const Color muted = Color(0xFF72787D);
  static const Color background = Color(0xFFFFF8EC);
  static const Color border = Color(0xFFF1E7D5);
}

class PaymentCard extends StatelessWidget {
  const PaymentCard({super.key, required this.child, this.color = Colors.white, this.borderColor});

  final Widget child;
  final Color color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor ?? PaymentColors.border),
      ),
      child: child,
    );
  }
}

class PaymentSectionTitle extends StatelessWidget {
  const PaymentSectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 10),
      child: Text(
        text,
        style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: PaymentColors.ink),
      ),
    );
  }
}

class PaymentRow extends StatelessWidget {
  const PaymentRow(this.label, this.value, {super.key, this.strong = false});

  final String label;
  final String value;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Label ikut menyesuaikan: di layar kecil dengan huruf besar, label yang
          // kaku mendorong nominal keluar layar.
          Flexible(
            flex: 2,
            child: Text(label, style: GoogleFonts.poppins(fontSize: 12.5, color: PaymentColors.muted)),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 3,
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: GoogleFonts.poppins(
                fontSize: strong ? 15 : 12.5,
                fontWeight: strong ? FontWeight.w800 : FontWeight.w600,
                color: PaymentColors.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum PaymentNoticeKind { info, success, warning, error }

class PaymentNotice extends StatelessWidget {
  const PaymentNotice(this.message, {super.key, this.kind = PaymentNoticeKind.info});

  final String message;
  final PaymentNoticeKind kind;

  @override
  Widget build(BuildContext context) {
    final (background, border, foreground, icon) = switch (kind) {
      PaymentNoticeKind.info => (
          PaymentColors.goldSoft,
          const Color(0xFFE8B972),
          const Color(0xFF4A3B22),
          Icons.info_outline_rounded,
        ),
      PaymentNoticeKind.success => (
          const Color(0xFFE8F5E9),
          const Color(0xFFA5D6A7),
          const Color(0xFF1B5E20),
          Icons.check_circle_outline_rounded,
        ),
      PaymentNoticeKind.warning => (
          const Color(0xFFFFF3CD),
          const Color(0xFFFFE08A),
          const Color(0xFF7A5B00),
          Icons.schedule_rounded,
        ),
      PaymentNoticeKind.error => (
          const Color(0xFFFDE8E8),
          const Color(0xFFF8B4B4),
          const Color(0xFF991B1B),
          Icons.error_outline_rounded,
        ),
    };
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: foreground),
          const SizedBox(width: 10),
          Expanded(
            child: Text(message, style: GoogleFonts.poppins(fontSize: 12, height: 1.45, color: foreground)),
          ),
        ],
      ),
    );
  }
}

/// Pilihan bergaya radio untuk nominal, metode, dan rekening tujuan.
class PaymentChoiceTile extends StatelessWidget {
  const PaymentChoiceTile({
    super.key,
    required this.selected,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.icon,
    this.trailing,
  });

  final bool selected;
  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        button: true,
        selected: selected,
        child: Material(
          color: selected ? PaymentColors.goldSoft : Colors.white,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(16),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: selected ? const Color(0xFFE8B972) : PaymentColors.border,
                  width: selected ? 1.5 : 1,
                ),
              ),
              child: Row(
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 24, color: PaymentColors.ink),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: GoogleFonts.poppins(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: PaymentColors.ink,
                          ),
                        ),
                        if (subtitle != null)
                          Text(
                            subtitle!,
                            style: GoogleFonts.poppins(fontSize: 11.5, height: 1.4, color: PaymentColors.muted),
                          ),
                      ],
                    ),
                  ),
                  if (trailing != null) ...[const SizedBox(width: 8), trailing!],
                  const SizedBox(width: 10),
                  Icon(
                    selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                    size: 22,
                    color: selected ? PaymentColors.goldDark : const Color(0xFFB8BEC4),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Baris nomor VA/rekening/nominal dengan tombol salin.
class PaymentCopyRow extends StatelessWidget {
  const PaymentCopyRow({super.key, required this.label, required this.value, this.display, this.note});

  final String label;

  /// Yang disalin (tanpa titik/spasi).
  final String value;

  /// Yang ditampilkan; sama dengan [value] bila kosong.
  final String? display;
  final String? note;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: GoogleFonts.poppins(fontSize: 11.5, color: PaymentColors.muted)),
                Text(
                  display ?? value,
                  style: GoogleFonts.poppins(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                    color: PaymentColors.ink,
                  ),
                ),
                if (note != null && note!.isNotEmpty)
                  Text(note!, style: GoogleFonts.poppins(fontSize: 11.5, color: PaymentColors.muted)),
              ],
            ),
          ),
          TextButton.icon(
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              await Clipboard.setData(ClipboardData(text: value));
              messenger
                ..clearSnackBars()
                ..showSnackBar(SnackBar(content: Text('$label disalin.')));
            },
            style: TextButton.styleFrom(foregroundColor: PaymentColors.goldDark),
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: Text('Salin', style: GoogleFonts.poppins(fontSize: 12.5, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}

class PaymentPrimaryButton extends StatelessWidget {
  const PaymentPrimaryButton({super.key, required this.label, required this.onPressed, this.busy = false});

  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: busy ? null : onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: PaymentColors.gold,
          foregroundColor: PaymentColors.ink,
          disabledBackgroundColor: const Color(0xFFF1E3CB),
          elevation: 0,
          padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(100)),
        ),
        child: busy
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2, color: PaymentColors.ink),
              )
            : Text(label, style: GoogleFonts.poppins(fontSize: 14, fontWeight: FontWeight.w800)),
      ),
    );
  }
}

class PaymentSecondaryButton extends StatelessWidget {
  const PaymentSecondaryButton({super.key, required this.label, required this.onPressed, this.busy = false});

  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton(
        onPressed: busy ? null : onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: PaymentColors.ink,
          side: const BorderSide(color: PaymentColors.gold),
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(100)),
        ),
        child: busy
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: PaymentColors.ink),
              )
            : Text(label, style: GoogleFonts.poppins(fontSize: 13.5, fontWeight: FontWeight.w700)),
      ),
    );
  }
}

/// Hitung mundur batas waktu bayar. Hanya teks ini yang digambar ulang tiap detik.
class PaymentCountdown extends StatefulWidget {
  const PaymentCountdown({super.key, required this.expiresAt, required this.onFinished});

  final DateTime expiresAt;
  final VoidCallback onFinished;

  @override
  State<PaymentCountdown> createState() => _PaymentCountdownState();
}

class _PaymentCountdownState extends State<PaymentCountdown> {
  Timer? _timer;
  late Duration _left;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(PaymentCountdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expiresAt != widget.expiresAt) _start();
  }

  void _start() {
    _timer?.cancel();
    _left = _remaining();
    if (_left == Duration.zero) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final left = _remaining();
      setState(() => _left = left);
      if (left == Duration.zero) {
        timer.cancel();
        widget.onFinished();
      }
    });
  }

  Duration _remaining() {
    final left = widget.expiresAt.difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String two(int value) => value.toString().padLeft(2, '0');
    return Text(
      '${two(_left.inHours)}:${two(_left.inMinutes % 60)}:${two(_left.inSeconds % 60)}',
      style: GoogleFonts.poppins(
        fontSize: 22,
        fontWeight: FontWeight.w800,
        color: PaymentColors.ink,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

AppBar buildPaymentAppBar(String title) => AppBar(
      backgroundColor: PaymentColors.background,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: true,
      title: Text(
        title,
        style: GoogleFonts.poppins(fontSize: 17, fontWeight: FontWeight.w700, color: PaymentColors.ink),
      ),
    );
