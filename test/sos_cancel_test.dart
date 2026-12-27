import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/core/storage/app_storage.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/maps_page.dart';

/// BUG-038: tombol "Batalkan" pada kartu SOS hanya membersihkan state lokal dan
/// menampilkan snackbar sukses — laporan tetap `received` di server (muncul
/// sebagai SOS aktif di muthawwif/admin). Tes ini memastikan pembatalan
/// memanggil `POST /me/sos/cancel`, menampilkan status baru dari server, dan
/// TIDAK mengklaim berhasil bila server menolak.
void main() {
  setUp(() {
    TravelApi.currentUser = null;
    AppStorage.instance.clear();
  });

  const trackerBody = {
    'status': 'success',
    'data': {
      'identity': {'name': 'Zara Anselma Putri'},
      'group': {'id': 5, 'code': 'Rombongan QA'},
      'last_location': {'latitude': 21.4225, 'longitude': 39.8262},
    },
  };

  ({TravelApi api, List<String> calls}) buildApi({
    required int cancelStatus,
    String cancelBody = '{"message":"Panggilan darurat dibatalkan.","data":{"id":13,"status":"resolved","status_label":"Selesai"}}',
  }) {
    final calls = <String>[];
    final api = TravelApi(ApiClient(
      baseUrl: 'http://test.local/api',
      httpClient: MockClient((request) async {
        final path = request.url.path;
        calls.add('${request.method} $path');
        if (path.endsWith('/me/sos/cancel')) {
          return http.Response(cancelBody, cancelStatus, headers: {'content-type': 'application/json'});
        }
        if (path.contains('/me/tracker')) {
          return http.Response(jsonEncode(trackerBody), 200, headers: {'content-type': 'application/json'});
        }
        if (path.contains('/me/location')) {
          return http.Response('{"data":{"id":1}}', 200, headers: {'content-type': 'application/json'});
        }
        if (path.endsWith('/sos')) {
          return http.Response('{"data":{"id":13,"status":"received"}}', 201, headers: {'content-type': 'application/json'});
        }
        if (path.contains('/me/muthawwif')) {
          return http.Response('{"data":{"id":2,"name":"Ust. Felix"}}', 200, headers: {'content-type': 'application/json'});
        }
        return http.Response('{"data":[]}', 200, headers: {'content-type': 'application/json'});
      }),
    ));
    return (api: api, calls: calls);
  }

  Future<void> pumpMaps(WidgetTester tester, TravelApi api) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: MapsPage(api: api)));
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> sendSos(WidgetTester tester) async {
    await tester.tap(find.text('SOS'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kirim SOS'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Menunggu respon muthawwif'), findsOneWidget);
  }

  Future<void> cancelSos(WidgetTester tester) async {
    // Timer SOS berdetak tiap detik → pumpAndSettle tidak akan pernah selesai.
    await tester.tap(find.text('Batalkan'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Ya, Batalkan'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('Batalkan SOS memanggil POST /me/sos/cancel dan menampilkan status server',
      (tester) async {
    final harness = buildApi(cancelStatus: 200);
    await pumpMaps(tester, harness.api);
    await sendSos(tester);

    await cancelSos(tester);

    expect(harness.calls.where((c) => c == 'POST /api/me/sos/cancel').length, 1,
        reason: 'pembatalan wajib dikirim ke server');
    expect(find.textContaining('Panggilan Darurat Dibatalkan. Status di server: Selesai.'), findsOneWidget);
    // Kartu SOS aktif hilang, top bar normal kembali.
    expect(find.text('Menunggu respon muthawwif'), findsNothing);
    expect(find.textContaining('Lacak Mutawwif'), findsOneWidget);
  });

  testWidgets('Server 500: SOS tetap aktif, pesan gangguan, tombol bisa dicoba lagi', (tester) async {
    final harness = buildApi(cancelStatus: 500, cancelBody: '{"message":"Server Error"}');
    await pumpMaps(tester, harness.api);
    await sendSos(tester);

    await cancelSos(tester);

    expect(harness.calls.where((c) => c == 'POST /api/me/sos/cancel').length, 1);
    expect(find.textContaining('Server sedang bermasalah (500). SOS masih aktif'), findsOneWidget);
    expect(find.text('SOS aktif'), findsOneWidget, reason: 'SOS tidak boleh dianggap batal');
    expect(find.text('Batalkan'), findsOneWidget, reason: 'harus ada jalan coba lagi');
  });

  testWidgets('Token kedaluwarsa (401): pesan sesi berakhir, SOS tetap aktif', (tester) async {
    final harness = buildApi(cancelStatus: 401, cancelBody: '{"message":"Unauthenticated."}');
    await pumpMaps(tester, harness.api);
    await sendSos(tester);

    await cancelSos(tester);

    expect(find.textContaining('Sesi Anda berakhir. Silakan masuk kembali'), findsOneWidget);
    expect(find.text('SOS aktif'), findsOneWidget);
  });

  testWidgets('Server 429: pesan rate-limit server dipakai apa adanya, SOS tetap aktif', (tester) async {
    final harness = buildApi(
      cancelStatus: 429,
      cancelBody: '{"message":"Terlalu banyak percobaan. Coba lagi dalam 1 menit."}',
    );
    await pumpMaps(tester, harness.api);
    await sendSos(tester);

    await cancelSos(tester);

    expect(find.textContaining('Terlalu banyak percobaan. Coba lagi dalam 1 menit.'), findsOneWidget);
    expect(find.text('SOS aktif'), findsOneWidget);
  });

  testWidgets('Tidak ada SOS aktif di server (data null): state lokal dibersihkan + pesan server',
      (tester) async {
    final harness = buildApi(
      cancelStatus: 200,
      cancelBody: '{"message":"Tidak ada SOS aktif untuk dibatalkan.","data":null}',
    );
    await pumpMaps(tester, harness.api);
    await sendSos(tester);

    await cancelSos(tester);

    expect(find.textContaining('Tidak ada SOS aktif untuk dibatalkan.'), findsOneWidget);
    expect(find.text('SOS aktif'), findsNothing);
  });

  test('sosCancelErrorMessage memetakan sebab tanpa mengklaim berhasil', () {
    expect(
      sosCancelErrorMessage(ApiException('Tidak dapat terhubung ke server.', statusCode: null)),
      contains('Tidak dapat terhubung ke server'),
    );
    expect(sosCancelErrorMessage(ApiException('Unauthenticated.', statusCode: 401)),
        contains('Sesi Anda berakhir'));
    expect(sosCancelErrorMessage(ApiException('Terlalu banyak percobaan. Coba lagi dalam 3 menit.', statusCode: 429)),
        'Terlalu banyak percobaan. Coba lagi dalam 3 menit.');
    expect(sosCancelErrorMessage(ApiException('Terjadi kesalahan (500).', statusCode: 500)),
        contains('Server sedang bermasalah (500)'));
    expect(sosCancelErrorMessage(ApiException('Server tidak merespons. Coba lagi.', statusCode: null)),
        contains('Server tidak merespons'));
  });
}
