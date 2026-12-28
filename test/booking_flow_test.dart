import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/models/models.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/booking_form_page.dart';
import 'package:mobile_project_doa_ibu/ui/package_detail_page.dart';

class MockApiClient extends ApiClient {
  MockApiClient() : super();

  Map<String, dynamic>? lastPostPayload;
  String? lastPostPath;
  bool authenticated = false;

  @override
  String? get token => authenticated ? 'test-token' : null;

  @override
  Future<Map<String, dynamic>> post(String path, [Map<String, dynamic>? body,
  ]) async {
    lastPostPath = path;
    lastPostPayload = body;

    if (path == '/bookings') {
      return {
        'message': 'Pemesanan Anda telah kami terima. Tim kami akan menghubungi dalam 1×24 jam.',
        'data': {
          'id': 99,
          'booking_code': 'TDI-000099',
          'status': 'new',
          'customer_name': body?['customer_name'] ?? 'Zara',
          'participants': body?['participants'] ?? 2,
        },
      };
    }
    return {};
  }

  @override
  Future<Map<String, dynamic>> get(String path, {Map<String, dynamic>? query,
  }) async {
    if (path == '/me/bookings') {
      return {
        'data': [
          {
            'id': 99,
            'booking_code': 'TDI-000099',
            'status': 'new',
            'status_group': 'active',
            'can_cancel': true,
            'package_name': 'Paket Umrah Plus Turki 15 Hari',
            'customer_name': 'Zara Anselma',
            'participants': 2,
            'billing': {'payment_status': 'unpaid'},
          },
        ],
        'meta': {'current_page': 1, 'last_page': 1},
      };
    }
    if (path == '/packages/paket-umrah-reguler-12-hari') {
      return {
        'data': {
          'id': 2,
          'name': 'Paket Umrah Reguler 12 Hari',
          'slug': 'paket-umrah-reguler-12-hari',
          'formatted_price': 'Rp 28.500.000',
          'starting_price': 28500000,
          'duration': '12 Hari',
          'airline': 'Saudi Airlines',
          'hotel': 'Hotel setara bintang 4 dekat Haram',
          'meals': '3x sehari menu Indonesia',
          'category': {'id': 1, 'name': 'Paket Umrah', 'slug': 'umrah'},
          'features': [
            {'title': 'Bus AC Eksklusif', 'icon': 'bus', 'description': 'Transportasi jemaah',
            },
            {'title': 'Bimbingan Muthawwif', 'icon': 'mutawif', 'description': 'Pendamping bersertifikat',
            },
          ],
          'itineraries': [
            {
              'day_number': 1,
              'title': 'Jakarta - Jeddah - Mekkah',
              'description': 'Penerbangan Jakarta - Jeddah, check-in hotel.',
              'meals': 'Makan Malam',
            },
            {
              'day_number': 2,
              'title': 'Ibadah Umrah Pertama',
              'description': 'Melaksanakan Tawaf dan Sa\'i.',
              'meals': 'Sarapan & Makan Siang',
            },
          ],
          'inclusions': ['Tiket Pesawat PP', 'Air Zamzam 5L'],
          'exclusions': ['Pembuatan Paspor'],
        },
      };
    }
    if (path == '/auth/me') {
      return {
        'data': {
          'id': 3,
          'name': 'Zara Anselma',
          'email': 'zara@doaibu.test',
          'role': 'jemaah',
        },
      };
    }
    if (path.startsWith('/packages/')) {
      return {
        'data': {
          'id': 1,
          'name': 'Paket Umrah Plus Turki 15 Hari',
          'slug': 'paket-umrah-plus-turki-15-hari',
          'formatted_price': 'Rp 35.000.000',
          'duration': '15 Hari',
          'departure_date': '2027-01-12',
          'quota': 30,
          'remaining_quota': 12,
          'airline': 'Saudia Airlines',
          'category': {'id': 1, 'name': 'Paket Umrah', 'slug': 'umrah'},
          'pricing': {
            'quad': 35000000,
            'triple': 37500000,
            'double': 40500000},
          'departure_groups': [
            {
              'id': 101,
              'name': 'Rombongan Syawal A',
              'departure_date': '2027-01-12',
              'remaining_quota': 12,
              'is_full': false,
            },
            {
              'id': 102,
              'name': 'Rombongan Syawal B',
              'departure_date': '2027-02-09',
              'remaining_quota': 20,
              'is_full': false,
            },
          ],
        },
      };
    }
    return {};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockApiClient mockClient;
  late TravelApi mockApi;
  late TravelPackage testPackage;

  setUp(() {
    mockClient = MockApiClient();
    mockApi = TravelApi(mockClient);
    testPackage = TravelPackage(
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
        'double': 40500000},
      departureGroups: [
        DepartureGroupItem(
          id: 101,
          name: 'Rombongan Syawal A',
          departureDate: DateTime(2027, 1, 12),
          remainingQuota: 12,
          isFull: false,
        ),
        DepartureGroupItem(
          id: 102,
          name: 'Rombongan Syawal B',
          departureDate: DateTime(2027, 2, 9),
          remainingQuota: 0,
          isFull: true,
        ),
      ],
    );
  });

