import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobile_project_doa_ibu/core/external_launcher.dart';
import 'package:mobile_project_doa_ibu/core/file_sharing.dart';
import 'package:mobile_project_doa_ibu/core/storage/app_storage.dart';
import 'package:mobile_project_doa_ibu/models/models.dart';
import 'package:mobile_project_doa_ibu/models/ticket_order.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/booking_form_page.dart';
import 'package:mobile_project_doa_ibu/ui/eticket_view_page.dart';
import 'package:mobile_project_doa_ibu/ui/payment_page.dart';
import 'package:mobile_project_doa_ibu/ui/ticket_page.dart';

import 'support/fake_payment_server.dart';

/// Perjalanan pembeli dari formulir sampai pesanan lunas, melalui layar aslinya.
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  tearDownAll(() => GoogleFonts.config.allowRuntimeFetching = true);

  late FakePaymentServer server;
  late List<Uri> opened;

  setUp(() {
    AppStorage.instance.clear();
    TravelApi.currentUser = null;
    server = FakePaymentServer();
    opened = [];
    ExternalLauncher.open = (uri, mode) async {
      opened.add(uri);
      return true;
    };
  });
  tearDown(() {
    ExternalLauncher.reset();
    FileSharing.reset();
    AppStorage.instance.clear();
    TravelApi.currentUser = null;
  });

  void phone(WidgetTester tester, {double height = 2000}) {
    tester.view.physicalSize = Size(500, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  TravelPackage package() => TravelPackage(
        id: 1,
        name: 'Umrah Desember',
        slug: 'umrah-desember',
        formattedPrice: 'Rp 30.000.000',
        startingPrice: 30000000,
        category: PackageCategory(id: 4, name: 'Umrah', slug: 'umrah'),
        departureGroups: [
          DepartureGroupItem(id: 101, name: 'A', departureDate: DateTime(2027, 6, 12), remainingQuota: 12, isFull: false),
        ],
      );

  Future<void> fillForm(WidgetTester tester, {String whatsapp = '+62 812-3456-7890'}) async {
    // UX-09: Step 1 = Jadwal & Jumlah, data diri di Step 2.
    await tester.tap(find.text('Lanjut ke Data Diri'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Zara Anselma');
    await tester.enterText(fields.at(1), '3201010101010001');
    await tester.enterText(fields.at(3), whatsapp);
    await tester.enterText(fields.at(4), 'zara@doaibu.test');
    await tester.enterText(fields.at(5), 'Bandung');
  }

  testWidgets('pesan, langsung bayar, lalu pesanan di menu Tiket sudah lunas', (tester) async {
    phone(tester);
    AppStorage.instance.set('user_profile', '{"id":3,"name":"Zara Anselma","email":"zara@doaibu.test","role":"jemaah"}');
    final api = server.api();
    await tester.pumpWidget(MaterialApp(home: BookingFormPage(package: package(), api: api)));
    await tester.pumpAndSettle();
    await fillForm(tester);
    await tester.tap(find.text('Lanjut ke Konfirmasi'));
    await tester.pumpAndSettle();
    // UX-09: S&K wajib dicentang sebelum tombol kirim aktif.
    await tester.ensureVisible(find.byKey(const Key('booking-terms-checkbox')));
    await tester.tap(find.byKey(const Key('booking-terms-checkbox')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Lanjut Pembayaran'));
    await tester.tap(find.text('Lanjut Pembayaran'));
    await settle(tester);

    final sent = server.bookingsSent.single;
    expect(sent['customer_whatsapp'], '081234567890', reason: 'nomor dirapikan ke format server');
    expect(sent['package_category_id'], 4);
    expect(sent['departure_group_id'], 101);
    expect(find.byType(PaymentPage), findsOneWidget);
    expect(find.byType(BookingFormPage), findsNothing, reason: 'formulir terkirim tidak bisa dibuka lagi');

    await tester.tap(find.text('Bayar Sekarang'));
    await settle(tester);
    expect(opened.single.host, 'app.midtrans.com');
    server.settle();
    await tester.tap(find.text('Cek Status Pembayaran'));
    await settle(tester);
    expect(find.text('Pembayaran Berhasil'), findsOneWidget);

    await tester.tap(find.text('Lihat Pesanan'));
    await settle(tester);
    expect(find.byType(TicketPage), findsOneWidget);
    expect(find.textContaining('TDI-000007'), findsWidgets);
    expect(find.text('Bayar Sekarang'), findsNothing);
    expect(server.countOf('POST /bookings'), 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('nomor WhatsApp yang salah ditolak di formulir, bukan setelah dikirim', (tester) async {
    phone(tester);
    await tester.pumpWidget(MaterialApp(home: BookingFormPage(package: package(), api: server.api())));
    await tester.pumpAndSettle();
    await fillForm(tester, whatsapp: '021555123');
    await tester.tap(find.text('Lanjut ke Konfirmasi'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Format WhatsApp tidak valid'), findsOneWidget);
    expect(find.text('Ringkasan Pemesanan'), findsNothing);
    expect(server.bookingsSent, isEmpty);
  });

  testWidgets('dari menu Tiket: bayar DP lalu tombolnya berubah menjadi pelunasan', (tester) async {
    phone(tester);
    final api = server.api();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TicketPage(api: api, initialTicketId: 'TDI-000007'))));
    await settle(tester);
    await tester.ensureVisible(find.text('Bayar Sekarang').first);
    await tester.tap(find.text('Bayar Sekarang').first);
    await settle(tester);
    expect(find.byType(PaymentPage), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('payment_plan_dp')));
    await settle(tester);
    await tester.tap(find.text('Bayar Sekarang').last);
    await settle(tester);
    server.settle();
    await tester.tap(find.text('Cek Status Pembayaran'));
    await settle(tester);
    await tester.tap(find.text('Lihat Pesanan'));
    await settle(tester);
    expect(find.text('Bayar Pelunasan'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('e-tiket diunduh dan dibagikan sebagai gambar sungguhan', (tester) async {
    phone(tester, height: 1400);
    final saved = <String, Uint8List>{};
    String? sharedText;
    Uint8List? sharedImage;
    FileSharing.save = (name, bytes) async {
      saved[name] = bytes;
      return '/unduhan/$name';
    };
    FileSharing.share = ({required String text, String? imageName, Uint8List? image}) async {
      sharedText = text;
      sharedImage = image;
    };
    final ticket = TicketOrder.fromJson(const {
      'id': 'TDI-000007',
      'backend_booking_id': 7,
      'package_name': 'Umrah Desember',
      'status': 'booked',
      'passenger_name': 'Zara Anselma',
    });
    await tester.pumpWidget(MaterialApp(home: ETicketViewPage(ticket: ticket)));
    await tester.pumpAndSettle();

    Future<void> press(String label) => tester.runAsync(() async {
          await tester.tap(find.text(label));
          await Future<void>.delayed(const Duration(milliseconds: 600));
        });
    await press('Unduh E-Tiket');
    await tester.pumpAndSettle();
    expect(saved.keys.single, 'E-Tiket-TDI-000007.png');
    expect(saved.values.single.sublist(1, 4), 'PNG'.codeUnits);
    expect(find.text('E-tiket TDI-000007 tersimpan.'), findsOneWidget);

    // Pemberitahuan "tersimpan" hilang dulu, lalu bagikan.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await press('Bagikan');
    await tester.pumpAndSettle();
    expect(sharedText, contains('TDI-000007'));
    expect(sharedImage, isNotNull);
  });
}
