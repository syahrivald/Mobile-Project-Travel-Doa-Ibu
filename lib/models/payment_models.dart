/// Data pembayaran dari backend. Semua nominal dihitung server; aplikasi hanya
/// menampilkannya.
library;

double? _toDouble(Object? value) =>
    value is num ? value.toDouble() : double.tryParse(value?.toString() ?? '');

String? _toText(Object? value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? null : text;
}

class PaymentAccount {
  const PaymentAccount({required this.bank, required this.number, required this.holder});

  final String bank;
  final String number;
  final String holder;
}

/// Metode pembayaran yang diaktifkan admin (`GET /payment-info`).
class PaymentOptions {
  const PaymentOptions({
    this.onlineAvailable = false,
    this.manualAvailable = false,
    this.accounts = const [],
    this.qrisImageUrl,
    this.downPaymentPerPerson,
    this.instructions,
  });

  factory PaymentOptions.fromJson(Map<String, dynamic> json) {
    final accounts = (json['bank_accounts'] as List?)
            ?.whereType<Map>()
            .map((item) => PaymentAccount(
                  bank: _toText(item['bank']) ?? '',
                  number: _toText(item['account_number']) ?? '',
                  holder: _toText(item['account_holder']) ?? '',
                ))
            .where((account) => account.number.isNotEmpty)
            .toList() ??
        const <PaymentAccount>[];
    final qris = json['qris'];
    final downPayment = json['down_payment'];
    final perPerson = downPayment is Map ? _toDouble(downPayment['amount_per_person']) : null;
    return PaymentOptions(
      onlineAvailable: json['online_payment_available'] == true,
      manualAvailable: json['manual_payment_available'] == true,
      accounts: accounts,
      qrisImageUrl: qris is Map ? _toText(qris['image_url']) : null,
      downPaymentPerPerson: perPerson != null && perPerson > 0 ? perPerson : null,
      instructions: _toText(json['instructions']),
    );
  }

  final bool onlineAvailable;
  final bool manualAvailable;
  final List<PaymentAccount> accounts;
  final String? qrisImageUrl;

  /// Nominal DP per orang yang diatur admin; null = DP tidak ditawarkan.
  final double? downPaymentPerPerson;
  final String? instructions;

  bool get hasAnyMethod => onlineAvailable || manualAvailable;
}

/// Nomor yang harus dibayar pembeli (VA, kode gerai), setelah metode dipilih.
class PayCode {
  const PayCode(this.label, this.value);

  final String label;
  final String value;
}

/// Satu transaksi Midtrans (`OnlinePaymentResource`).
class OnlineTransaction {
  const OnlineTransaction({
    required this.orderId,
    required this.amount,
    required this.status,
    this.purpose,
    this.statusLabel,
    this.methodLabel,
    this.redirectUrl,
    this.expiresAt,
    this.paidAt,
    this.payCodes = const [],
  });

  factory OnlineTransaction.fromJson(Map<String, dynamic> json) {
    final details = json['payment_details'];
    return OnlineTransaction(
      orderId: _toText(json['order_id']) ?? '',
      amount: _toDouble(json['amount']) ?? 0,
      status: _toText(json['status']) ?? 'pending',
      purpose: _toText(json['purpose']),
      statusLabel: _toText(json['status_label']),
      methodLabel: _toText(json['payment_type_label']),
      redirectUrl: _toText(json['redirect_url']),
      expiresAt: DateTime.tryParse(_toText(json['expires_at']) ?? ''),
      paidAt: DateTime.tryParse(_toText(json['paid_at']) ?? ''),
      payCodes: details is Map ? _codes(details) : const [],
    );
  }

  static List<PayCode> _codes(Map<dynamic, dynamic> details) {
    final codes = <PayCode>[];
    void add(String label, Object? raw) {
      final value = _toText(raw);
      if (value != null) codes.add(PayCode(label, value));
    }

    final accounts = details['va_numbers'];
    if (accounts is List) {
      for (final account in accounts.whereType<Map>()) {
        add('Virtual Account ${(_toText(account['bank']) ?? '').toUpperCase()}'.trim(), account['va_number']);
      }
    }
    add('Virtual Account PERMATA', details['permata_va_number']);
    add('Kode perusahaan Mandiri', details['biller_code']);
    add('Kode bayar Mandiri', details['bill_key']);
    final store = _toText(details['store']);
    add(
      store == null ? 'Kode pembayaran' : 'Kode pembayaran ${store[0].toUpperCase()}${store.substring(1)}',
      details['payment_code'],
    );
    return codes;
  }

