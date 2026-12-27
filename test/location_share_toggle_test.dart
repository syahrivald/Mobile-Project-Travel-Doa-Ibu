import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/core/storage/app_storage.dart';
import 'package:mobile_project_doa_ibu/services/location_tracking_service.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/maps_my_location_sheet.dart';

/// BUG-041: pengalih "Bagikan ke Rombongan" mengirim `state=available` saat
/// dinyalakan. Server dulu menolaknya (422) dan aplikasi menelan error lalu
/// tetap menampilkan snackbar sukses. Sekarang: state tersimpan di server, dan
/// kegagalan mengembalikan sakelar ke posisi semula + pesan sebabnya.
void main() {
  setUp(() {
    AppStorage.instance.clear();
    LocationTrackingService.instance.setSharingEnabled(true);
  });

  ({TravelApi api, List<String> calls}) buildApi({required int statusCode}) {
    final calls = <String>[];
    final api = TravelApi(ApiClient(
      baseUrl: 'http://test.local/api',
      httpClient: MockClient((request) async {
        calls.add('${request.method} ${request.url.path}${request.body.isEmpty ? '' : ' ${request.body}'}');
        if (request.url.path.contains('/me/location/status')) {
          if (statusCode == 201 || statusCode == 200) {
            return http.Response('{"data":{"state":"available"}}', 201,
                headers: {'content-type': 'application/json'});
          }
          return http.Response('{"message":"Terjadi gangguan pada server ($statusCode)."}', statusCode,
              headers: {'content-type': 'application/json'});
        }
        if (request.url.path.contains('/me/tracker')) {
          return http.Response(
            '{"data":{"identity":{"name":"Zara"},"group":{"id":5},"location_status":{"state":"gps_disabled"}}}',
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"data":[]}', 200, headers: {'content-type': 'application/json'});
      }),
    ));
    return (api: api, calls: calls);
  }

  Future<void> pumpSheet(WidgetTester tester, TravelApi api) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MapsMyLocationSheet(
          api: api,
          address: 'Bandung',
          coordinates: '-6.914744, 107.609810',
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('menyalakan berbagi mengirim state=available dan server menerima', (tester) async {
    final harness = buildApi(statusCode: 201);
    await pumpSheet(tester, harness.api);

    // Awalnya server melaporkan gps_disabled → sakelar mati.
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    expect(LocationTrackingService.instance.sharingEnabled, isFalse,
        reason: 'status server gps_disabled harus menghentikan reporter lokasi');

    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(
      harness.calls.any((c) => c.contains('/me/location/status') && c.contains('"state":"available"')),
      isTrue,
      reason: 'state=available harus dikirim, bukan ditebak',
    );
    expect(find.text('Lokasi Anda sekarang dibagikan ke Rombongan & Mutawwif.'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    expect(LocationTrackingService.instance.sharingEnabled, isTrue,
        reason: 'menyalakan berbagi harus melanjutkan reporter lokasi');
  });

  testWidgets('server 503: sakelar kembali mati, pesan gangguan, bukan sukses palsu', (tester) async {
    final harness = buildApi(statusCode: 503);
    await pumpSheet(tester, harness.api);

    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.textContaining('Server sedang bermasalah (503). Menyalakan berbagi lokasi belum tersimpan'),
        findsOneWidget);
    expect(find.text('Lokasi Anda sekarang dibagikan ke Rombongan & Mutawwif.'), findsNothing);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse,
        reason: 'toggle harus kembali ke posisi semula saat gagal');
  });

  testWidgets('token kedaluwarsa (401): pesan sesi berakhir dan sakelar kembali', (tester) async {
    final harness = buildApi(statusCode: 401);
    await pumpSheet(tester, harness.api);

    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.textContaining('Sesi Anda berakhir. Silakan masuk kembali'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
  });

  test('locationShareErrorMessage membedakan sebab', () {
    expect(locationShareErrorMessage(ApiException('x', statusCode: 401), turningOn: true),
        contains('Sesi Anda berakhir'));
    expect(locationShareErrorMessage(ApiException('Terlalu banyak percobaan. Coba lagi dalam 2 menit.', statusCode: 429), turningOn: false),
        'Terlalu banyak percobaan. Coba lagi dalam 2 menit.');
    expect(locationShareErrorMessage(ApiException('Terjadi kesalahan (500).', statusCode: 500), turningOn: false),
        contains('Server sedang bermasalah (500)'));
    expect(locationShareErrorMessage(ApiException('Tidak dapat terhubung ke server.', statusCode: null), turningOn: true),
        contains('Tidak dapat terhubung ke server'));
  });
}
