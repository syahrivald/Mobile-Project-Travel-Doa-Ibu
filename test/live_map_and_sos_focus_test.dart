import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/core/external_launcher.dart';
import 'package:mobile_project_doa_ibu/core/storage/app_storage.dart';
import 'package:mobile_project_doa_ibu/models/admin_tracking_models.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/admin_maps_page.dart';

/// Peta admin memperbarui posisi sendiri dan SOS selalu menunjuk pelapornya.
void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  tearDownAll(() => GoogleFonts.config.allowRuntimeFetching = true);

  late double latitude;
  late bool trackerDown;
  late int trackerCalls;

  setUp(() {
    AppStorage.instance.clear();
    TravelApi.currentUser = null;
    latitude = 21.4225;
    trackerDown = false;
    trackerCalls = 0;
  });
  tearDown(ExternalLauncher.reset);

  TravelApi api() => TravelApi(ApiClient(
        baseUrl: 'http://test/api/v1',
        httpClient: MockClient((request) async {
          final path = request.url.path;
          Object body = {'data': <Object>[]};
          if (path.endsWith('/admin/departure-groups')) {
            body = {
              'data': [
                {
                  'id': 1,
                  'name': 'AGR-12',
                  'members_count': 1,
                  'package': {'name': 'Umrah Desember'},
                  'muthawwif': {'id': 9, 'name': 'Ust. Ahmad', 'phone': '081200000011'},
                },
              ],
            };
          } else if (path.endsWith('/departure-groups/1/tracker')) {
            trackerCalls++;
            if (trackerDown) return http.Response('{"message":"Server sibuk"}', 503);
            body = {
              'data': {
                'members': [
                  {
                    'identity': {'id': 51, 'name': 'Siti Aminah', 'phone': '081200000051'},
                    'last_location': {
                      'latitude': latitude,
                      'longitude': 39.8262,
                      'recorded_at': DateTime.now().toIso8601String(),
                    },
                  },
                ],
              },
            };
          }
          return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
        }),
      ));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(414, 896);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  final alert = AdminSosAlert.fromJson({
    'id': 7,
    'status': 'received',
    'reporter': {'id': 99, 'name': 'Budi Pelapor', 'phone': '081200000099'},
    'group': {'departure_group': 'Grup Lain'},
    'location': {'available': true, 'latitude': 21.41, 'longitude': 39.81},
  });

  testWidgets('posisi disegarkan berkala; berhenti saat tab lain dibuka', (tester) async {
    phone(tester);
    final client = api();
    Widget page({bool active = true}) => MaterialApp(home: AdminMapsPage(api: client, isActive: active));
    await tester.pumpWidget(page());
    await settle(tester);
    expect(trackerCalls, 1);
    await tester.pump(const Duration(seconds: 31));
    await settle(tester);
    expect(trackerCalls, 2);
    expect(find.byType(CircularProgressIndicator), findsNothing, reason: 'penyegaran tidak menutup peta');

    await tester.pumpWidget(page(active: false));
    await tester.pump(const Duration(seconds: 95));
    await settle(tester);
    expect(trackerCalls, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('gangguan server saat penyegaran tidak menghapus grup dari layar', (tester) async {
    phone(tester);
    await tester.pumpWidget(MaterialApp(home: AdminMapsPage(api: api())));
    await settle(tester);
    trackerDown = true;
    await tester.pump(const Duration(seconds: 31));
    await settle(tester);
    expect(find.textContaining('gagal dimuat'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('SOS dari jemaah yang belum terlacak menunjuk pelapor, bukan jemaah lain', (tester) async {
    phone(tester);
    final client = api();
    Widget page(int request) => MaterialApp(
          home: AdminMapsPage(api: client, focusAlert: request == 0 ? null : alert, focusRequest: request),
        );
    await tester.pumpWidget(page(0));
    await settle(tester);
    await tester.pumpWidget(page(1));
    await settle(tester);
    expect(find.textContaining('Budi Pelapor'), findsWidgets);
    expect(find.textContaining('Siti Aminah'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