  group('PackageDetailPage Widget Tests', () {
    testWidgets('menampilkan rincian paket, fasilitas, dan jadwal keberangkatan', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: PackageDetailPage(package: testPackage, api: mockApi),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Paket Umrah Plus Turki 15 Hari'), findsWidgets);
      expect(find.text('Jadwal Keberangkatan'), findsOneWidget);
      expect(find.text('Pilihan Tipe Kamar'), findsOneWidget);
      expect(find.text('Pesan Sekarang'), findsOneWidget);
    },
    );

    testWidgets('dapat memilih tipe kamar dan mengubah total biaya di bottom bar', (tester) async {
      tester.view.physicalSize = const Size(1080, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: PackageDetailPage(package: testPackage, api: mockApi),
        ),
      );
      await tester.pumpAndSettle();

      // Default Quad
      expect(find.text('Rp 35.000.000'), findsWidgets);

      // Scroll down to Pilihan Tipe Kamar
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
      await tester.pumpAndSettle();

      // Pilih Double
      final doubleOption = find.text('Double').first;
      await tester.tap(doubleOption);
      await tester.pumpAndSettle();

      expect(find.text('Rp 40.500.000'), findsWidgets);
    },
    );

    testWidgets('menampilkan data dinamis dari database (hotel, itinerary, fasilitas, inclusions)', (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final dynamicPackage = TravelPackage(
        id: 2,
        name: 'Paket Umrah Reguler 12 Hari',
        slug: 'paket-umrah-reguler-12-hari',
        formattedPrice: 'Rp 28.500.000',
        startingPrice: 28500000,
        hotel: 'Hotel setara bintang 4 dekat Haram',
        airline: 'Saudi Airlines',
        meals: '3x sehari menu Indonesia',
        itineraries: [
          ItineraryDay(
            dayNumber: 1,
            title: 'Jakarta - Jeddah - Mekkah',
            description: 'Penerbangan Jakarta - Jeddah, check-in hotel.',
            meals: 'Makan Malam',
          ),
          ItineraryDay(
            dayNumber: 2,
            title: 'Ibadah Umrah Pertama',
            description: 'Melaksanakan Tawaf dan Sa\'i.',
            meals: 'Sarapan & Makan Siang',
          ),
        ],
        features: [
          PackageFeatureItem(title: 'Bus AC Eksklusif', icon: 'bus', description: 'Transportasi jemaah',
            ),
          PackageFeatureItem(title: 'Bimbingan Muthawwif', icon: 'mutawif', description: 'Pendamping bersertifikat',
            ),
        ],
        inclusions: ['Tiket Pesawat PP', 'Air Zamzam 5L'],
        exclusions: ['Pembuatan Paspor'],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: PackageDetailPage(package: dynamicPackage, api: mockApi),
        ),
      );
      await tester.pumpAndSettle();

      // Cek nama paket & specs
      expect(find.text('Paket Umrah Reguler 12 Hari'), findsWidgets);
      expect(find.text('Saudi Airlines'), findsWidgets);

      // Cek fasilitas dinamis dari features
      expect(find.text('Bus AC Eksklusif'), findsOneWidget);
      expect(find.text('Bimbingan Muthawwif'), findsOneWidget);

      // Cek hotel dinamis dari database
      expect(find.text('Hotel setara bintang 4 dekat Haram'), findsOneWidget);

      // Cek itinerary dinamis dari database
      expect(find.text('Jakarta - Jeddah - Mekkah'), findsOneWidget);
      expect(find.text('Ibadah Umrah Pertama'), findsOneWidget);
      expect(find.text('Makan: Makan Malam'), findsOneWidget);

      // Cek inclusions & exclusions dinamis
      expect(find.text('Tiket Pesawat PP'), findsOneWidget);
      expect(find.text('Air Zamzam 5L'), findsOneWidget);
      expect(find.text('Pembuatan Paspor'), findsOneWidget);
    },
    );
  });

  group('BookingFormPage Multi-Step Tests', () {
    Future<void> pumpForm(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(home: BookingFormPage(package: testPackage, api: mockApi)),
      );
      await tester.pumpAndSettle();
    }

    Future<void> fillDataDiri(WidgetTester tester) async {
      await tester.enterText(find.byType(TextField).at(0), 'Zara Anselma');
      await tester.enterText(find.byType(TextField).at(1), '3201010101010001');
      await tester.enterText(find.byType(TextField).at(2), 'C1234567');
      await tester.enterText(find.byType(TextField).at(3), '081234567890');
      await tester.enterText(find.byType(TextField).at(4), 'zara@example.com');
    }

    testWidgets('Step 1 adalah Jadwal & Jumlah (default 1 dewasa) lalu lanjut ke Data Diri', (tester) async {
      await pumpForm(tester);

      // UX-09: tanggal & jumlah tampil lebih dulu, bukan NIK/paspor.
      expect(find.text('Jumlah Jemaah'), findsOneWidget);
      expect(find.text('NIK *'), findsNothing);
      expect(find.text('Lanjut ke Data Diri'), findsOneWidget);
      // UX-10: default 1 dewasa -> total 35 jt, bukan 70 jt.
      expect(find.text('Rp 35.000.000'), findsWidgets);
      expect(find.text('Rp 70.000.000'), findsNothing);

      await tester.tap(find.text('Lanjut ke Data Diri'));
      await tester.pumpAndSettle();

      expect(find.text('Nama Lengkap (sesuai paspor) *'), findsOneWidget);
      expect(find.text('NIK *'), findsOneWidget);
      expect(find.text('Lanjut ke Konfirmasi'), findsOneWidget);
    });

    testWidgets('Data Diri memvalidasi nama/NIK/WhatsApp/email sebelum ke ringkasan', (tester) async {
      await pumpForm(tester);
      await tester.tap(find.text('Lanjut ke Data Diri'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Lanjut ke Konfirmasi'));
      await tester.pumpAndSettle();
      expect(find.text('Nama Lengkap wajib diisi.'), findsOneWidget);

      await tester.enterText(find.byType(TextField).at(0), 'Zara Anselma');
      await tester.tap(find.text('Lanjut ke Konfirmasi'));
      await tester.pumpAndSettle();
      expect(find.text('NIK harus 16 digit.'), findsOneWidget);

      await fillDataDiri(tester);
      await tester.tap(find.text('Lanjut ke Konfirmasi'));
      await tester.pumpAndSettle();
      expect(find.text('Ringkasan Pemesanan'), findsOneWidget);
    });

    testWidgets('Step 3 menampilkan ringkasan item + persetujuan S&K, tanpa copy aneh', (tester) async {
      await pumpForm(tester);
      await tester.tap(find.text('Lanjut ke Data Diri'));
      await tester.pumpAndSettle();
      await fillDataDiri(tester);
      await tester.tap(find.text('Lanjut ke Konfirmasi'));
      await tester.pumpAndSettle();

      // UX-10: ringkasan item (paket, keberangkatan, jemaah, kamar) + total.
      expect(find.text('Paket'), findsWidgets);
      expect(find.text('Paket Umrah Plus Turki 15 Hari'), findsWidgets);
      expect(find.text('Keberangkatan'), findsOneWidget);
      expect(find.text('12 Jan 2027'), findsOneWidget);
      expect(find.text('Jemaah'), findsOneWidget);
      expect(find.text('1 dewasa'), findsOneWidget);
      expect(find.text('Tipe kamar'), findsOneWidget);
      expect(find.text('Quad'), findsWidgets);

      // Copy lama yang dikeluhkan review sudah diganti.
      expect(find.textContaining('Tidak ada pembayaran atau batas waktu palsu'), findsNothing);
      expect(
        find.textContaining('Admin akan menghubungi Anda untuk konfirmasi pesanan dan pembayaran.'),
        findsOneWidget,
      );

      // UX-09: S&K wajib dicentang sebelum Kirim Permintaan aktif.
      expect(find.text('Syarat & Ketentuan'), findsOneWidget);
      await tester.tap(find.text('Syarat & Ketentuan'));
      await tester.pumpAndSettle();
      expect(find.text('Syarat & Ketentuan Pemesanan'), findsOneWidget);
      await tester.tap(find.text('Tutup'));
      await tester.pumpAndSettle();

      final submit = find.widgetWithText(ElevatedButton, 'Kirim Permintaan');
      expect(tester.widget<ElevatedButton>(submit).onPressed, isNull);
      await tester.ensureVisible(find.byKey(const Key('booking-terms-checkbox')));
      await tester.tap(find.byKey(const Key('booking-terms-checkbox')));
      await tester.pumpAndSettle();
      expect(tester.widget<ElevatedButton>(submit).onPressed, isNotNull);

      expect(find.text('Bayar Sekarang'), findsNothing);
      expect(find.text('Virtual Account'), findsNothing);
      expect(find.text('Sisa Waktu'), findsNothing);
    });

    testWidgets('Kirim Permintaan membuat booking ke backend dan membuka pesanan server', (tester) async {
      await pumpForm(tester);
      await tester.tap(find.text('Lanjut ke Data Diri'));
      await tester.pumpAndSettle();
      await fillDataDiri(tester);
      await tester.tap(find.text('Lanjut ke Konfirmasi'));
      await tester.pumpAndSettle();

      mockClient.authenticated = true;
      await tester.ensureVisible(find.byKey(const Key('booking-terms-checkbox')));
      await tester.tap(find.byKey(const Key('booking-terms-checkbox')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Kirim Permintaan'));
      await tester.tap(find.text('Kirim Permintaan'));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(mockClient.lastPostPath, '/bookings');
      expect(mockClient.lastPostPayload?['departure_group_id'], 101);
      expect(mockClient.lastPostPayload?['customer_name'], 'Zara Anselma');
      expect(mockClient.lastPostPayload?['customer_whatsapp'], '081234567890');
      expect(mockClient.lastPostPayload?['payment_type'], 'full');
      expect(mockClient.lastPostPayload?['terms_accepted'], true);

      expect(find.text('Pemesanan Berhasil!'), findsOneWidget);
      expect(find.text('Kode pemesanan: TDI-000099'), findsOneWidget);
      expect(find.text('Lihat Pesanan Saya'), findsOneWidget);

      await tester.tap(find.text('Lihat Pesanan Saya'));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('ticket_page')), findsOneWidget);
      expect(find.text('Order ID #TDI-000099'), findsOneWidget);
    });
  });
}
