import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/core/external_launcher.dart';
import 'package:mobile_project_doa_ibu/core/storage/app_storage.dart';
import 'package:mobile_project_doa_ibu/models/models.dart';
import 'package:mobile_project_doa_ibu/services/sos_intent.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/maps_my_location_sheet.dart';
import 'package:mobile_project_doa_ibu/ui/maps_page.dart';
import 'package:mobile_project_doa_ibu/ui/maps_track_muthawwif_view.dart';
import 'package:mobile_project_doa_ibu/ui/widgets/maps_canvas_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TravelApi fakeApi;

  setUp(() {
    TravelApi.currentUser = null;
    AppStorage.instance.clear();
    fakeApi = TravelApi(
      ApiClient(
        baseUrl: 'http://test.local/api',
        httpClient: MockClient((request) async {
          if (request.url.path.contains('/me/location/status')) {
            return http.Response('{"status":"success","data":{"state":"available"}}', 200);
          }
          // BUG-038: tombol Batalkan memanggil POST /me/sos/cancel; server menutup
          // laporan (status resolved + label Selesai).
          if (request.url.path.endsWith('/me/sos/cancel')) {
            return http.Response(
              '{"message":"Panggilan darurat dibatalkan.","data":{"id":99,"status":"resolved","status_label":"Selesai"}}',
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.url.path.contains('/me/location')) {
            return http.Response('{"status":"success","data":{"id":1}}', 200);
          }
          if (request.url.path.endsWith('/sos')) {
            return http.Response('{"data":{"id":99,"status":"received"}}', 201);
          }
          if (request.url.path.endsWith('/sos')) {
            return http.Response(
              '{"data":{"id":99,"status":"received"},"replayed":false}',
              201,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.url.path.contains('/me/tracker')) {
            return http.Response(
              '{"status":"success","data":{"identity":{"name":"Zara Anselma"},"group":{"code":"AGR8598"},"last_location":{"latitude":21.4225,"longitude":39.8262}}}',
              200,
            );
          }
          if (request.url.path.contains('/me/muthawwif')) {
            return http.Response(
              '{"data":{"id":2,"name":"Ust. Ahmad Fauzi","phone":"081234567890"}}',
              200,
            );
          }
          if (request.url.path.contains('/me/muthawwif/contact')) {
            return http.Response(
              '{"status":"success","data":{"name":"Ust. Ahmad Fauzi","phone":"081234567890"}}',
              200,
            );
          }
          return http.Response('{"status":"error","message":"Not found"}', 404);
        }),
      ),
    );
  });

  Widget createWidgetUnderTest(Widget child) {
    return MaterialApp(
      home: child,
    );
  }

  void setupScreen(WidgetTester tester) {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  group('Maps UI UX Tests', () {
    testWidgets('Renders MapsPage in normal state with all controls', (tester) async {
      setupScreen(tester);

      await tester.pumpWidget(createWidgetUnderTest(MapsPage(api: fakeApi)));
      await tester.pump(const Duration(milliseconds: 300));

      // Verifikasi komponen peta & header
      expect(find.byType(MapsCanvasView), findsOneWidget);
      expect(find.text('Hi, Zara'), findsOneWidget);
      expect(find.text('Menunggu lokasi'), findsOneWidget);
      expect(find.text('Check In'), findsOneWidget);
      expect(find.text('SOS'), findsOneWidget);

      // Verifikasi tombol island + label teksnya (UX-12)
      expect(find.byIcon(Icons.groups_rounded), findsOneWidget);
      expect(find.byIcon(Icons.person_outline), findsOneWidget);
      expect(find.textContaining('Lacak Mutawwif'), findsOneWidget);
      expect(find.text('Lokasi Saya'), findsOneWidget);
      // Koordinat memakai bahasa Indonesia (UX-12)
      expect(find.textContaining('Koordinat:'), findsOneWidget);
    });

    testWidgets('Tapping Check In triggers location API and shows feedback', (tester) async {
      setupScreen(tester);

      await tester.pumpWidget(createWidgetUnderTest(MapsPage(api: fakeApi)));
      await tester.pump(const Duration(milliseconds: 300));

      // Tap Check In
      final checkInBtn = find.text('Check In');
      expect(checkInBtn, findsOneWidget);
      await tester.tap(checkInBtn);
      await tester.pump(const Duration(milliseconds: 500));

      // Cek SnackBar muncul
      expect(find.textContaining('Check In berhasil dicatat'), findsOneWidget);
    });

    testWidgets('SOS flow: Triggering activates countdown timer and can be cancelled', (tester) async {
      setupScreen(tester);

      await tester.pumpWidget(createWidgetUnderTest(MapsPage(api: fakeApi)));
      await tester.pump(const Duration(milliseconds: 300));

      // Tap SOS → konfirmasi dulu (PRD S4), belum ada permintaan sebelum dikonfirmasi.
      final sosBtn = find.text('SOS');
      expect(sosBtn, findsOneWidget);
      await tester.tap(sosBtn);
      await tester.pumpAndSettle();
      expect(find.text('Kirim panggilan darurat?'), findsOneWidget);
      await tester.tap(find.text('Kirim SOS'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Banner SOS muncul
      expect(find.text('SOS TERKIRIM'), findsOneWidget);
      expect(find.textContaining('SOS', findRichText: true), findsWidgets);

      // Majukan waktu 3 detik
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('00:03'), findsOneWidget);

      // Batalkan SOS — harus dikonfirmasi dulu (UX-12).
      final cancelBtn = find.text('Batalkan');
      expect(cancelBtn, findsOneWidget);
      await tester.tap(cancelBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Batalkan panggilan darurat?'), findsOneWidget);
      // Batal di dialog: SOS tetap aktif.
      await tester.tap(find.text('Lanjutkan SOS'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('SOS TERKIRIM'), findsOneWidget);

      await tester.tap(find.text('Batalkan'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Ya, Batalkan'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Mode SOS dinonaktifkan
      expect(find.text('SOS TERKIRIM'), findsNothing);
      expect(find.text('SOS'), findsOneWidget);
      expect(find.textContaining('Panggilan Darurat Dibatalkan'), findsOneWidget);
    });

    testWidgets('SOS gagal terkirim: banner jujur BELUM TERKIRIM dan bisa dicoba lagi',
        (tester) async {
      setupScreen(tester);
      final offlineApi = TravelApi(
        ApiClient(
          baseUrl: 'http://test.local/api',
          httpClient: MockClient((request) async {
            if (request.url.path.contains('/me/location')) {
              return http.Response('{"data":{"id":1}}', 200);
            }
            if (request.url.path.contains('/me/tracker')) {
              return http.Response(
                '{"data":{"identity":{"name":"Zara"},"group":{"code":"A"},"last_location":{"latitude":21.4,"longitude":39.8}}}',
                200,
              );
            }
            if (request.url.path.endsWith('/sos')) {
              return http.Response('{"message":"offline"}', 503);
            }
            return http.Response('{}', 404);
          }),
        ),
      );

      await tester.pumpWidget(createWidgetUnderTest(MapsPage(api: offlineApi)));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('SOS'));
      await tester.pumpAndSettle();
      // PRD S4: konfirmasi dulu sebelum kirim.
      expect(find.text('Kirim panggilan darurat?'), findsOneWidget);
      await tester.tap(find.text('Kirim SOS'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.text('BELUM TERKIRIM'), findsOneWidget);
      expect(find.text('SOS tersimpan di perangkat'), findsOneWidget);
      expect(find.textContaining('Ketuk SOS lagi'), findsWidgets);
      expect(find.text('SOS TERKIRIM'), findsNothing);
    });

    testWidgets('Tapping Right Island Button opens MapsMyLocationSheet with toggle', (tester) async {
      setupScreen(tester);

      await tester.pumpWidget(createWidgetUnderTest(MapsPage(api: fakeApi)));
      await tester.pump(const Duration(milliseconds: 300));

      // Tap tombol lokasi saya di island
      await tester.tap(find.byIcon(Icons.person_outline));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      // Verifikasi bottom sheet terbuka
      expect(find.byType(MapsMyLocationSheet), findsOneWidget);
      expect(find.text('Lokasi Saya'), findsWidgets);
      expect(find.text('Bagikan ke Rombongan'), findsOneWidget);
      expect(find.text('Dibagikan dari'), findsOneWidget);
      expect(find.byType(Switch), findsOneWidget);

      // Toggle switch berbagi lokasi
      await tester.tap(find.byType(Switch));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      expect(find.textContaining('Berbagi lokasi ke rombongan dinonaktifkan'), findsOneWidget);
    });

    testWidgets('Tapping Left Island Button navigates to MapsTrackMuthawwifView', (tester) async {
      setupScreen(tester);

      await tester.pumpWidget(createWidgetUnderTest(MapsPage(api: fakeApi)));
      await tester.pump(const Duration(milliseconds: 300));

      // Tap tombol Lacak Mutawwif di island
      await tester.tap(find.byIcon(Icons.groups_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));

      // Verifikasi halaman Lacak Mutawwif
      expect(find.byType(MapsTrackMuthawwifView), findsOneWidget);
      expect(find.text('Lacak Mutawwif'), findsOneWidget);
      expect(find.text('Ust. Ahmad Fauzi'), findsOneWidget);
      expect(find.text('Lokasi muthawwif belum tersedia'), findsOneWidget);

      // Tap Hubungi: aplikasi telepon benar-benar dibuka dengan nomor muthawwif.
      final opened = <Uri>[];
      ExternalLauncher.open = (uri, mode) async {
        opened.add(uri);
        return true;
      };
      addTearDown(ExternalLauncher.reset);
      await tester.tap(find.text('Hubungi'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(opened.map((uri) => uri.scheme), ['tel']);

      // Hapus SnackBar saat ini agar tidak menghalangi tombol Petunjuk Arah
      ScaffoldMessenger.of(tester.element(find.byType(MapsTrackMuthawwifView))).removeCurrentSnackBar();
      await tester.pump();

      // Tap Petunjuk Arah — tanpa koordinat muthawwif, UI harus jujur
      // menyatakan rute belum tersedia (bukan jarak contoh).
      await tester.tap(find.text('Petunjuk Arah'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining('Rute belum tersedia'), findsOneWidget);
    });

    testWidgets('Tidak menampilkan marker Muthawwif palsu tanpa data tracker', (tester) async {
      setupScreen(tester);

      await tester.pumpWidget(createWidgetUnderTest(MapsPage(api: fakeApi)));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Mutawaf'), findsNothing);
      expect(find.byType(MapsTrackMuthawwifView), findsNothing);
    });

    testWidgets('intent SOS dari restart TIDAK dikirim otomatis; minta konfirmasi',
        (tester) async {
      setupScreen(tester);
      final posts = <String>[];
      final api = TravelApi(
        ApiClient(
          baseUrl: 'http://test.local/api',
          httpClient: MockClient((request) async {
            if (request.url.path.contains('/me/location')) {
              return http.Response('{"data":{"id":1}}', 200);
            }
            if (request.url.path.contains('/me/tracker')) {
              return http.Response(
                '{"data":{"identity":{"name":"Zara"},"group":{"code":"A"},"last_location":{"latitude":21.4,"longitude":39.8}}}',
                200,
              );
            }
            if (request.url.path.endsWith('/sos')) {
              posts.add(request.headers['Idempotency-Key'] ?? '');
              return http.Response(
                '{"data":{"id":5,"status":"received"},"replayed":false}',
                201,
              );
            }
            return http.Response('{}', 404);
          }),
        ),
      );
      api.client.token = 'test-token';
      TravelApi.currentUser = AppUser(
        id: 3,
        name: 'Zara Anselma',
        email: 'zara@test',
        isAdmin: false,
      );
      final store = SosIntentStore();
      store.save(SosIntent(
        key: 'sos-pending-restart',
        payload: const {
          'message': 'SOS lama',
          'location': {'latitude': -6.2, 'longitude': 106.8},
        },
        userId: 3,
        createdAt: DateTime.now().toUtc().subtract(const Duration(minutes: 2)),
      ));

      await tester.pumpWidget(createWidgetUnderTest(MapsPage(api: api)));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(find.text('SOS belum terkonfirmasi terkirim'), findsOneWidget);
      expect(posts, isEmpty); // belum ada request sebelum pengguna memilih

      await tester.tap(find.text('Abaikan'));
      await tester.pumpAndSettle();
      expect(posts, isEmpty);
      expect(store.load(3), isNull);
    });

    testWidgets('konfirmasi Kirim ulang mengirim key+payload lama', (tester) async {
      setupScreen(tester);
      final keys = <String>[];
      final bodies = <String>[];
      final api = TravelApi(
        ApiClient(
          baseUrl: 'http://test.local/api',
          httpClient: MockClient((request) async {
            if (request.url.path.contains('/me/location')) {
              return http.Response('{"data":{"id":1}}', 200);
            }
            if (request.url.path.contains('/me/tracker')) {
              return http.Response(
                '{"data":{"identity":{"name":"Zara"},"group":{"code":"A"},"last_location":{"latitude":21.4,"longitude":39.8}}}',
                200,
              );
            }
            if (request.url.path.endsWith('/sos')) {
              keys.add(request.headers['Idempotency-Key'] ?? '');
              bodies.add(request.body);
              return http.Response(
                '{"data":{"id":5,"status":"received"},"replayed":true}',
                200,
              );
            }
            return http.Response('{}', 404);
          }),
        ),
      );
      api.client.token = 'test-token';
      TravelApi.currentUser = AppUser(
        id: 3,
        name: 'Zara Anselma',
        email: 'zara@test',
        isAdmin: false,
      );
      final store = SosIntentStore();
      store.save(SosIntent(
        key: 'sos-pending-restart-2',
        payload: const {
          'message': 'SOS lama',
          'location': {'latitude': -6.2, 'longitude': 106.8},
        },
        userId: 3,
        createdAt: DateTime.now().toUtc().subtract(const Duration(minutes: 2)),
      ));

      await tester.pumpWidget(createWidgetUnderTest(MapsPage(api: api)));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kirim ulang SOS'));
      await tester.pumpAndSettle();

      expect(keys, ['sos-pending-restart-2']);
      expect(bodies.single, contains('SOS lama'));
      expect(find.textContaining('sudah pernah diterima server'), findsOneWidget);
      expect(store.load(3), isNull);
    });
  });
}

