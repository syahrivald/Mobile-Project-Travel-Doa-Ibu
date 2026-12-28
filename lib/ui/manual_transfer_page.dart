import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../core/api_client.dart';
import '../core/rupiah.dart';
import '../models/payment_models.dart';
import '../services/travel_api.dart';
import 'widgets/payment_widgets.dart';

/// Berkas bukti transfer yang dipilih pengguna.
class ProofFile {
  const ProofFile({required this.path, required this.name, required this.sizeBytes});

  final String path;
  final String name;
  final int sizeBytes;
}

/// Transfer manual ke rekening resmi/QRIS admin lalu unggah bukti.
/// Mengembalikan `true` bila bukti sudah diterima server.
class ManualTransferPage extends StatefulWidget {
  const ManualTransferPage({
    super.key,
    required this.api,
    required this.bill,
    required this.options,
    required this.amount,
    this.openTransaction,
    this.pickProof,
  });

  final TravelApi api;
  final BookingBill bill;
  final PaymentOptions options;
  final double amount;

  /// Transaksi online yang masih terbuka: pengguna diingatkan agar tidak membayar dua kali.
  final OnlineTransaction? openTransaction;

  /// Dapat diganti pada test.
  final Future<ProofFile?> Function()? pickProof;

  /// Batas ukuran bukti di backend.
  static const int maxProofBytes = 10 * 1024 * 1024;

  @override
  State<ManualTransferPage> createState() => _ManualTransferPageState();
}

class _ManualTransferPageState extends State<ManualTransferPage> {
  static const int _qrisChoice = -1;

  late final TextEditingController _amountController =
      TextEditingController(text: widget.amount.round().toString());
  final _senderController = TextEditingController();

