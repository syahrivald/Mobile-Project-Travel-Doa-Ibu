import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/core/storage/app_storage.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/maps_page.dart';

/// UX-12: Check In nonaktif tanpa grup/lokasi, label tombol island, dan copy
/// SOS tidak kehilangan subjek saat muthawwif belum ditugaskan.
void main() {
  setUp(() {
    TravelApi.currentUser = null;
    AppStorage.instance.clear();
  });

  TravelApi buildApi({required bool hasGroup, required bool hasMuthawwif}) {
    return TravelApi(ApiClient(
      baseUrl: 'http://test.local/api',
      httpClient: MockClient((request) async {
        final path = request.url.path;
        if (path.contains('/me/location')) {
          return http.Response('{"data":{"id":1}}', 200, headers: {'content-type': 'application/json'});
        }
        if (path.endsWith('/sos')) {
          return http.Response(jsonEncode({'data': {'id': 99, 'status': 'received'}}), 201,
              headers: {'content-type': 'application/json'});
        }
        if (path.contains('/me/tracker')) {
          return http.Response(
            jsonEncode({
              'status': 'success',
              'data': {
                'identity': {'name': 'Nadia'},
                if (hasGroup) 'group': {'code': 'Rombongan A'},
                'last_location': {'latitude': 21.4225, 'longitude': 39.8262},
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (path.contains('/me/muthawwif')) {
          if (hasMuthawwif) {
            return http.Response(jsonEncode({'data': {'id': 2, 'name': 'Ust. Felix'}}), 200,
                headers: {'content-type': 'application/json'});
          }
          return http.Response('{"data":null}', 404, headers: {'content-type': 'application/json'});
        }
        return http.Response('{"data":[]}', 200, headers: {'content-type': 'application/json'});
      }),
    ));
  }

  Future<void> pumpMaps(WidgetTester tester, TravelApi api) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: MapsPage(api: api)));
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('tanpa grup: Check In nonaktif (onTap null)', (tester) async {
    await pumpMaps(tester, buildApi(hasGroup: false, hasMuthawwif: false));

    final checkIn = find.text('Check In');
    expect(checkIn, findsOneWidget);
    final inkWell = tester.widget<InkWell>(
      find.ancestor(of: checkIn, matching: find.byType(InkWell)).first,
    );
    expect(inkWell.onTap, isNull, reason: 'Check In harus nonaktif tanpa grup/lokasi');
    // Label tombol island terbaca.
    expect(find.textContaining('Lacak Mutawwif'), findsOneWidget);
    expect(find.text('Lokasi Saya'), findsOneWidget);
    // "Belum ada grup" tidak diulang di banner terpisah.
    expect(find.text('Belum ada grup'), findsWidgets);
    expect(find.text('Data rombongan belum tersedia'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SOS tanpa muthawwif memakai subjek "Petugas travel"', (tester) async {
    await pumpMaps(tester, buildApi(hasGroup: true, hasMuthawwif: false));

    await tester.tap(find.text('SOS'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kirim SOS'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(
      find.textContaining('Petugas travel akan segera menghubungi Anda.'),
      findsOneWidget,
    );
    expect(find.textContaining('tempat. Petugas travel akan segera menghubungi Anda.'), findsOneWidget);
    expect(find.text('Menunggu respon muthawwif'), findsOneWidget);
  });
}
