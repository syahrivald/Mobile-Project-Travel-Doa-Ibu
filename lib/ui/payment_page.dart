import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart' show LaunchMode;

import '../core/api_client.dart';
import '../core/external_launcher.dart';
import '../core/rupiah.dart';
import '../core/smooth_page_route.dart';
import '../models/payment_models.dart';
import '../services/travel_api.dart';
import 'manual_transfer_page.dart';
import 'widgets/payment_widgets.dart';

enum _Method { online, manual }

/// Halaman pembayaran satu pesanan.
///
/// Alurnya seperti aplikasi belanja/travel pada umumnya: pilih nominal (DP/lunas)
/// dan metode, bayar di halaman Midtrans yang dibuka di dalam aplikasi, lalu
/// status diperbarui sendiri saat pengguna kembali. Berhasil atau tidaknya selalu
/// ditentukan server, tidak pernah ditebak aplikasi.
class PaymentPage extends StatefulWidget {
  const PaymentPage({
    super.key,
    required this.api,
    required this.bookingId,
    this.justBooked = false,
    this.pollInterval = const Duration(seconds: 15),
  });

  final TravelApi api;
  final int bookingId;

  /// Dibuka langsung setelah pesanan dibuat.
  final bool justBooked;
  final Duration pollInterval;

  @override
  State<PaymentPage> createState() => _PaymentPageState();
}

class _PaymentPageState extends State<PaymentPage> with WidgetsBindingObserver {
  BookingBill? _bill;
  PaymentOptions _options = const PaymentOptions();
  OnlineTransaction? _transaction;

  /// Alasan admin menolak bukti transfer terakhir, bila ada.
  String? _rejectionNote;

  bool _loading = true;
  String? _loadError;
  String? _actionError;
  bool _starting = false;
  bool _checking = false;
  bool _manualCheck = false;

