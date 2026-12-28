import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_project_doa_ibu/core/external_launcher.dart';
import 'package:mobile_project_doa_ibu/core/storage/app_storage.dart';
import 'package:mobile_project_doa_ibu/models/payment_models.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/manual_transfer_page.dart';
import 'package:mobile_project_doa_ibu/ui/payment_page.dart';

import 'support/fake_payment_server.dart';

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
    AppStorage.instance.clear();
  });

  Future<void> openPage(WidgetTester tester, {bool justBooked = false}) async {
    tester.view.physicalSize = const Size(414, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: PaymentPage(api: server.api(), bookingId: 7, justBooked: justBooked),
    ));
    await tester.pumpAndSettle();
  }

  /// Hitung mundur berjalan terus, jadi halaman menunggu tidak pernah "settle".
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  Future<void> closePage(WidgetTester tester) => tester.pumpWidget(const SizedBox());

  testWidgets('bayar lunas: Midtrans dibuka, lalu status berubah otomatis saat kembali', (tester) async {
    await openPage(tester, justBooked: true);
    expect(find.textContaining('TDI-000007 berhasil dibuat'), findsOneWidget);
    expect(find.text('Rp 60.000.000'), findsWidgets);

    await tester.tap(find.text('Bayar Sekarang'));
    await settle(tester);
    expect(server.purposes, ['full']);
    expect(opened.single.host, 'app.midtrans.com');
    expect(find.text('Lanjutkan Pembayaran'), findsOneWidget);
    expect(find.text('Pembayaran Berhasil'), findsNothing);

    // Pengguna membayar di Midtrans lalu kembali ke aplikasi, tanpa menekan apa pun.
    final revision = TravelApi.bookingsRevision.value;
    server.settle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(find.text('Pembayaran Berhasil'), findsOneWidget);
    expect(find.text('Bayar Pelunasan Sekarang'), findsNothing);
    expect(TravelApi.bookingsRevision.value, greaterThan(revision), reason: 'halaman Tiket ikut dimuat ulang');
    await closePage(tester);
  });

  testWidgets('status juga diperiksa berkala selama halaman terbuka', (tester) async {
    await openPage(tester);
    await tester.tap(find.text('Bayar Sekarang'));
    await settle(tester);
    server.settle();
    await tester.pump(const Duration(seconds: 16));
    await settle(tester);
    expect(find.text('Pembayaran Berhasil'), findsOneWidget);
    await closePage(tester);
  });

  testWidgets('bayar DP dihitung per jemaah, lalu sisa tagihan bisa dilunasi', (tester) async {
    await openPage(tester);
    await tester.tap(find.byKey(const ValueKey('payment_plan_dp')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Rp 10.000.000'), findsWidgets);
    await tester.tap(find.text('Bayar Sekarang'));
    await settle(tester);
    expect(server.purposes, ['dp']);

    server.settle();
    await tester.tap(find.text('Cek Status Pembayaran'));
    await settle(tester);
    expect(find.text('DP Berhasil Dibayar'), findsOneWidget);
    expect(find.text('Rp 50.000.000'), findsOneWidget);

    await tester.tap(find.text('Bayar Pelunasan Sekarang'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('payment_plan_dp')), findsNothing);
    await tester.tap(find.text('Bayar Sekarang'));
    await settle(tester);
    expect(server.purposes, ['dp', 'remaining']);
    await closePage(tester);
  });

  testWidgets('sesudah lunas, tagihan lama tidak ditawarkan lagi walau pemuatan ulang gagal', (tester) async {
    await openPage(tester);
    await tester.tap(find.text('Bayar Sekarang'));
    await settle(tester);
    server
      ..settle()
      ..bookingDetailDown = true;
    await tester.tap(find.text('Cek Status Pembayaran'));
    await settle(tester);
    expect(find.text('Pembayaran Berhasil'), findsOneWidget);
    expect(find.text('Bayar Pelunasan Sekarang'), findsNothing);
    expect(find.text('Sisa tagihan'), findsNothing);
    await closePage(tester);
  });

  testWidgets('cek status sebelum membayar: aplikasi tidak mengaku berhasil', (tester) async {
    await openPage(tester);
    await tester.tap(find.text('Bayar Sekarang'));
    await settle(tester);
    await tester.tap(find.text('Cek Status Pembayaran'));
    await settle(tester);
    expect(find.textContaining('Pembayaran belum kami terima'), findsOneWidget);
    expect(find.text('Pembayaran Berhasil'), findsNothing);

    server.settle();
    await tester.tap(find.text('Cek Status Pembayaran'));
    await settle(tester);
    expect(find.text('Pembayaran Berhasil'), findsOneWidget);
    expect(find.textContaining('Pembayaran belum kami terima'), findsNothing);
    await closePage(tester);
  });

  testWidgets('transaksi terbuka dilanjutkan, bukan dibuat ulang; nomor VA tampil', (tester) async {
    server.transaction = {
      'order_id': 'TDI-7-1',
      'purpose': 'full',
      'amount': 60000000,
      'status': 'pending',
      'payment_type_label': 'Transfer bank / Virtual account',
      'payment_details': {
        'va_numbers': [
          {'bank': 'bca', 'va_number': '1234567890123'},
        ],
      },
      'redirect_url': 'https://app.midtrans.com/snap/v4/redirection/lama',
      'expires_at': DateTime.now().add(const Duration(hours: 3)).toIso8601String(),
    };
    await openPageWithCountdown(tester, server);
    expect(find.text('Virtual Account BCA'), findsOneWidget);
    expect(find.text('1234567890123'), findsOneWidget);
    await tester.tap(find.text('Lihat Cara Bayar'));
    await settle(tester);
    expect(opened.single.path, endsWith('/lama'));
    expect(server.purposes, isEmpty);
    await closePage(tester);
  });

  testWidgets('mengganti nominal saat masih ada tagihan terbuka meminta konfirmasi', (tester) async {
    await openPage(tester);
    await tester.tap(find.text('Bayar Sekarang'));
    await settle(tester);
    await tester.tap(find.text('Ganti nominal atau metode'));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('payment_plan_dp')));
    await settle(tester);
    await tester.tap(find.text('Bayar Sekarang'));
    await settle(tester);
    expect(find.text('Ganti nominal pembayaran?'), findsOneWidget);
    await tester.tap(find.text('Kembali'));
    await settle(tester);
    expect(server.purposes, ['full'], reason: 'dibatalkan: tidak ada transaksi baru');

    await tester.tap(find.text('Bayar Sekarang'));
    await settle(tester);
    await tester.tap(find.text('Ya, Ganti'));
    await settle(tester);
    expect(server.purposes, ['full', 'dp']);
    await closePage(tester);
  });

  testWidgets('tagihan kedaluwarsa: pengguna diberi tahu dan bisa membayar lagi', (tester) async {
    await openPage(tester);
    await tester.tap(find.text('Bayar Sekarang'));
    await settle(tester);
    server.settle('expired');
    await tester.tap(find.text('Cek Status Pembayaran'));
    await settle(tester);
    expect(find.textContaining('sudah habis'), findsOneWidget);
    expect(find.text('Bayar Sekarang'), findsOneWidget);
    await closePage(tester);
  });

  testWidgets('server menolak: pesan yang jelas, tombol bisa ditekan lagi', (tester) async {
    server.startFailure = http.Response('<html>502</html>', 429, headers: {'retry-after': '120'});
    await openPage(tester);
    await tester.tap(find.text('Bayar Sekarang'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Coba lagi dalam 2 menit'), findsOneWidget);
    expect(opened, isEmpty);
    server.startFailure = null;
    await tester.tap(find.text('Bayar Sekarang'));
    await settle(tester);
    expect(opened, hasLength(1));
    await closePage(tester);
  });

  testWidgets('halaman bayar yang gagal dibuka tidak disembunyikan', (tester) async {
    ExternalLauncher.open = (uri, mode) async => false;
    await openPage(tester);
    await tester.tap(find.text('Bayar Sekarang'));
    await settle(tester);
    expect(find.text('Halaman pembayaran tidak dapat dibuka. Coba lagi.'), findsOneWidget);
    await closePage(tester);
  });

  for (final (name, prepare, title) in <(String, void Function(FakePaymentServer), String)>[
    ('lunas', (s) => s.paid = 60000000, 'Pesanan sudah lunas'),
    ('dibatalkan', (s) => s.bookingStatus = 'cancelled', 'Pesanan sudah dibatalkan'),
    ('harga kosong', (s) => s.totalPrice = null, 'Harga belum ditetapkan'),
    ('bukti diperiksa', (s) => s.waitingVerification = true, 'Bukti transfer sedang diperiksa'),
  ]) {
    testWidgets('pesanan $name tidak menawarkan pembayaran', (tester) async {
      prepare(server);
      await openPage(tester);
      expect(find.text(title), findsOneWidget);
      expect(find.text('Bayar Sekarang'), findsNothing);
    });
  }

  testWidgets('tagihan gagal dimuat bisa dicoba lagi', (tester) async {
    server.bookingDetailDown = true;
    await openPage(tester);
    expect(find.text('Tagihan tidak dapat dimuat'), findsOneWidget);
    server.bookingDetailDown = false;
    await tester.tap(find.text('Coba Lagi'));
    await tester.pumpAndSettle();
    expect(find.text('Bayar Sekarang'), findsOneWidget);
  });

  testWidgets('alasan penolakan bukti transfer ditampilkan', (tester) async {
    server.rejectionNote = 'Nominal kurang';
    await openPage(tester);
    expect(find.textContaining('Nominal kurang'), findsOneWidget);
  });

  testWidgets('tanpa pembayaran online, transfer manual langsung dipakai', (tester) async {
    server.online = false;
    await openPage(tester);
    expect(find.byKey(const ValueKey('payment_method_online')), findsNothing);
    await tester.tap(find.text('Lanjut Transfer Manual'));
    await tester.pumpAndSettle();
    expect(find.byType(ManualTransferPage), findsOneWidget);
    expect(find.text('7001234567'), findsOneWidget);
  });

  testWidgets('di layar kecil dengan huruf besar tidak ada tampilan yang terpotong', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.5)),
        child: child!,
      ),
      home: PaymentPage(api: server.api(), bookingId: 7),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Bayar Sekarang'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    await closePage(tester);
  });

  group('Transfer manual', () {
    late File proof;

    setUp(() {
      proof = File('${Directory.systemTemp.createTempSync('bukti').path}/bukti.jpg')..writeAsBytesSync([1, 2, 3]);
    });
    tearDown(() => proof.parent.deleteSync(recursive: true));

    Future<void> openManual(WidgetTester tester, ProofFile file) async {
      tester.view.physicalSize = const Size(414, 1500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = server.api();
      final options = PaymentOptions.fromJson((await tester.runAsync(api.paymentInfo))!);
      await tester.pumpWidget(MaterialApp(
        home: ManualTransferPage(
          api: api,
          bill: BookingBill.fromBooking(server.booking),
          options: options,
          amount: 60000000,
          pickProof: () async => file,
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('bukti wajib ada dan maksimal 10 MB', (tester) async {
      await openManual(tester, ProofFile(path: proof.path, name: 'bukti.jpg', sizeBytes: 11 * 1024 * 1024));
      await tester.tap(find.text('Kirim Bukti Transfer'));
      await tester.pumpAndSettle();
      expect(find.text('Pilih foto atau PDF bukti transfer.'), findsOneWidget);

      await tester.tap(find.textContaining('Pilih bukti transfer'));
      await tester.pumpAndSettle();
      expect(find.textContaining('maksimal 10 MB'), findsOneWidget);
      expect(server.upload, isNull);
    });

    testWidgets('dua rekening di bank yang sama dapat dibedakan, bukti terkirim ke server', (tester) async {
      await openManual(tester, ProofFile(path: proof.path, name: 'bukti.jpg', sizeBytes: 3));
      await tester.tap(find.byKey(const ValueKey('manual_account_1')));
      await tester.pumpAndSettle();
      expect(find.text('7009999999'), findsOneWidget);
      expect(find.text('7001234567'), findsNothing);

      await tester.tap(find.textContaining('Pilih bukti transfer'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('Kirim Bukti Transfer'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      expect(server.upload?.headers['Authorization'], 'Bearer token-uji');
      expect(server.uploadBody, contains('60000000'));
      expect(server.uploadBody, contains('bank_transfer'));
      expect(server.waitingVerification, isTrue);
    });
  });
}

Future<void> openPageWithCountdown(WidgetTester tester, FakePaymentServer server) async {
  tester.view.physicalSize = const Size(414, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(home: PaymentPage(api: server.api(), bookingId: 7)));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}