  /// Indeks rekening (bukan nama bank: dua rekening bisa memakai bank yang sama),
  /// atau [_qrisChoice].
  late int _destination = widget.options.accounts.isEmpty ? _qrisChoice : 0;
  DateTime _transferredAt = DateTime.now();
  ProofFile? _proof;
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _amountController.dispose();
    _senderController.dispose();
    super.dispose();
  }

  static Future<ProofFile?> _defaultPicker() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'pdf'],
    );
    final file = result?.files.firstOrNull;
    if (file == null || file.path == null) return null;
    return ProofFile(path: file.path!, name: file.name, sizeBytes: file.size);
  }

  Future<void> _pickProof() async {
    try {
      final proof = await (widget.pickProof ?? _defaultPicker)();
      if (proof == null || !mounted) return;
      final extension = proof.name.split('.').last.toLowerCase();
      setState(() {
        if (!const ['jpg', 'jpeg', 'png', 'pdf'].contains(extension)) {
          _error = 'Bukti transfer harus berupa JPG, PNG, atau PDF.';
        } else if (proof.sizeBytes > ManualTransferPage.maxProofBytes) {
          _error = 'Ukuran bukti transfer maksimal 10 MB. Pilih berkas yang lebih kecil.';
        } else {
          _proof = proof;
          _error = null;
        }
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Berkas tidak dapat dibuka. Pilih berkas lain.');
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _transferredAt,
      firstDate: now.subtract(const Duration(days: 60)),
      lastDate: now,
    );
    if (picked != null && mounted) setState(() => _transferredAt = picked);
  }

  Future<void> _submit() async {
    final amount = int.tryParse(_amountController.text.replaceAll(RegExp(r'\D'), '')) ?? 0;
    final proof = _proof;
    if (amount < 1000) {
      setState(() => _error = 'Isi jumlah yang Anda transfer.');
      return;
    }
    if (proof == null) {
      setState(() => _error = 'Pilih foto atau PDF bukti transfer.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final useQris = _destination == _qrisChoice;
      final result = await widget.api.submitManualPayment(
        bookingId: widget.bill.bookingId,
        method: useQris ? 'qris' : 'bank_transfer',
        filePath: proof.path,
        filename: proof.name,
        amount: amount,
        transferredAt: _transferredAt,
        bankName: useQris ? null : widget.options.accounts[_destination].bank,
        senderName: _senderController.text.trim(),
      );
      if (!mounted) return;
      final message = result['message']?.toString();
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(content: Text(message ?? 'Bukti transfer terkirim dan menunggu verifikasi admin.')),
        );
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = _messageOf(error);
      });
    }
  }

  String _messageOf(Object error) {
    if (error is! ApiException) return 'Bukti transfer gagal dikirim. Coba lagi.';
    if (error.statusCode == 429) return 'Terlalu banyak percobaan. Tunggu beberapa menit lalu coba lagi.';
    for (final messages in error.errors.values) {
      if (messages.isNotEmpty) return messages.first;
    }
    return error.message;
  }

  @override
  Widget build(BuildContext context) {
    final options = widget.options;
    return PopScope(
      canPop: !_sending,
      child: Scaffold(
        backgroundColor: PaymentColors.background,
        appBar: buildPaymentAppBar('Transfer Manual'),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                children: [
                  if (widget.openTransaction != null)
                    const PaymentNotice(
                      'Anda masih punya tagihan pembayaran online yang terbuka. Bayar lewat salah satu saja agar tidak terbayar dua kali.',
                      kind: PaymentNoticeKind.warning,
                    ),
                  const PaymentSectionTitle('1. Transfer sesuai jumlah'),
                  PaymentCard(
                    child: PaymentCopyRow(
                      label: 'Jumlah transfer',
                      value: widget.amount.round().toString(),
                      display: formatRupiah(widget.amount),
                      note: 'Pesanan ${widget.bill.code}',
                    ),
                  ),
                  const PaymentSectionTitle('2. Pilih tujuan transfer'),
                  for (var i = 0; i < options.accounts.length; i++) _buildAccount(i, options.accounts[i]),
                  if (options.qrisImageUrl != null) _buildQris(options.qrisImageUrl!),
                  if (options.instructions != null) PaymentNotice(options.instructions!),
                  const PaymentSectionTitle('3. Kirim bukti transfer'),
                  PaymentCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: _amountController,
                          enabled: !_sending,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(12),
                          ],
                          decoration: const InputDecoration(labelText: 'Jumlah yang ditransfer', prefixText: 'Rp '),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _senderController,
                          enabled: !_sending,
                          textCapitalization: TextCapitalization.words,
                          inputFormatters: [LengthLimitingTextInputFormatter(100)],
                          decoration: const InputDecoration(labelText: 'Nama pengirim (opsional)'),
                        ),
                        const SizedBox(height: 12),
                        InkWell(
                          onTap: _sending ? null : _pickDate,
                          child: PaymentRow('Tanggal transfer', formatDate(_transferredAt)),
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: _sending ? null : _pickProof,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: PaymentColors.ink,
                            side: const BorderSide(color: PaymentColors.gold),
                            padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 12),
                          ),
                          icon: Icon(_proof == null ? Icons.upload_file_rounded : Icons.check_circle_rounded, size: 19),
                          label: Text(
                            _proof?.name ?? 'Pilih bukti transfer (JPG, PNG, PDF)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.poppins(fontSize: 12.5, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_error != null) PaymentNotice(_error!, kind: PaymentNoticeKind.error),
                  PaymentPrimaryButton(label: 'Kirim Bukti Transfer', busy: _sending, onPressed: _submit),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAccount(int index, PaymentAccount account) {
    final selected = _destination == index;
    return Column(
      children: [
        PaymentChoiceTile(
          key: ValueKey('manual_account_$index'),
          selected: selected,
          icon: Icons.account_balance_rounded,
          title: account.bank.isEmpty ? 'Rekening resmi' : account.bank,
          subtitle: 'a.n. ${account.holder}',
          onTap: _sending ? null : () => setState(() => _destination = index),
        ),
        if (selected)
          PaymentCard(child: PaymentCopyRow(label: 'Nomor rekening', value: account.number)),
      ],
    );
  }

  Widget _buildQris(String imageUrl) {
    final selected = _destination == _qrisChoice;
    return Column(
      children: [
        PaymentChoiceTile(
          key: const ValueKey('manual_qris'),
          selected: selected,
          icon: Icons.qr_code_2_rounded,
          title: 'QRIS',
          subtitle: 'Pindai dengan aplikasi bank atau e-wallet',
          onTap: _sending ? null : () => setState(() => _destination = _qrisChoice),
        ),
        if (selected)
          PaymentCard(
            child: Image.network(
              imageUrl,
              height: 260,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => Text(
                'Gambar QRIS tidak dapat ditampilkan. Periksa koneksi atau pilih rekening bank.',
                textAlign: TextAlign.center,
                style: GoogleFonts.poppins(fontSize: 12, color: PaymentColors.muted),
              ),
            ),
          ),
      ],
    );
  }
}
