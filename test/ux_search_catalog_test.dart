import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/homepage_jemaah.dart';

/// UX-17: pencarian di beranda + kartu katalog menampilkan harga & durasi.
void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });
  tearDownAll(() {
    GoogleFonts.config.allowRuntimeFetching = true;
  });

  TravelApi api() => TravelApi(ApiClient(
        baseUrl: 'http://test/api/v1',
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/packages')) {
            return http.Response(
              jsonEncode({
                'data': [
                  {
                    'id': 1,
                    'name': 'Paket Umrah Reguler 12 Hari',
                    'slug': 'paket-umrah-reguler',
                    'formatted_price': 'Rp 28.500.000',
                    'duration': '12 Hari',
                    'excerpt': 'Umrah nyaman',
                    'category': {'id': 9, 'name': 'Paket Umrah', 'slug': 'paket-umrah'},
                  },
                  {
                    'id': 2,
                    'name': 'Paket Liburan Bali 4 Hari',
                    'slug': 'paket-bali',
                    'formatted_price': 'Rp 3.500.000',
                    'duration': '4 Hari 3 Malam',
                    'excerpt': 'Liburan keluarga',
                    'category': {'id': 1, 'name': 'Wisata Domestik', 'slug': 'wisata-domestik'},
                  },
                ],
                'meta': {'current_page': 1, 'last_page': 1, 'total': 2},
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.url.path.endsWith('/categories')) {
            return http.Response(
              jsonEncode({
                'data': [
                  {'id': 1, 'name': 'Wisata Domestik', 'slug': 'wisata-domestik'},
                  {'id': 9, 'name': 'Paket Umrah', 'slug': 'paket-umrah'},
                ],
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(jsonEncode({'data': []}), 200, headers: {'content-type': 'application/json'});
        }),
      ));

  testWidgets('kartu katalog menampilkan harga & durasi, beranda punya kolom cari', (tester) async {
    tester.view.physicalSize = const Size(414, 896);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: HomepageJemaah(api: api()))));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('home-search-field')), findsOneWidget);
    expect(find.textContaining('Rp 28.500.000 · 12 Hari'), findsOneWidget);
    expect(find.textContaining('Rp 3.500.000 · 4 Hari 3 Malam'), findsOneWidget);
  });

  testWidgets('mengetik kata kunci menyaring kartu (mis. "bali")', (tester) async {
    tester.view.physicalSize = const Size(414, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: HomepageJemaah(api: api()))));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('home-search-field')), 'bali');
    await tester.pumpAndSettle();

    expect(find.text('Paket Liburan Bali 4 Hari'), findsOneWidget);
    expect(find.text('Paket Umrah Reguler 12 Hari'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
