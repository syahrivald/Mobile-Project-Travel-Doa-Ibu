import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/main.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';

void main() {
  testWidgets('menampilkan paket dari API', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(414, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final mock = MockClient((request) async {
      if (request.url.path.endsWith('/packages/bali')) {
        return http.Response(
          '{"data": {"id": 1, "name": "Paket Bali 4D3N", "slug": "bali", "formatted_price": "Rp 3.500.000", "starting_price": 3500000, "duration": "4 Hari"}}',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      // Beranda juga meminta kategori/testimoni; hanya paket yang diuji di sini.
      if (!request.url.path.endsWith('/packages')) {
        return http.Response('{"data": []}', 200, headers: {'content-type': 'application/json'});
      }
      return http.Response(
        jsonEncode({
          'data': [
            {'id': 1, 'name': 'Paket Bali 4D3N', 'slug': 'bali', 'formatted_price': 'Rp 3.500.000', 'duration': '4 Hari'},
          ],
          'meta': {'current_page': 1, 'last_page': 1, 'total': 1},
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    await tester.pumpWidget(MyApp(api: TravelApi(ApiClient(httpClient: mock, baseUrl: 'http://test/api/v1'))));
    await tester.pumpAndSettle();
    // Halaman awal tidak memuat paket; paket tampil setelah masuk sebagai tamu.
    expect(find.text('Paket Bali 4D3N'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('explore_as_guest')));
    await tester.pumpAndSettle();

    expect(find.text('Paket Bali 4D3N'), findsWidgets);
    await tester.tap(find.text('Paket Bali 4D3N').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('3.500.000'), findsWidgets);
  });

  test('error validasi 422 diubah menjadi ApiException', () async {
    final mock = MockClient((_) async => http.Response(
          jsonEncode({
            'message': 'Format nomor WhatsApp tidak valid.',
            'errors': {'whatsapp': ['Format nomor WhatsApp tidak valid.']},
          }),
          422,
        ));
    final api = TravelApi(ApiClient(httpClient: mock, baseUrl: 'http://test/api/v1'));

    expect(
      () => api.submitContact(name: 'A', whatsapp: '123', email: 'a@b.c', subject: 's', message: 'm'),
      throwsA(isA<ApiException>()
          .having((e) => e.statusCode, 'statusCode', 422)
          .having((e) => e.errors['whatsapp'], 'errors', isNotEmpty)),
    );
  });
}