  final String orderId;
  final double amount;

  /// pending | paid | expired | cancelled | failed | refunded
  final String status;
  final String? purpose;
  final String? statusLabel;
  final String? methodLabel;

  /// Halaman bayar Midtrans; null bila transaksi sudah tidak bisa dibayar.
  final String? redirectUrl;
  final DateTime? expiresAt;
  final DateTime? paidAt;
  final List<PayCode> payCodes;

  bool get isPaid => status == 'paid';
  bool get isPending => status == 'pending';
  bool get isOpen => isPending && redirectUrl != null;
}

/// Tagihan satu pesanan (`GET /me/bookings/{id}`).
class BookingBill {
  const BookingBill({
    required this.bookingId,
    required this.code,
    required this.packageName,
    required this.participants,
    required this.paidAmount,
    required this.paymentStatus,
    this.status = 'new',
    this.paymentStatusLabel,
    this.preferredPlan,
    this.pricePerPerson,
    this.totalPrice,
    this.remainingAmount,
    this.roomType,
    this.departureDate,
    this.openTransaction,
  });

  factory BookingBill.fromBooking(Map<String, dynamic> booking) {
    final billing = booking['billing'] is Map
        ? (booking['billing'] as Map).cast<String, dynamic>()
        : const <String, dynamic>{};
    final group = booking['departure_group'];
    final open = billing['open_online_payment'];
    final package = booking['package'];
    return BookingBill(
      bookingId: (booking['id'] as num?)?.toInt() ?? 0,
      code: _toText(booking['booking_code']) ?? '${booking['id'] ?? ''}',
      packageName: _toText(booking['package_name']) ??
          (package is Map ? _toText(package['name']) : null) ??
          'Paket perjalanan',
      participants: (booking['participants'] as num?)?.toInt() ?? 1,
      status: _toText(booking['status']) ?? 'new',
      preferredPlan: _toText(booking['payment_type']),
      pricePerPerson: _toDouble(billing['price_per_person']),
      totalPrice: _toDouble(billing['total_price']),
      paidAmount: _toDouble(billing['paid_amount']) ?? 0,
      remainingAmount: _toDouble(billing['remaining_amount']),
      paymentStatus: _toText(billing['payment_status']) ?? 'unpaid',
      paymentStatusLabel: _toText(billing['payment_status_label']),
      roomType: _toText(booking['room_type']),
      departureDate: (group is Map ? _toText(group['departure_date']) : null) ?? _toText(booking['preferred_date']),
      openTransaction: open is Map ? OnlineTransaction.fromJson(open.cast<String, dynamic>()) : null,
    );
  }

  final int bookingId;
  final String code;
  final String packageName;
  final int participants;
  final String status;

  /// Pilihan saat memesan: full | dp.
  final String? preferredPlan;
  final double? pricePerPerson;
  final double? totalPrice;
  final double paidAmount;
  final double? remainingAmount;

  /// unpaid | waiting_verification | partially_paid | paid
  final String paymentStatus;
  final String? paymentStatusLabel;
  final String? roomType;
  final String? departureDate;
  final OnlineTransaction? openTransaction;

  bool get isCancelled => status == 'cancelled';
  bool get isPaid => paymentStatus == 'paid';
  bool get isWaitingVerification => paymentStatus == 'waiting_verification';
  bool get hasPaidSomething => paidAmount > 0;

  /// Nominal DP pesanan ini; null bila DP tidak bisa dipilih.
  double? downPayment(PaymentOptions options) {
    final perPerson = options.downPaymentPerPerson;
    final remaining = remainingAmount;
    if (perPerson == null || remaining == null || hasPaidSomething) return null;
    final amount = perPerson * (participants < 1 ? 1 : participants);
    return amount < remaining ? amount : null;
  }
}
