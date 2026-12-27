import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/models/models.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/booking_form_page.dart';

/// BUG-039: server membalas 422 (NIK duplikat) atau 500 → aplikasi harus menampilkan
/// pesan yang jelas, bukan "Server tidak merespons" generik.
class _ErrorBookingClient extends ApiClient {
  _ErrorBookingClient(this.error) : super();

  final ApiException error;

  @override
  String? get token => 'test-token';

  @override
  Future<Map<String, dynamic>> post(String path,
      [Map<String, dynamic>? body,]) async {
    if (path == '/bookings') throw error;
    return {};
  }

  @override
  Future<Map<String, dynamic>> get(String path,
      {Map<String, dynamic>? query,}) async {
    if (path == '/me/bookings') {
      return {
        'data': <dynamic>[],
        'meta': {'current_page': 1, 'last_page': 1},
      };
    }
    return {};
  }
}

TravelPackage _testPackage() => TravelPackage(
      id: 1,
      name: 'Paket Umrah Plus Turki 15 Hari',
      slug: 'paket-umrah-plus-turki-15-hari',
      formattedPrice: 'Rp 35.000.000',
      duration: '15 Hari',
      departureDate: DateTime(2027, 1, 12),
      quota: 30,
      remainingQuota: 12,
      category: PackageCategory(id: 1, name: 'Paket Umrah', slug: 'umrah'),
      pricing: const {
        'quad': 35000000,
        'triple': 37500000,
        'double': 40500000,
      },
      departureGroups: [
        DepartureGroupItem(
          id: 101,
          name: 'Rombongan Syawal A',
          departureDate: DateTime(2027, 1, 12),
          remainingQuota: 12,
          isFull: false,
        ),
      ],
    );

Future<void> _pumpToConfirmStep(WidgetTester tester, TravelApi api) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(home: BookingFormPage(package: _testPackage(), api: api)),
  );
  await tester.pumpAndSettle();

  await tester.tap(find.text('Lanjut ke Data Diri'));
  await tester.pumpAndSettle();

  await tester.enterText(find.byType(TextField).at(0), 'Zara Anselma');
  await tester.enterText(find.byType(TextField).at(1), '3201010101010001');
  await tester.enterText(find.byType(TextField).at(2), 'C1234567');
  await tester.enterText(find.byType(TextField).at(3), '081234567890');
  await tester.enterText(find.byType(TextField).at(4), 'zara@example.com');
  await tester.tap(find.text('Lanjut ke Konfirmasi'));
  await tester.pumpAndSettle();

  await tester.ensureVisible(find.byKey(const Key('booking-terms-checkbox')));
  await tester.tap(find.byKey(const Key('booking-terms-checkbox')));
  await tester.pumpAndSettle();
}

Future<void> _submit(WidgetTester tester) async {
  await tester.ensureVisible(find.text('Kirim Permintaan'));
  await tester.tap(find.text('Kirim Permintaan'));
  await tester.pump();
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('422 NIK duplikat diteruskan apa adanya (pesan + errors per field)', () async {
    const message =
        'NIK sudah terdaftar pada akun jemaah lain. Periksa kembali NIK Anda atau hubungi admin travel.';
    final client = ApiClient(
      baseUrl: 'http://127.0.0.1:8012/api/v1',
      httpClient: MockClient((_) async => http.Response(
            '{"message":"$message","errors":{"nik":["$message"]}}',
            422,
            headers: {'content-type': 'application/json'},
          )),
    );
    final api = TravelApi(client);

    ApiException? caught;
    try {
      await api.submitBooking(BookingRequest(
        packageCategoryId: 1,
        packageId: 1,
        customerName: 'Zara Anselma',
        customerWhatsapp: '081234567890',
        customerEmail: 'zara@example.com',
        customerCity: 'Bandung',
        participants: 1,
      ));
    } on ApiException catch (e) {
      caught = e;
    }

    expect(caught, isNotNull);
    expect(caught!.statusCode, 422);
    expect(caught.message, message);
    expect(caught.errors['nik']?.first, message);
  });

  test('500 dengan pesan SQL mentah tidak ditampilkan ke pengguna', () async {
    final client = ApiClient(
      baseUrl: 'http://127.0.0.1:8012/api/v1',
      httpClient: MockClient((_) async => http.Response(
            '{"message":"SQLSTATE[23000]: Integrity constraint violation: 19 UNIQUE constraint failed: jemaah_profiles.nik"}',
            500,
            headers: {'content-type': 'application/json'},
          )),
    );
    final api = TravelApi(client);

    ApiException? caught;
    try {
      await api.submitBooking(BookingRequest(
        packageCategoryId: 1,
        packageId: 1,
        customerName: 'Zara Anselma',
        customerWhatsapp: '081234567890',
        customerEmail: 'zara@example.com',
        customerCity: 'Bandung',
        participants: 1,
      ));
    } on ApiException catch (e) {
      caught = e;
    }

    expect(caught, isNotNull);
    expect(caught!.statusCode, 500);
    expect(caught.message, 'Terjadi gangguan pada server (500). Coba lagi beberapa saat.');
    expect(caught.message.contains('SQLSTATE'), isFalse);
    expect(caught.message.contains('Server tidak merespons'), isFalse);
  });

  test('500 berbadan HTML (bukan JSON) tetap pesan gangguan server', () async {
    final client = ApiClient(
      baseUrl: 'http://127.0.0.1:8012/api/v1',
      httpClient: MockClient(
        (_) async => http.Response('<html><body>500 Server Error</body></html>', 500),
      ),
    );
    final api = TravelApi(client);

    ApiException? caught;
    try {
      await api.submitBooking(BookingRequest(
        packageCategoryId: 1,
        packageId: 1,
        customerName: 'Zara Anselma',
        customerWhatsapp: '081234567890',
        customerEmail: 'zara@example.com',
        customerCity: 'Bandung',
        participants: 1,
      ));
    } on ApiException catch (e) {
      caught = e;
    }

    expect(caught?.statusCode, 500);
    expect(caught?.message, 'Terjadi gangguan pada server (500). Coba lagi beberapa saat.');
  });

  testWidgets('form booking menampilkan pesan NIK duplikat dari server (422)',
      (tester) async {
    const message =
        'NIK sudah terdaftar pada akun jemaah lain. Periksa kembali NIK Anda atau hubungi admin travel.';
    final api = TravelApi(_ErrorBookingClient(ApiException(
      message,
      statusCode: 422,
      errors: {
        'nik': [message],
      },
    )));
    await _pumpToConfirmStep(tester, api);
    await _submit(tester);

    expect(find.text(message), findsWidgets);
    expect(find.textContaining('Server tidak merespons'), findsNothing);
    expect(find.text('Pemesanan Berhasil!'), findsNothing);
  });

  testWidgets('form booking menampilkan pesan gangguan server saat 500, bukan timeout generik',
      (tester) async {
    const message = 'Terjadi gangguan pada server (500). Coba lagi beberapa saat.';
    final api = TravelApi(_ErrorBookingClient(ApiException(
      message,
      statusCode: 500,
    )));
    await _pumpToConfirmStep(tester, api);
    await _submit(tester);

    expect(find.text(message), findsWidgets);
    expect(find.textContaining('Server tidak merespons'), findsNothing);
    expect(find.text('Pemesanan Berhasil!'), findsNothing);
  });
}
