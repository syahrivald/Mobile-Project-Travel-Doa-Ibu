import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/services/location_tracking_service.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/maps_page.dart';

TravelApi _apiWithTracker(Map<String, dynamic>? lastLocation, {String? locationState}) {
  return TravelApi(
    ApiClient(
      baseUrl: 'http://test.local/api',
      httpClient: MockClient((request) async {
        if (request.url.path.contains('/me/tracker')) {
          final data = <String, dynamic>{
            'identity': {'name': 'Zara Anselma'},
            'group': {'id': 1, 'code': 'AGR8598'},
            'members': [
              {'identity': {'name': 'Budi'}},
            ],
          };
          if (lastLocation != null) data['last_location'] = lastLocation;
          if (locationState != null) {
            data['location_status'] = {
              'state': locationState,
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            };
          }
          return http.Response(
            jsonEncode({'status': 'success', 'data': data}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.contains('/me/muthawwif')) {
          return http.Response(
            '{"data":{"id":2,"name":"Ust. Ahmad Fauzi","phone":"081234567890"}}',
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"status":"error"}', 404);
      }),
    ),
  );
}

Position _position(double latitude, double longitude) => Position(
  latitude: latitude,
  longitude: longitude,
  timestamp: DateTime.now(),
  accuracy: 5,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

void _setScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<void> _pumpMapsPage(WidgetTester tester, TravelApi api) async {
  await tester.pumpWidget(MaterialApp(home: MapsPage(api: api)));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    LocationTrackingService.instance.lastPosition.value = null;
  });

  testWidgets('kartu menampilkan koordinat payload, bukan GPS perangkat', (
    tester,
  ) async {
    _setScreen(tester);
    final api = _apiWithTracker(const {
      'latitude': 21.4225,
      'longitude': 39.8262,
      'updated_at': '2026-12-01T00:00:00Z',
    });

    await _pumpMapsPage(tester, api);

    expect(find.text('Coordinates: 21.4225 N, 39.8262 E'), findsOneWidget);

    // Simulasikan GPS perangkat di belahan dunia lain. Nilai ini pernah
    // muncul di UI sebagai 39.2373° N, -123.1500° E (D-06).
    LocationTrackingService.instance.lastPosition.value = _position(
      39.2373,
      -123.1500,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Coordinates: 21.4225 N, 39.8262 E'), findsOneWidget);
    expect(find.textContaining('39.2373'), findsNothing);
    expect(find.textContaining('-123.1500'), findsNothing);
    expect(find.textContaining('123.1500'), findsNothing);
  });

  testWidgets('koordinat negatif ditampilkan dengan hemisphere S/W', (
    tester,
  ) async {
    _setScreen(tester);
    final api = _apiWithTracker(const {
      'latitude': -6.2088,
      'longitude': -106.8456,
    });

    await _pumpMapsPage(tester, api);

    expect(find.text('Coordinates: 6.2088 S, 106.8456 W'), findsOneWidget);
  });

  testWidgets('tanpa last_location kartu menampilkan Belum diketahui', (
    tester,
  ) async {
    _setScreen(tester);

    await _pumpMapsPage(tester, _apiWithTracker(null));

    expect(find.text('Coordinates: Belum diketahui'), findsOneWidget);
    expect(find.textContaining('21.4225'), findsNothing);
  });

  testWidgets('izin ditolak: koordinat terakhir disembunyikan, status tidak tersedia', (
    tester,
  ) async {
    _setScreen(tester);
    final api = _apiWithTracker(
      const {
        'latitude': 21.4225,
        'longitude': 39.8262,
        'updated_at': '2026-12-01T00:00:00Z',
      },
      locationState: 'permission_denied',
    );

    await _pumpMapsPage(tester, api);

    expect(find.text('Izin lokasi ditolak'), findsOneWidget);
    expect(find.text('Lokasi tidak tersedia'), findsOneWidget);
    expect(find.textContaining('Coordinates:'), findsNothing);
    expect(find.byKey(const Key('location-permission-action')), findsOneWidget);
  });

  testWidgets('GPS nonaktif: tampil status dan ajakan mengaktifkan GPS', (
    tester,
  ) async {
    _setScreen(tester);
    final api = _apiWithTracker(
      const {
        'latitude': 21.4225,
        'longitude': 39.8262,
        'updated_at': '2026-12-01T00:00:00Z',
      },
      locationState: 'gps_disabled',
    );

    await _pumpMapsPage(tester, api);

    expect(find.text('GPS nonaktif'), findsOneWidget);
    expect(find.byKey(const Key('location-gps-action')), findsOneWidget);
    expect(find.text('Aktifkan GPS'), findsOneWidget);
  });
}
