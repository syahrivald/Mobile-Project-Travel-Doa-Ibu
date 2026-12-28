import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/core/external_launcher.dart';
import 'package:mobile_project_doa_ibu/core/phone_number.dart';
import 'package:mobile_project_doa_ibu/core/storage/app_storage.dart';
import 'package:mobile_project_doa_ibu/main.dart';
import 'package:mobile_project_doa_ibu/models/admin_tracking_models.dart';
import 'package:mobile_project_doa_ibu/services/sos_alert_queue.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/contact_page.dart';
import 'package:mobile_project_doa_ibu/ui/initial_landing_page.dart';
import 'package:mobile_project_doa_ibu/ui/widgets/admin_sos_alert_dialog.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

TravelApi _api(FutureOr<http.Response> Function(http.Request request) handler, {String? token}) {
  final client = ApiClient(baseUrl: 'http://test/api/v1', httpClient: MockClient((r) async => handler(r)));
  if (token != null) client.token = token;
  return TravelApi(client);
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  tearDownAll(() => GoogleFonts.config.allowRuntimeFetching = true);
  setUp(() {
    AppStorage.instance.clear();
    TravelApi.currentUser = null;
  });
  tearDown(() {
    ExternalLauncher.reset();
    AppStorage.instance.clear();
    TravelApi.currentUser = null;
  });

  group('Sesi login', () {
    test('logout mengirim token lama agar dicabut server', () async {
      String? sent;
      final api = _api((request) {
        sent = request.headers['Authorization'];
        return _json({});
      }, token: 'token-lama');
      await api.logout();
      expect(sent, 'Bearer token-lama');
      expect(api.client.token, isNull);
    });

    test('401 mengakhiri sesi sekali saja', () async {
      final api = _api((_) => _json({'message': 'Unauthenticated.'}, 401), token: 'kedaluwarsa');
      final before = TravelApi.sessionExpiredTick.value;
      await expectLater(api.myBookings(), throwsA(isA<ApiException>()));
      await expectLater(api.myBookings(), throwsA(isA<ApiException>()));
      expect(TravelApi.sessionExpiredTick.value, before + 1);
      expect(api.client.token, isNull);
    });

    test('403 biasa tidak mengeluarkan pengguna; akun nonaktif iya', () async {
      var code = 'forbidden';
      final api = _api((_) => _json({'message': 'Akun dinonaktifkan.', 'code': code}, 403), token: 'aktif');
      await expectLater(api.myBookings(), throwsA(isA<ApiException>()));
      expect(api.client.token, 'aktif');
      code = 'account_inactive';
      await expectLater(api.myBookings(), throwsA(isA<ApiException>()));
      expect(api.client.token, isNull);
      expect(TravelApi.sessionExpiredMessage, 'Akun dinonaktifkan.');
    });

    test('jawaban 401 untuk token lama tidak mengeluarkan sesi baru', () async {
      final gate = Completer<http.Response>();
      final api = _api((_) => gate.future, token: 'lama');
      final pending = expectLater(api.myBookings(), throwsA(isA<ApiException>()));
      await Future<void>.delayed(Duration.zero);
      api.client.token = 'baru';
      gate.complete(_json({'message': 'Unauthenticated.'}, 401));
      await pending;
      expect(api.client.token, 'baru');
    });

    test('password salah saat login bukan "sesi berakhir"', () async {
      final api = _api((_) => _json({'message': 'Email atau password salah.'}, 401));
      final before = TravelApi.sessionExpiredTick.value;
      await expectLater(api.login('a@b.c', 'x'), throwsA(isA<ApiException>()));
      expect(TravelApi.sessionExpiredTick.value, before);
    });

    testWidgets('sesi berakhir di halaman mana pun membawa pengguna ke halaman awal dengan penjelasan', (tester) async {
      tester.view.physicalSize = const Size(414, 896);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      AppStorage.instance.set('auth_token', 'aktif');
      AppStorage.instance.set('user_profile', '{"id":1,"name":"Zara","email":"z@d.test","role":"jemaah"}');
      var expired = false;
      final api = _api((_) => expired ? _json({'message': 'Unauthenticated.'}, 401) : _json({'data': []}));
      await tester.pumpWidget(MyApp(api: api));
      await tester.pumpAndSettle();
      expect(find.byType(InitialLandingPage), findsNothing);

      final context = tester.element(find.byType(MainScreen));
      unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('halaman lain')))));
      await tester.pumpAndSettle();
      expired = true;
      await tester.runAsync(() async {
        try {
          await api.myBookings();
        } catch (_) {}
      });
      await tester.pumpAndSettle();
      expect(find.text('halaman lain'), findsNothing);
      expect(find.byType(InitialLandingPage), findsOneWidget);
      expect(find.textContaining('Sesi Anda sudah berakhir'), findsOneWidget);
    });
  });

  test('unggahan: balasan HTML 413 menjadi pesan yang bisa dimengerti', () async {
    final dir = Directory.systemTemp.createTempSync('unggah');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/a.jpg')..writeAsBytesSync([1]);
    final api = _api((_) => http.Response('<html>413</html>', 413), token: 't');
    await expectLater(
      api.uploadDocument(file.path, filename: 'a.jpg', documentType: 'passport'),
      throwsA(isA<ApiException>().having((e) => e.message, 'pesan', contains('terlalu besar'))),
    );
  });

  test('nomor WhatsApp dirapikan ke format server', () {
    for (final raw in ['081234567890', '+62 812-3456-7890', '6281234567890', '006281234567890', '81234567890', '+62 081234567890']) {
      expect(normalizeIndonesianPhone(raw), '081234567890', reason: raw);
    }
    expect(isValidIndonesianMobile(normalizeIndonesianPhone('021-555-1234')), isFalse);
    expect(isValidIndonesianMobile('abc'), isFalse);
  });

  group('Tombol hubungi', () {
    Future<BuildContext> host(WidgetTester tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
      return tester.element(find.byType(SizedBox).first);
    }

    test('alamat telepon, WhatsApp, dan petunjuk arah benar', () {
      expect(ExternalLauncher.phoneUri('0812-3456-7890').toString(), 'tel:081234567890');
      expect(ExternalLauncher.whatsappUri('0812 3456 7890').toString(), 'https://wa.me/6281234567890');
      expect(ExternalLauncher.whatsappUri('+6281234567890').toString(), 'https://wa.me/6281234567890');
      expect(ExternalLauncher.phoneUri('0812****90'), isNull, reason: 'nomor tersamar tidak bisa ditelepon');
      expect(ExternalLauncher.directionsUri(21.4, 39.8).queryParameters['destination'], '21.4,39.8');
    });

    testWidgets('nomor kosong atau aplikasi gagal dibuka diberitahukan', (tester) async {
      final context = await host(tester);
      expect(await ExternalLauncher.call(context, null, name: 'Ust. Ahmad'), isFalse);
      await tester.pump();
      expect(find.text('Nomor telepon Ust. Ahmad belum tersedia.'), findsOneWidget);

      ExternalLauncher.open = (uri, mode) async => throw Exception('tidak ada aplikasi');
      if (!context.mounted) return;
      expect(await ExternalLauncher.whatsapp(context, '081234567890', name: 'CS'), isFalse);
      await tester.pumpAndSettle();
      expect(find.text('WhatsApp tidak dapat dibuka.'), findsOneWidget);
    });
  });

  testWidgets('halaman Kontak memakai data admin, bukan nomor contoh', (tester) async {
    tester.view.physicalSize = const Size(414, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final opened = <Uri>[];
    ExternalLauncher.open = (uri, mode) async {
      opened.add(uri);
      return true;
    };
    Map<String, dynamic>? sent;
    final api = _api((request) {
      if (request.method == 'POST') {
        sent = jsonDecode(request.body) as Map<String, dynamic>;
        return _json({'message': 'Pesan terkirim.'}, 201);
      }
      return _json({'data': {'whatsapp_number': '628999888777', 'phone': '', 'address': 'Jl. Melati 5, Bandung'}});
    });
    await tester.pumpWidget(MaterialApp(home: ContactPage(api: api)));
    await tester.pumpAndSettle();
    expect(find.textContaining('3456-7890'), findsNothing);
    expect(find.text('Jl. Melati 5, Bandung'), findsOneWidget);
    expect(find.text('Telepon Kantor'), findsNothing);
    await tester.tap(find.text('Customer Service WhatsApp'));
    await tester.pumpAndSettle();
    expect(opened.single.toString(), 'https://wa.me/628999888777');

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Zara');
    await tester.enterText(fields.at(1), '+62 812-3456-7890');
    await tester.enterText(fields.at(2), 'zara@doaibu.test');
    for (var i = 3; i < fields.evaluate().length; i++) {
      await tester.enterText(fields.at(i), 'Pertanyaan tentang paket umrah');
    }
    await tester.ensureVisible(find.text('Kirim Pesan'));
    await tester.tap(find.text('Kirim Pesan'));
    await tester.pumpAndSettle();
    expect(sent?['whatsapp'] ?? sent?['customer_whatsapp'], '081234567890');
  });

  group('SOS', () {
    AdminSosAlert alert(int id, {Map<String, dynamic>? muthawwif}) => AdminSosAlert.fromJson({
          'id': id,
          'status': 'received',
          'reporter': {'id': 50 + id, 'name': 'Jemaah $id', 'phone': '081200000001'},
          'muthawwif': muthawwif,
          'group': {'departure_group': 'AGR-12'},
        });

    test('dialog tampil satu per satu; sisanya ditahan selama lokasi dibuka', () async {
      final shown = <int>[];
      final answers = <Completer<bool>>[];
      final queue = SosAlertQueue((alert) {
        shown.add(alert.id);
        answers.add(Completer<bool>());
        return answers.last.future;
      });
      queue
        ..add(alert(1))
        ..add(alert(2))
        ..add(alert(3));
      expect(shown, [1]);
      answers[0].complete(true);
      await pumpEventQueue();
      expect(shown, [1, 2]);
      answers[1].complete(false);
      await pumpEventQueue();
      expect(shown, [1, 2], reason: 'admin sedang melihat lokasi SOS kedua');
      expect(queue.waitingCount, 1);
      unawaited(queue.showNext());
      expect(shown, [1, 2, 3]);
      expect(queue.find(2)?.jemaahName, 'Jemaah 2');
    });

    testWidgets('dialog menampilkan muthawwif dari server dan tidak mengarang jarak', (tester) async {
      tester.view.physicalSize = const Size(414, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Future<void> show(AdminSosAlert value) => tester.pumpWidget(MaterialApp(
            home: Scaffold(
              body: AdminSosAlertDialog(
                alert: value,
                onViewLocation: () {},
                onCallJemaah: () {},
                onCallMuthawwif: () {},
              ),
            ),
          ));
      final known = alert(1, muthawwif: {'id': 9, 'name': 'Ust. Ahmad', 'phone': '081200000011'});
      expect(known.muthawwifPhone, '081200000011');
      await show(known);
      await tester.pump();
      expect(find.textContaining('Ust. Ahmad'), findsWidgets);
      expect(find.textContaining('Dekat muthawwif'), findsNothing);
      await show(alert(2));
      await tester.pump();
      expect(find.textContaining('Muthawwif belum tersedia'), findsOneWidget);
    });

    testWidgets('dialog SOS akun muthawwif menawarkan "Hubungi Admin", bukan muthawwif sendiri',
        (tester) async {
      tester.view.physicalSize = const Size(414, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final opened = <Uri>[];
      ExternalLauncher.open = (uri, mode) async {
        opened.add(uri);
        return true;
      };
      final api = _api((request) {
        if (request.url.path.endsWith('/settings')) {
          return _json({
            'data': {'whatsapp_number': '628999888777', 'phone': '', 'address': ''},
          });
        }
        return _json({'data': {}});
      });

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AdminSosAlertDialog(
            alert: alert(1, muthawwif: {'id': 9, 'name': 'Ust. Ahmad', 'phone': '081200000011'}),
            api: api,
            isMuthawwif: true,
            onViewLocation: () {},
            onCallJemaah: () {},
          ),
        ),
      ));
      await tester.pump();

      expect(find.text('Hubungi Admin'), findsOneWidget);
      expect(find.text('Hubungi Mutawwif'), findsNothing);
      await tester.tap(find.text('Hubungi Admin'));
      await tester.pumpAndSettle();
      expect(opened.single.toString(), 'https://wa.me/628999888777');
      expect(find.textContaining('Membuka WhatsApp'), findsNothing);
    });

    testWidgets('dialog SOS non-muthawwif tetap menawarkan "Hubungi Mutawwif"',
        (tester) async {
      tester.view.physicalSize = const Size(414, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var called = false;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AdminSosAlertDialog(
            alert: alert(1),
            onViewLocation: () {},
            onCallJemaah: () {},
            onCallMuthawwif: () => called = true,
          ),
        ),
      ));
      await tester.pump();
      expect(find.text('Hubungi Mutawwif'), findsOneWidget);
      expect(find.text('Hubungi Admin'), findsNothing);
      await tester.tap(find.text('Hubungi Mutawwif'));
      expect(called, isTrue);
    });
  });
}
