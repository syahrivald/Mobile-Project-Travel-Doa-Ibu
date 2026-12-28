import '../core/rupiah.dart';
import 'models.dart';

/// Model data untuk pesanan tiket jemaah.
/// Selaras dengan skema database backend Laravel: status 'new', 'booked', 'completed', 'cancelled'.
class TicketOrder {
  TicketOrder({
    required this.id,
    required this.route,
    required this.packageName,
    required this.status,
    required this.airline,
    this.airlines = const [],
    required this.flightNumber,
    required this.departureSchedule,
    required this.flightRoute,
    required this.departureAirport,
    required this.arrivalAirport,
    required this.arrivalSchedule,
    required this.flightDuration,
    required this.passengerName,
    this.passengerType = 'Dewasa',
    this.cabinBaggage = '',
    this.checkedBaggage = '',
    this.seatInfo = '',
    required this.imageUrl,
    this.hotels = const [],
    this.hotelsConfirmed,
    this.airlinesConfirmed,
    this.accommodationUpdatedAt,
    this.backendBookingId,
    this.canCancel = true,
    this.backendStatusLabel,
    this.statusGroup,
    this.paymentStatus,
    this.paymentStatusLabel,
    this.amountDue,
    this.paidAmount,
    this.participantCount,
    this.roomTypeValue,
    this.returnDate,
    this.paymentMethodName,
    this.whatsappGroupUrlValue,
    this.tourLeaderNameValue,
    this.tourLeaderPhone,
    this.serverTicketNumber,
    this.seatNumberValue,
    this.transitInfoValue,
    this.baggageAllowanceValue,
    this.totalPrice,
    this.hasOpenPayment = false,
    this.qrToken,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  final String id;
  final String route;
  final String packageName;

  /// Status mengikuti backend:
  /// - 'new' -> Menunggu Pembayaran
  /// - 'booked' / 'confirmed' -> Dikonfirmasi
  /// - 'completed' -> Selesai
  /// - 'cancelled' -> Dibatalkan
  final String status;

  final String airline;
  final List<String> airlines;
  final String flightNumber;
  final String departureSchedule;
  final String flightRoute;
  final String departureAirport;
  final String arrivalAirport;
  final String arrivalSchedule;
  final String flightDuration;

  final String passengerName;
  final String passengerType;
  final String cabinBaggage;
  final String checkedBaggage;
  final String seatInfo;
  final String imageUrl;
  final List<OutlineItem> hotels;
  final bool? hotelsConfirmed;
  final bool? airlinesConfirmed;
  final String? accommodationUpdatedAt;
  final int? backendBookingId;
  final bool canCancel;
  final String? backendStatusLabel;
  final String? statusGroup;
  final String? paymentStatus;
  final String? paymentStatusLabel;
  final double? amountDue;
  final double? paidAmount;
  final int? participantCount;
  final String? roomTypeValue;
  final String? returnDate;
  final String? paymentMethodName;
  final String? whatsappGroupUrlValue;
  final String? tourLeaderNameValue;
  final String? tourLeaderPhone;
  final String? serverTicketNumber;

  /// Detail e-tiket yang diisi admin; null = belum diisi.
  final String? seatNumberValue;
  final String? transitInfoValue;
  final String? baggageAllowanceValue;
  final double? totalPrice;

  /// Ada transaksi online yang belum selesai dibayar.
  final bool hasOpenPayment;
  final String? qrToken;
  final DateTime createdAt;

  /// Status bayar dari server diutamakan; status pesanan 'new' bukan berarti belum
  /// dibayar (pesanan lunas pun menunggu konfirmasi admin).
  bool get isPendingPayment => paymentStatus != null
      ? paymentStatus == 'unpaid' || paymentStatus == 'waiting_verification'
      : status == 'new' || status == 'pending';
  bool get isConfirmed => status == 'booked' || status == 'confirmed' || status == 'paid';
  bool get isCompleted => status == 'completed';
  bool get isCancelled => status == 'cancelled';

  /// Masih ada tagihan yang bisa dibuka di halaman pembayaran.
  bool get canPay =>
      backendBookingId != null &&
      !isCancelled &&
      statusGroup != 'cancelled' &&
      statusGroup != 'completed' &&
      paymentStatus != null &&
      paymentStatus != 'paid';

  String get paymentActionLabel => switch (paymentStatus) {
        'waiting_verification' => 'Lihat Status Pembayaran',
        _ when hasOpenPayment => 'Lanjutkan Pembayaran',
        'partially_paid' => 'Bayar Pelunasan',
        _ => 'Bayar Sekarang',
      };

  String get statusLabel {
    if (backendStatusLabel != null && backendStatusLabel!.isNotEmpty) {
      return backendStatusLabel!;
    }
    if (status == 'paid' || status == 'confirmed') return 'Sudah Dibayar';
    if (status == 'booked') return 'Dikonfirmasi';
    if (isPendingPayment) return 'Menunggu Pembayaran';
    if (isCompleted) return 'Selesai';
    if (isCancelled) return 'Dibatalkan';
    return status;
  }

  /// Helper untuk tampilan E-Tiket & Detail Order presisi sesuai Figma
  String get bookingCode => id.startsWith('TDI-') ? id : 'TDI-$id';
  String get ticketNumber => serverTicketNumber ?? '';

  /// Bandara hanya diketahui bila rutenya memuat kode, mis. "Jakarta (CGK) → Jeddah
  /// (JED)". Backend tidak mengirim bandara, jadi tidak pernah ditebak dari nama paket.
  List<(String, String)> get _airports => RegExp(r'([^→(]+)\(([A-Z]{3,4})\)')
      .allMatches(flightRoute)
      .map((match) => (match[1]!.trim(), match[2]!))
      .toList();

  bool get hasAirports => _airports.length >= 2;
  String get originCity => hasAirports ? _airports.first.$1 : '';
  String get originCode => hasAirports ? _airports.first.$2 : '';
  String get destinationCity => hasAirports ? _airports.last.$1 : '';
  String get destinationCode => hasAirports ? _airports.last.$2 : '';

  static String _orUnavailable(String? value) =>
      value == null || value.trim().isEmpty ? 'Belum tersedia' : value.trim();

  String get transitInfo => transitInfoValue?.trim() ?? '';
  String get flightCodePair => _orUnavailable(flightNumber == '-' ? null : flightNumber);
  String get seatNumber => _orUnavailable(seatNumberValue);
  String get baggageWeight => _orUnavailable(baggageAllowanceValue);

  String get whatsappGroupUrl => whatsappGroupUrlValue ?? '';
  String get tourLeaderName => tourLeaderNameValue ?? 'Belum tersedia';
  String get tourLeaderRole => 'Tour Leader';
  String get paymentMethod => paymentMethodName ?? 'Belum tersedia';
  String get totalPaidFormatted => paidAmount == null
      ? 'Belum tersedia'
      : formatRupiah(paidAmount!);
  String get roomType => roomTypeValue ?? 'Belum tersedia';
  String get returnDateFormatted => formatTanggal(returnDate) ?? 'Belum tersedia';

  TicketOrder copyWith({
    String? id,
    String? route,
    String? packageName,
    String? status,
    String? airline,
    List<String>? airlines,
    String? flightNumber,
    String? departureSchedule,
    String? flightRoute,
    String? departureAirport,
    String? arrivalAirport,
    String? arrivalSchedule,
    String? flightDuration,
    String? passengerName,
    String? passengerType,
    String? cabinBaggage,
    String? checkedBaggage,
    String? seatInfo,
    String? imageUrl,
    List<OutlineItem>? hotels,
    bool? hotelsConfirmed,
    bool? airlinesConfirmed,
    String? accommodationUpdatedAt,
    int? backendBookingId,
    bool? canCancel,
    String? backendStatusLabel,
    String? statusGroup,
    String? paymentStatus,
    String? paymentStatusLabel,
    double? amountDue,
    double? paidAmount,
    int? participantCount,
    String? roomTypeValue,
    String? returnDate,
    String? paymentMethodName,
    String? whatsappGroupUrlValue,
    String? tourLeaderNameValue,
    String? tourLeaderPhone,
    String? serverTicketNumber,
    String? seatNumberValue,
    String? transitInfoValue,
    String? baggageAllowanceValue,
    double? totalPrice,
    bool? hasOpenPayment,
    String? qrToken,
    DateTime? createdAt,
  }) {
    return TicketOrder(
      id: id ?? this.id,
      route: route ?? this.route,
      packageName: packageName ?? this.packageName,
      status: status ?? this.status,
      airline: airline ?? this.airline,
      airlines: airlines ?? this.airlines,
      flightNumber: flightNumber ?? this.flightNumber,
      departureSchedule: departureSchedule ?? this.departureSchedule,
      flightRoute: flightRoute ?? this.flightRoute,
      departureAirport: departureAirport ?? this.departureAirport,
      arrivalAirport: arrivalAirport ?? this.arrivalAirport,
      arrivalSchedule: arrivalSchedule ?? this.arrivalSchedule,
      flightDuration: flightDuration ?? this.flightDuration,
      passengerName: passengerName ?? this.passengerName,
      passengerType: passengerType ?? this.passengerType,
      cabinBaggage: cabinBaggage ?? this.cabinBaggage,
      checkedBaggage: checkedBaggage ?? this.checkedBaggage,
      seatInfo: seatInfo ?? this.seatInfo,
      imageUrl: imageUrl ?? this.imageUrl,
      hotels: hotels ?? this.hotels,
      hotelsConfirmed: hotelsConfirmed ?? this.hotelsConfirmed,
      airlinesConfirmed: airlinesConfirmed ?? this.airlinesConfirmed,
      accommodationUpdatedAt: accommodationUpdatedAt ?? this.accommodationUpdatedAt,
      backendBookingId: backendBookingId ?? this.backendBookingId,
      canCancel: canCancel ?? this.canCancel,
      backendStatusLabel: backendStatusLabel ?? this.backendStatusLabel,
      statusGroup: statusGroup ?? this.statusGroup,
      paymentStatus: paymentStatus ?? this.paymentStatus,
      paymentStatusLabel: paymentStatusLabel ?? this.paymentStatusLabel,
      amountDue: amountDue ?? this.amountDue,
      paidAmount: paidAmount ?? this.paidAmount,
      participantCount: participantCount ?? this.participantCount,
      roomTypeValue: roomTypeValue ?? this.roomTypeValue,
      returnDate: returnDate ?? this.returnDate,
      paymentMethodName: paymentMethodName ?? this.paymentMethodName,
      whatsappGroupUrlValue:
          whatsappGroupUrlValue ?? this.whatsappGroupUrlValue,
      tourLeaderNameValue: tourLeaderNameValue ?? this.tourLeaderNameValue,
      tourLeaderPhone: tourLeaderPhone ?? this.tourLeaderPhone,
      serverTicketNumber: serverTicketNumber ?? this.serverTicketNumber,
      seatNumberValue: seatNumberValue ?? this.seatNumberValue,
      transitInfoValue: transitInfoValue ?? this.transitInfoValue,
      baggageAllowanceValue: baggageAllowanceValue ?? this.baggageAllowanceValue,
      totalPrice: totalPrice ?? this.totalPrice,
      hasOpenPayment: hasOpenPayment ?? this.hasOpenPayment,
      qrToken: qrToken ?? this.qrToken,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'route': route,
        'package_name': packageName,
        'status': status,
        'airline': airline,
        if (airlines.isNotEmpty) 'airlines': airlines,
        'flight_number': flightNumber,
        'departure_schedule': departureSchedule,
        'flight_route': flightRoute,
        'departure_airport': departureAirport,
        'arrival_airport': arrivalAirport,
        'arrival_schedule': arrivalSchedule,
        'flight_duration': flightDuration,
        'passenger_name': passengerName,
        'passenger_type': passengerType,
        'cabin_baggage': cabinBaggage,
        'checked_baggage': checkedBaggage,
        'seat_info': seatInfo,
        'image_url': imageUrl,
        if (hotels.isNotEmpty) 'hotels': hotels.map((h) => h.toJson()).toList(),
        if (hotelsConfirmed != null) 'hotels_confirmed': hotelsConfirmed,
        if (airlinesConfirmed != null) 'airlines_confirmed': airlinesConfirmed,
        if (accommodationUpdatedAt != null) 'accommodation_updated_at': accommodationUpdatedAt,
    if (backendBookingId != null) 'backend_booking_id': backendBookingId,
    'can_cancel': canCancel,
    if (backendStatusLabel != null) 'backend_status_label': backendStatusLabel,
    if (statusGroup != null) 'status_group': statusGroup,
    if (paymentStatus != null) 'payment_status': paymentStatus,
    if (paymentStatusLabel != null) 'payment_status_label': paymentStatusLabel,
    if (amountDue != null) 'amount_due': amountDue,
    if (paidAmount != null) 'paid_amount': paidAmount,
    if (participantCount != null) 'participant_count': participantCount,
    if (roomTypeValue != null) 'room_type_value': roomTypeValue,
    if (returnDate != null) 'return_date': returnDate,
    if (paymentMethodName != null) 'payment_method_name': paymentMethodName,
    if (whatsappGroupUrlValue != null)
      'whatsapp_group_url': whatsappGroupUrlValue,
    if (tourLeaderNameValue != null) 'tour_leader_name': tourLeaderNameValue,
    if (tourLeaderPhone != null) 'tour_leader_phone': tourLeaderPhone,
    if (serverTicketNumber != null) 'server_ticket_number': serverTicketNumber,
    if (seatNumberValue != null) 'seat_number': seatNumberValue,
    if (transitInfoValue != null) 'transit_info': transitInfoValue,
    if (baggageAllowanceValue != null) 'baggage_allowance': baggageAllowanceValue,
    if (totalPrice != null) 'total_price': totalPrice,
    if (qrToken != null) 'qr_token': qrToken,
        'created_at': createdAt.toIso8601String(),
      };

  factory TicketOrder.fromJson(Map<String, dynamic> json) {
    final rawAirlines = (json['airlines'] as List?)?.map((e) => '$e').toList() ?? const <String>[];
    final singleAirline = json['airline'] as String?;
    final resolvedAirline = singleAirline ?? (rawAirlines.isNotEmpty ? rawAirlines.first : 'Belum tersedia');
    final List<String> effectiveAirlines = rawAirlines.isNotEmpty
        ? rawAirlines
        : (singleAirline != null && singleAirline.isNotEmpty ? [singleAirline] : const <String>[]);

    return TicketOrder(
      id: json['id'] as String,
      route: json['route'] as String? ?? '-',
      packageName: json['package_name'] as String? ?? 'Paket perjalanan',
      status: json['status'] as String? ?? 'new',
      airline: resolvedAirline,
      airlines: effectiveAirlines,
      flightNumber: json['flight_number'] as String? ?? '',
      departureSchedule: json['departure_schedule'] as String? ?? '',
      flightRoute: json['flight_route'] as String? ?? '',
      departureAirport: json['departure_airport'] as String? ?? '',
      arrivalAirport: json['arrival_airport'] as String? ?? '',
      arrivalSchedule: json['arrival_schedule'] as String? ?? '',
      flightDuration: json['flight_duration'] as String? ?? '-',
      passengerName: json['passenger_name'] as String? ?? 'Jemaah',
      passengerType: json['passenger_type'] as String? ?? 'Dewasa',
      cabinBaggage: json['cabin_baggage'] as String? ?? '',
      checkedBaggage: json['checked_baggage'] as String? ?? '',
      seatInfo: json['seat_info'] as String? ?? '',
      imageUrl: json['image_url'] as String? ?? '',
      hotels: (json['hotels'] as List?)
              ?.whereType<Map<String, dynamic>>()
              .map(OutlineItem.fromJson)
              .toList() ??
          const [],
      hotelsConfirmed: json['hotels_confirmed'] as bool?,
      airlinesConfirmed: json['airlines_confirmed'] as bool?,
      accommodationUpdatedAt: json['accommodation_updated_at'] as String?,
      backendBookingId: (json['backend_booking_id'] as num?)?.toInt(),
      canCancel: json['can_cancel'] as bool? ?? true,
      backendStatusLabel: json['backend_status_label'] as String?,
      statusGroup: json['status_group'] as String?,
      paymentStatus: json['payment_status'] as String?,
      paymentStatusLabel: json['payment_status_label'] as String?,
      amountDue: (json['amount_due'] as num?)?.toDouble(),
      paidAmount: (json['paid_amount'] as num?)?.toDouble(),
      participantCount: (json['participant_count'] as num?)?.toInt(),
      roomTypeValue: json['room_type_value'] as String?,
      returnDate: json['return_date'] as String?,
      paymentMethodName: json['payment_method_name'] as String?,
      whatsappGroupUrlValue: json['whatsapp_group_url'] as String?,
      tourLeaderNameValue: json['tour_leader_name'] as String?,
      tourLeaderPhone: json['tour_leader_phone'] as String?,
      serverTicketNumber: json['server_ticket_number'] as String?,
      seatNumberValue: json['seat_number'] as String?,
      transitInfoValue: json['transit_info'] as String?,
      baggageAllowanceValue: json['baggage_allowance'] as String?,
      totalPrice: (json['total_price'] as num?)?.toDouble(),
      qrToken: json['qr_token'] as String?,
      createdAt: json['created_at'] != null ? DateTime.tryParse(json['created_at'] as String) : null,
    );
  }
}