  /// Pengguna memilih mengganti nominal/metode walau masih ada transaksi terbuka.
  bool _changingChoice = false;
  bool _payDownPayment = false;
  _Method _method = _Method.online;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Pengguna kembali dari halaman bayar / aplikasi bank: langsung cek hasilnya.
    if (state == AppLifecycleState.resumed) _checkStatus();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final results = await Future.wait([
        widget.api.bookingDetail(widget.bookingId),
        widget.api.paymentInfo(),
      ]);
      final note = await _loadRejectionNote();
      if (!mounted) return;
      final bill = BookingBill.fromBooking(results[0]);
      final options = PaymentOptions.fromJson(results[1]);
      setState(() {
        _bill = bill;
        _options = options;
        _rejectionNote = note;
        _transaction = bill.openTransaction;
        _changingChoice = false;
        _payDownPayment = bill.preferredPlan == 'dp' && bill.downPayment(options) != null;
        _method = options.onlineAvailable ? _Method.online : _Method.manual;
        _loading = false;
      });
      _syncPolling();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = _messageOf(error, 'Tagihan gagal dimuat. Periksa koneksi lalu coba lagi.');
      });
    }
  }

  /// Pelengkap saja: kegagalannya tidak boleh menghalangi pembayaran.
  Future<String?> _loadRejectionNote() async {
    try {
      final payments = await widget.api.bookingPayments(widget.bookingId);
      if (payments.isEmpty || payments.first['status'] != 'rejected') return null;
      final note = payments.first['admin_note']?.toString().trim() ?? '';
      return note.isEmpty ? 'Bukti transfer sebelumnya ditolak admin.' : 'Bukti transfer sebelumnya ditolak admin: $note';
    } catch (_) {
      return null;
    }
  }

  Future<void> _refreshBill() async {
    try {
      final booking = await widget.api.bookingDetail(widget.bookingId);
      if (!mounted || booking.isEmpty) return;
      setState(() => _bill = BookingBill.fromBooking(booking));
    } catch (_) {
      // Status transaksi sudah tampil; tagihan dimuat ulang pada kesempatan berikutnya.
    }
  }

  void _syncPolling() {
    if (_transaction?.isOpen != true) {
      _pollTimer?.cancel();
      _pollTimer = null;
      return;
    }
    _pollTimer ??= Timer.periodic(widget.pollInterval, (_) {
      final visible = ModalRoute.of(context)?.isCurrent ?? true;
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (visible && (lifecycle == null || lifecycle == AppLifecycleState.resumed)) _checkStatus();
    });
  }

  Future<void> _checkStatus({bool manual = false}) async {
    final current = _transaction;
    if (current == null || !current.isPending || _checking) return;
    _checking = true;
    if (manual) setState(() => _manualCheck = true);
    try {
      final data = await widget.api.onlinePaymentStatus(current.orderId);
      if (!mounted || data.isEmpty) return;
      final next = OnlineTransaction.fromJson(data);
      // Transaksi bisa sudah diganti pengguna selama menunggu jawaban server.
      if (_transaction?.orderId != next.orderId) return;
      setState(() => _transaction = next);
      _syncPolling();
      if (next.status != current.status || !next.isOpen) {
        // Pesan "belum kami terima" dari pengecekan sebelumnya sudah tidak berlaku.
        ScaffoldMessenger.of(context).clearSnackBars();
        TravelApi.notifyBookingsChanged();
        await _refreshBill();
      } else if (manual) {
        _showMessage('Pembayaran belum kami terima. Bila baru saja membayar, tunggu 1–2 menit lalu cek lagi.');
      }
    } catch (error) {
      if (manual) _showMessage(_messageOf(error, 'Status belum dapat dicek. Coba lagi.'));
    } finally {
      _checking = false;
      if (mounted && manual) setState(() => _manualCheck = false);
    }
  }

  double get _selectedAmount {
    final bill = _bill!;
    final downPayment = bill.downPayment(_options);
    if (_payDownPayment && downPayment != null) return downPayment;
    return bill.remainingAmount ?? 0;
  }

  Future<void> _payOnline() async {
    final bill = _bill!;
    final open = _transaction?.isOpen == true ? _transaction : null;
    if (open != null && open.amount.round() != _selectedAmount.round()) {
      final confirmed = await _confirmReplace(open);
      if (!mounted || !confirmed) return;
    }
    setState(() {
      _starting = true;
      _actionError = null;
    });
    try {
      final usesDownPayment = _payDownPayment && bill.downPayment(_options) != null;
      final data = await widget.api.startOnlinePayment(
        bill.bookingId,
        purpose: usesDownPayment ? 'dp' : (bill.hasPaidSomething ? 'remaining' : 'full'),
      );
      final transaction = OnlineTransaction.fromJson(data);
      if (!mounted) return;
      setState(() {
        _starting = false;
        _transaction = transaction;
        _changingChoice = false;
      });
      _syncPolling();
      TravelApi.notifyBookingsChanged();
      await _openPaymentWindow(transaction);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _actionError = _messageOf(error, 'Pembayaran gagal dimulai. Periksa koneksi lalu coba lagi.');
      });
    }
  }

  /// Halaman Midtrans dibuka di atas aplikasi (Custom Tab), sehingga tombol kembali
  /// langsung menuju halaman ini dan aplikasi e-wallet tetap bisa terbuka.
  Future<void> _openPaymentWindow(OnlineTransaction transaction) async {
    final uri = Uri.tryParse(transaction.redirectUrl ?? '');
    if (uri != null && uri.hasScheme) {
      for (final mode in const [LaunchMode.inAppBrowserView, LaunchMode.externalApplication]) {
        try {
          if (await ExternalLauncher.open(uri, mode)) return;
        } catch (_) {
          // Coba cara berikutnya.
        }
      }
    }
    _showMessage('Halaman pembayaran tidak dapat dibuka. Coba lagi.');
  }

  Future<bool> _confirmReplace(OnlineTransaction open) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Ganti nominal pembayaran?'),
        content: Text(
          'Tagihan ${formatRupiah(open.amount)} yang masih terbuka akan diganti menjadi '
          '${formatRupiah(_selectedAmount)}. Jangan lagi membayar ke nomor atau kode dari tagihan sebelumnya.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Kembali')),
          TextButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Ya, Ganti')),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _openManualTransfer() async {
    final sent = await Navigator.of(context).push<bool>(
      SmoothPageRoute(
        page: ManualTransferPage(
          api: widget.api,
          bill: _bill!,
          options: _options,
          amount: _selectedAmount,
          openTransaction: _transaction?.isOpen == true ? _transaction : null,
        ),
      ),
    );
    if (sent == true && mounted) {
      TravelApi.notifyBookingsChanged();
      await _load();
    }
  }

  String _messageOf(Object error, String fallback) {
    if (error is! ApiException) return fallback;
    if (error.statusCode == 429) {
      final seconds = error.retryAfterSeconds;
      final wait = seconds == null ? 'beberapa menit' : '${(seconds / 60).ceil()} menit';
      return 'Terlalu banyak percobaan pembayaran. Coba lagi dalam $wait.';
    }
    for (final messages in error.errors.values) {
      if (messages.isNotEmpty) return messages.first;
    }
    return error.message;
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: PaymentColors.background,
      appBar: buildPaymentAppBar('Pembayaran'),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 600), child: _buildBody()),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: PaymentColors.gold));
    }
    final bill = _bill;
    if (_loadError != null || bill == null) {
      return _buildCentered(
        icon: Icons.cloud_off_outlined,
        title: 'Tagihan tidak dapat dimuat',
        message: _loadError ?? 'Coba lagi beberapa saat lagi.',
        actions: [PaymentPrimaryButton(label: 'Coba Lagi', onPressed: _load)],
      );
    }

    final transaction = _transaction;
    if (transaction != null && transaction.isPaid) return _buildSuccess(bill, transaction);
    if (bill.isCancelled) {
      return _buildCentered(
        icon: Icons.cancel_outlined,
        title: 'Pesanan sudah dibatalkan',
        message: 'Pesanan ${bill.code} tidak dapat dibayar lagi. Silakan buat pesanan baru.',
        actions: [_closeButton('Kembali ke Pesanan')],
      );
    }
    if (bill.isPaid) {
      return _buildCentered(
        icon: Icons.check_rounded,
        title: 'Pesanan sudah lunas',
        message: 'Terima kasih, pembayaran pesanan ${bill.code} sudah kami terima seluruhnya.',
        actions: [_closeButton('Lihat Pesanan')],
      );
    }
    if (bill.isWaitingVerification) {
      return _buildCentered(
        icon: Icons.hourglass_top_rounded,
        title: 'Bukti transfer sedang diperiksa',
        message: 'Admin akan memverifikasi bukti transfer pesanan ${bill.code}. '
            'Status pembayaran berubah otomatis setelah diverifikasi.',
        actions: [
          _closeButton('Lihat Pesanan'),
          PaymentSecondaryButton(label: 'Muat Ulang Status', onPressed: _load),
        ],
      );
    }
    if (bill.remainingAmount == null) {
      return _buildCentered(
        icon: Icons.sell_outlined,
        title: 'Harga belum ditetapkan',
        message: 'Admin akan menghubungi Anda untuk memastikan harga pesanan ${bill.code}. '
            'Setelah itu pembayaran bisa dilakukan dari halaman ini.',
        actions: [_closeButton('Lihat Pesanan')],
      );
    }
    if (transaction != null && transaction.isOpen && !_changingChoice) {
      return _buildPending(bill, transaction);
    }
    return _buildSelection(bill);
  }

  Widget _closeButton(String label) =>
      PaymentPrimaryButton(label: label, onPressed: () => Navigator.of(context).maybePop());

  Widget _buildCentered({
    required IconData icon,
    required String title,
    required String message,
    required List<Widget> actions,
    Widget? details,
  }) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 40, 20, 24),
      children: [
        Center(
          child: Container(
            width: 76,
            height: 76,
            decoration: const BoxDecoration(color: PaymentColors.gold, shape: BoxShape.circle),
            child: Icon(icon, size: 38, color: PaymentColors.ink),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          title,
          textAlign: TextAlign.center,
          style: GoogleFonts.poppins(fontSize: 18, fontWeight: FontWeight.w800, color: PaymentColors.ink),
        ),
        const SizedBox(height: 8),
        Text(
          message,
          textAlign: TextAlign.center,
          style: GoogleFonts.poppins(fontSize: 13, height: 1.5, color: PaymentColors.muted),
        ),
        const SizedBox(height: 24),
        ?details,
        for (final action in actions) Padding(padding: const EdgeInsets.only(bottom: 10), child: action),
      ],
    );
  }

  Widget _buildSuccess(BookingBill bill, OnlineTransaction transaction) {
    final remaining = bill.remainingAmount ?? 0;
    final paidInFull = bill.isPaid || remaining <= 0;
    // Tagihan dimuat terpisah dari status transaksi. Selama belum ikut terbarui,
    // sisa tagihan jangan ditampilkan (apalagi ditawarkan untuk dibayar lagi).
    final showRemaining = !paidInFull && bill.paidAmount.round() >= transaction.amount.round();
    return _buildCentered(
      icon: Icons.check_rounded,
      title: transaction.purpose == 'dp' && !paidInFull ? 'DP Berhasil Dibayar' : 'Pembayaran Berhasil',
      message: 'Pembayaran sudah kami terima. Admin akan mengonfirmasi keberangkatan Anda, '
          'lalu e-tiket muncul di menu Tiket.',
      details: PaymentCard(
        child: Column(
          children: [
            PaymentRow('Dibayar', formatRupiah(transaction.amount), strong: true),
            const Divider(height: 18, color: PaymentColors.border),
            PaymentRow('Pesanan', bill.code),
            if (transaction.methodLabel != null) PaymentRow('Metode', transaction.methodLabel!),
            if (transaction.paidAt != null) PaymentRow('Waktu', formatDateTime(transaction.paidAt!)),
            PaymentRow('Nomor transaksi', transaction.orderId),
            if (showRemaining) PaymentRow('Sisa tagihan', formatRupiah(remaining)),
          ],
        ),
      ),
      actions: [
        _closeButton('Lihat Pesanan'),
        if (showRemaining)
          PaymentSecondaryButton(label: 'Bayar Pelunasan Sekarang', onPressed: _load),
      ],
    );
  }

  Widget _buildSummary(BookingBill bill) {
    final departure = formatTanggal(bill.departureDate);
    return PaymentCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            bill.packageName,
            style: GoogleFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: PaymentColors.ink),
          ),
          const SizedBox(height: 6),
          PaymentRow('Kode pesanan', bill.code),
          if (departure != null) PaymentRow('Keberangkatan', departure),
          if (bill.roomType != null) PaymentRow('Tipe kamar', bill.roomType!),
          if (bill.pricePerPerson != null)
            PaymentRow('Harga', '${bill.participants} × ${formatRupiah(bill.pricePerPerson!)}'),
          const Divider(height: 18, color: PaymentColors.border),
          PaymentRow('Total pesanan', formatRupiah(bill.totalPrice ?? bill.remainingAmount!), strong: true),
          if (bill.hasPaidSomething) ...[
            PaymentRow('Sudah dibayar', formatRupiah(bill.paidAmount)),
            PaymentRow('Sisa tagihan', formatRupiah(bill.remainingAmount!)),
          ],
        ],
      ),
    );
  }

  Widget _buildSelection(BookingBill bill) {
    final downPayment = bill.downPayment(_options);
    final previous = _transaction;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            children: [
              if (widget.justBooked && previous == null)
                PaymentNotice(
                  'Pesanan ${bill.code} berhasil dibuat. Selesaikan pembayaran agar segera diproses admin.',
                  kind: PaymentNoticeKind.success,
                ),
              if (previous != null && !previous.isOpen)
                PaymentNotice(
                  switch (previous.status) {
                    'failed' => 'Pembayaran sebelumnya gagal dan dana tidak tercatat. Silakan coba lagi.',
                    'cancelled' => 'Pembayaran sebelumnya dibatalkan. Silakan buat pembayaran baru.',
                    'refunded' => 'Dana pembayaran sebelumnya dikembalikan.',
                    _ => 'Waktu pembayaran sebelumnya sudah habis. Silakan buat pembayaran baru.',
                  },
                  kind: PaymentNoticeKind.error,
                ),
              if (_rejectionNote != null) PaymentNotice(_rejectionNote!, kind: PaymentNoticeKind.error),
              if (_actionError != null) PaymentNotice(_actionError!, kind: PaymentNoticeKind.error),
              _buildSummary(bill),
              if (downPayment != null) ...[
                const PaymentSectionTitle('Bayar berapa sekarang?'),
                PaymentChoiceTile(
                  key: const ValueKey('payment_plan_full'),
                  selected: !_payDownPayment,
                  title: 'Bayar Lunas',
                  subtitle: formatRupiah(bill.remainingAmount!),
                  onTap: () => setState(() => _payDownPayment = false),
                ),
                PaymentChoiceTile(
                  key: const ValueKey('payment_plan_dp'),
                  selected: _payDownPayment,
                  title: 'Bayar DP Dulu',
                  subtitle: '${formatRupiah(downPayment)}, sisanya ${formatRupiah(bill.remainingAmount! - downPayment)}',
                  onTap: () => setState(() => _payDownPayment = true),
                ),
                const SizedBox(height: 6),
              ],
              const PaymentSectionTitle('Metode pembayaran'),
              if (!_options.hasAnyMethod)
                const PaymentNotice(
                  'Metode pembayaran belum tersedia. Admin akan menghubungi Anda untuk proses pembayaran.',
                ),
              if (_options.onlineAvailable)
                PaymentChoiceTile(
                  key: const ValueKey('payment_method_online'),
                  selected: _method == _Method.online,
                  icon: Icons.bolt_rounded,
                  title: 'Bayar Online',
                  subtitle: 'Virtual account, QRIS, e-wallet, atau kartu. Terkonfirmasi otomatis.',
                  onTap: () => setState(() => _method = _Method.online),
                ),
              if (_options.manualAvailable)
                PaymentChoiceTile(
                  key: const ValueKey('payment_method_manual'),
                  selected: _method == _Method.manual,
                  icon: Icons.account_balance_rounded,
                  title: 'Transfer Manual',
                  subtitle: 'Transfer ke rekening resmi lalu unggah bukti. Diperiksa admin.',
                  onTap: () => setState(() => _method = _Method.manual),
                ),
            ],
          ),
        ),
        if (_options.hasAnyMethod) _buildPayBar(),
      ],
    );
  }

  Widget _buildPayBar() {
    final online = _method == _Method.online && _options.onlineAvailable;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: PaymentColors.border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PaymentRow('Dibayar sekarang', formatRupiah(_selectedAmount), strong: true),
          const SizedBox(height: 8),
          PaymentPrimaryButton(
            label: online ? 'Bayar Sekarang' : 'Lanjut Transfer Manual',
            busy: _starting,
            onPressed: online ? _payOnline : _openManualTransfer,
          ),
        ],
      ),
    );
  }

  Widget _buildPending(BookingBill bill, OnlineTransaction transaction) {
    final expiresAt = transaction.expiresAt;
    final hasCodes = transaction.payCodes.isNotEmpty;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      children: [
        PaymentCard(
          color: PaymentColors.goldSoft,
          borderColor: const Color(0xFFE8B972),
          child: Column(
            children: [
              Text(
                'Selesaikan pembayaran dalam',
                style: GoogleFonts.poppins(fontSize: 12.5, color: const Color(0xFF4A3B22)),
              ),
              if (expiresAt != null) ...[
                const SizedBox(height: 2),
                PaymentCountdown(expiresAt: expiresAt, onFinished: _checkStatus),
                Text(
                  'Batas akhir ${formatDateTime(expiresAt)}',
                  style: GoogleFonts.poppins(fontSize: 11.5, color: const Color(0xFF4A3B22)),
                ),
              ],
            ],
          ),
        ),
        PaymentCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (transaction.methodLabel != null) PaymentRow('Metode', transaction.methodLabel!),
              for (final code in transaction.payCodes) PaymentCopyRow(label: code.label, value: code.value),
              PaymentCopyRow(
                label: 'Jumlah yang harus dibayar',
                value: transaction.amount.round().toString(),
                display: formatRupiah(transaction.amount),
              ),
              const Divider(height: 18, color: PaymentColors.border),
              PaymentRow('Pesanan', bill.code),
              PaymentRow('Paket', bill.packageName),
              PaymentRow('Untuk', transaction.purpose == 'dp' ? 'DP' : (bill.hasPaidSomething ? 'Pelunasan' : 'Pembayaran lunas')),
            ],
          ),
        ),
        PaymentNotice(
          hasCodes
              ? 'Bayar tepat sesuai jumlah di atas. Status di halaman ini berubah otomatis setelah pembayaran diterima.'
              : 'Pilih bank, QRIS, e-wallet, atau kartu di halaman pembayaran. '
                  'Setelah selesai, kembali ke sini dan status akan berubah otomatis.',
        ),
        PaymentPrimaryButton(
          label: hasCodes ? 'Lihat Cara Bayar' : 'Lanjutkan Pembayaran',
          onPressed: () => _openPaymentWindow(transaction),
        ),
        const SizedBox(height: 10),
        PaymentSecondaryButton(
          label: 'Cek Status Pembayaran',
          busy: _manualCheck,
          onPressed: () => _checkStatus(manual: true),
        ),
        const SizedBox(height: 4),
        Center(
          child: TextButton(
            onPressed: () => setState(() => _changingChoice = true),
            style: TextButton.styleFrom(foregroundColor: PaymentColors.goldDark),
            child: Text(
              'Ganti nominal atau metode',
              style: GoogleFonts.poppins(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );
  }
}
