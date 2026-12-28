import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';

/// Tiruan backend untuk alur pembayaran: menyimpan pesanan & transaksi seperti
/// server asli, sehingga test memeriksa alur, bukan sekadar tampilan.
class FakePaymentServer {
  FakePaymentServer({
    this.participants = 2,
    this.totalPrice = 60000000,
    this.downPaymentPerPerson = 5000000,
    this.online = true,
    this.manual = true,
    this.preferredPlan = 'full',
  });

  int participants;
  double? totalPrice;
  double? downPaymentPerPerson;
  bool online;
  bool manual;
  String preferredPlan;

  double paid = 0;
  String bookingStatus = 'new';
  bool waitingVerification = false;
  String? rejectionNote;
  Map<String, dynamic>? transaction;
  DateTime expiresAt = DateTime.now().add(const Duration(hours: 24));

  /// Bila diisi, balasan untuk pembuatan transaksi online.
  http.Response? startFailure;
  bool bookingDetailDown = false;

  final List<String> calls = [];
  final List<Map<String, dynamic>> bookingsSent = [];
  final List<String> purposes = [];
  http.BaseRequest? upload;
  String uploadBody = '';

  int countOf(String call) => calls.where((c) => c == call).length;

  /// Midtrans memberi tahu server bahwa transaksi berubah status.
  void settle([String status = 'paid']) {
    transaction = {...transaction!, 'status': status, 'redirect_url': null, 'paid_at': '2026-12-28T10:00:00+07:00'};
    if (status == 'paid') paid += (transaction!['amount'] as num).toDouble();
  }

  Map<String, dynamic> get booking {
    final remaining = totalPrice == null ? null : totalPrice! - paid;
    final status = totalPrice != null && remaining! <= 0
        ? 'paid'
        : waitingVerification
            ? 'waiting_verification'
            : paid > 0
                ? 'partially_paid'
                : 'unpaid';
    return {
      'id': 7,
      'booking_code': 'TDI-000007',
      'status': bookingStatus,
      'status_group': bookingStatus == 'cancelled' ? 'cancelled' : 'active',
      'status_label': 'Menunggu konfirmasi admin',
      'can_cancel': paid == 0,
      'package_name': 'Umrah Desember',
      'customer_name': 'Zara Anselma',
      'participants': participants,
      'payment_type': preferredPlan,
      'billing': {
        'price_per_person': totalPrice == null ? null : totalPrice! / participants,
        'total_price': totalPrice,
        'paid_amount': paid,
        'remaining_amount': remaining,
        'payment_status': status,
        'open_online_payment': transaction?['status'] == 'pending' ? transaction : null,
      },
    };
  }

  static http.Response _json(Object body, [int status = 200]) =>
      http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

  Future<http.Response> _handle(http.Request request) async {
    final path = request.url.path.replaceFirst('/api/v1', '');
    calls.add('${request.method} $path');
    switch ('${request.method} $path') {
      case 'GET /payment-info':
        return _json({
          'data': {
            'online_payment_available': online,
            'manual_payment_available': manual,
            'bank_accounts': [
              {'bank': 'BSI', 'account_number': '7001234567', 'account_holder': 'PT Doa Ibu'},
              {'bank': 'BSI', 'account_number': '7009999999', 'account_holder': 'PT Doa Ibu Cabang'},
            ],
            'qris': null,
            'down_payment': downPaymentPerPerson == null ? null : {'amount_per_person': downPaymentPerPerson},
          },
        });
      case 'GET /me/bookings':
        return _json({
          'data': [booking],
          'meta': {'current_page': 1, 'last_page': 1, 'total': 1},
        });
      case 'GET /me/bookings/7':
        return bookingDetailDown ? _json({'message': 'Server sibuk.'}, 503) : _json({'data': booking});
      case 'GET /me/bookings/7/payments':
        return _json({
          'data': [
            if (rejectionNote != null) {'status': 'rejected', 'admin_note': rejectionNote},
          ],
        });
      case 'POST /bookings':
        bookingsSent.add(jsonDecode(request.body) as Map<String, dynamic>);
        return _json({'message': 'Pemesanan diterima.', 'data': booking}, 201);
      case 'POST /me/bookings/7/online-payments':
        if (startFailure != null) return startFailure!;
        final purpose = (jsonDecode(request.body) as Map)['purpose'] as String;
        purposes.add(purpose);
        final amount = purpose == 'dp' ? downPaymentPerPerson! * participants : totalPrice! - paid;
        if (transaction?['status'] != 'pending' || transaction?['amount'] != amount) {
          transaction = {
            'order_id': 'TDI-7-${purposes.length}',
            'purpose': purpose,
            'amount': amount,
            'status': 'pending',
            'redirect_url': 'https://app.midtrans.com/snap/v4/redirection/${purposes.length}',
            'expires_at': expiresAt.toIso8601String(),
          };
        }
        return _json({'data': transaction}, 201);
      case 'POST /me/bookings/7/payments':
        waitingVerification = true;
        rejectionNote = null;
        return _json({'message': 'Bukti pembayaran terkirim.', 'data': {'id': 1}}, 201);
    }
    if (path.startsWith('/me/online-payments/')) return _json({'data': transaction});
    return _json({'data': []});
  }

  /// [signedIn] memberi token uji, seperti pengguna yang sudah masuk.
  TravelApi api({bool signedIn = true}) {
    final client = ApiClient(
      baseUrl: 'http://test/api/v1',
      httpClient: MockClient.streaming((request, body) async {
        final bytes = await body.toBytes();
        final http.Response response;
        if (request is http.MultipartRequest) {
          upload = request;
          uploadBody = latin1.decode(bytes);
          response = await _handle(http.Request(request.method, request.url));
        } else {
          response = await _handle(http.Request(request.method, request.url)..bodyBytes = bytes);
        }
        return http.StreamedResponse(
          Stream.value(response.bodyBytes),
          response.statusCode,
          headers: response.headers,
        );
      }),
    );
    if (signedIn) client.token = 'token-uji';
    return TravelApi(client);
  }
}
