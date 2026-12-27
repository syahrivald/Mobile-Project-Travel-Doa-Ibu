import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/maps_page.dart';

const _validTrackerBody = {
  'status': 'success',
  'data': {
    'identity': {'name': 'Zara Anselma'},
    'group': {'id': 1, 'code': 'AGR8598', 'name': 'Rombongan A'},
    'members': [
      {'identity': {'name': 'Budi'}},
    ],
    'last_location': {
      'latitude': 21.4225,
      'longitude': 39.8262,
      'address': 'Masjidil Haram',
    },
  },
};

http.Response _json(Object body, int statusCode) {
  return http.Response(
    jsonEncode(body),
    statusCode,
    headers: {'content-type': 'application/json'},
  );
}

/// API palsu: hanya `/me/tracker` yang bervariasi, sisanya 404.
TravelApi _buildApi(Future<http.Response> Function(http.Request) tracker) {
  return TravelApi(
    ApiClient(
      baseUrl: 'http://test.local/api/v1',
      httpClient: MockClient((request) async {
        if (request.url.path.endsWith('/me/tracker')) return tracker(request);
        return _json({'message': 'Not found'}, 404);
      }),
    ),
  );
}

Future<void> _pumpMaps(WidgetTester tester, TravelApi api) async {
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  await tester.pumpWidget(MaterialApp(home: MapsPage(api: api)));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MapsPage — state tracker FEA-9BFE', () {
    testWidgets('403 menampilkan "Tidak punya akses" tanpa tombol retry', (
      tester,
    ) async {
      final api = _buildApi((_) async => _json({'message': 'Forbidden'}, 403));

      await _pumpMaps(tester, api);

      final banner = find.byKey(const Key('tracker-state-unauthorized'));
      expect(banner, findsOneWidget);
      expect(
        find.descendant(of: banner, matching: find.text('Tidak punya akses')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('tracker-retry')), findsNothing);
      expect(find.byKey(const Key('tracker-state-error')), findsNothing);
      expect(find.byKey(const Key('tracker-state-empty')), findsNothing);
    });

    testWidgets('5xx menampilkan "Gagal memuat, coba lagi" + tombol retry', (
      tester,
    ) async {
      final api = _buildApi((_) async => _json({'message': 'Boom'}, 500));

      await _pumpMaps(tester, api);

      final banner = find.byKey(const Key('tracker-state-error'));
      expect(banner, findsOneWidget);
      expect(
        find.descendant(
          of: banner,
          matching: find.text('Gagal memuat, coba lagi'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('tracker-retry')), findsOneWidget);
      expect(find.byKey(const Key('tracker-state-unauthorized')), findsNothing);
    });

    testWidgets('gangguan jaringan menampilkan error + tombol retry', (
      tester,
    ) async {
      final api = _buildApi(
        (_) async => throw SocketException('no route to host'),
      );

      await _pumpMaps(tester, api);

      expect(find.byKey(const Key('tracker-state-error')), findsOneWidget);
      expect(find.text('Gagal memuat, coba lagi'), findsOneWidget);
      expect(find.byKey(const Key('tracker-retry')), findsOneWidget);
    });

    testWidgets('200 tanpa grup/anggota menampilkan data rombongan belum tersedia', (
      tester,
    ) async {
      final api = _buildApi(
        (_) async => _json({
          'status': 'success',
          'data': {
            'identity': {'name': 'Zara Anselma'},
          },
        }, 200),
      );

      await _pumpMaps(tester, api);

      final banner = find.byKey(const Key('tracker-state-empty'));
      expect(banner, findsOneWidget);
      expect(
        find.descendant(
          of: banner,
          matching: find.text('Data rombongan belum tersedia'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('tracker-retry')), findsNothing);
      expect(find.byKey(const Key('tracker-state-error')), findsNothing);
    });

    testWidgets('200 group id null + members kosong menampilkan data rombongan belum tersedia', (
      tester,
    ) async {
      final api = _buildApi(
        (_) async => _json({
          'status': 'success',
          'data': {
            'identity': {'name': 'Bell Cone'},
            'group': {'id': null, 'name': null},
            'members': <Object>[],
          },
        }, 200),
      );

      await _pumpMaps(tester, api);

      final banner = find.byKey(const Key('tracker-state-empty'));
      expect(banner, findsOneWidget);
      expect(
        find.descendant(
          of: banner,
          matching: find.text('Data rombongan belum tersedia'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('tracker-state-error')), findsNothing);
    });

    testWidgets('data valid menampilkan grup dan tanpa banner status', (
      tester,
    ) async {
      final api = _buildApi((_) async => _json(_validTrackerBody, 200));

      await _pumpMaps(tester, api);

      expect(find.text('Hi, Zara'), findsOneWidget);
      expect(find.textContaining('AGR8598'), findsOneWidget);
      expect(find.byKey(const Key('tracker-state-unauthorized')), findsNothing);
      expect(find.byKey(const Key('tracker-state-error')), findsNothing);
      expect(find.byKey(const Key('tracker-state-empty')), findsNothing);
      expect(find.byKey(const Key('tracker-retry')), findsNothing);
    });

    testWidgets('retry memuat ulang dan menampilkan data setelah 5xx', (
      tester,
    ) async {
      var calls = 0;
      final api = _buildApi((_) async {
        calls++;
        if (calls == 1) return _json({'message': 'Boom'}, 500);
        return _json(_validTrackerBody, 200);
      });

      await _pumpMaps(tester, api);

      expect(calls, 1);
      expect(find.byKey(const Key('tracker-retry')), findsOneWidget);

      await tester.tap(find.byKey(const Key('tracker-retry')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(calls, 2);
      expect(find.byKey(const Key('tracker-state-error')), findsNothing);
      expect(find.byKey(const Key('tracker-retry')), findsNothing);
      expect(find.textContaining('AGR8598'), findsOneWidget);
    });

    testWidgets('200 grup valid tanpa members (kontrak backend nyata) tidak menampilkan "Belum ada grup"', (
      tester,
    ) async {
      final api = _buildApi((_) async => _json({
        'status': 'success',
        'data': {
          'identity': {'id': 6, 'name': 'Zara Anselma'},
          'group': {'id': 1, 'name': 'Rombongan A'},
          'last_location': {'latitude': 21.4225, 'longitude': 39.8262},
          'location_status': {'state': 'available'},
        },
      }, 200));

      await _pumpMaps(tester, api);

      expect(find.byKey(const Key('tracker-state-empty')), findsNothing);
      expect(find.text('Hi, Zara'), findsOneWidget);
      expect(find.textContaining('Rombongan A'), findsOneWidget);
    });

    testWidgets('anggota grup dari /me/group/tracker tampil di daftar anggota', (
      tester,
    ) async {
      final api = TravelApi(
        ApiClient(
          baseUrl: 'http://test.local/api/v1',
          httpClient: MockClient((request) async {
            if (request.url.path.endsWith('/me/tracker')) {
              return _json({
                'status': 'success',
                'data': {
                  'identity': {'id': 6, 'name': 'Zara Anselma'},
                  'group': {'id': 1, 'name': 'Rombongan A'},
                  'last_location': {'latitude': 21.4225, 'longitude': 39.8262},
                  'location_status': {'state': 'available'},
                },
              }, 200);
            }
            if (request.url.path.endsWith('/me/group/tracker')) {
              return _json({
                'status': 'success',
                'data': {
                  'group': {'id': 1, 'name': 'Rombongan A'},
                  'members': [
                    {
                      'id': 6,
                      'name': 'Zara Anselma',
                      'is_me': true,
                      'last_location': {
                        'latitude': 21.42,
                        'longitude': 39.82,
                        'updated_at': '2026-12-22T10:00:00+00:00',
                      },
                    },
                    {
                      'id': 7,
                      'name': 'Budi Santoso',
                      'is_me': false,
                      'last_location': {
                        'latitude': 21.43,
                        'longitude': 39.83,
                        'updated_at': '2026-12-22T10:01:00+00:00',
                      },
                    },
                  ],
                },
              }, 200);
            }
            return _json({'message': 'Not found'}, 404);
          }),
        ),
      );

      await _pumpMaps(tester, api);

      expect(find.text('Anggota grup'), findsOneWidget);
      expect(find.byKey(const Key('peer-row-0')), findsOneWidget);
      expect(find.text('Budi Santoso'), findsOneWidget);
      expect(find.byKey(const Key('tracker-state-empty')), findsNothing);
    });

    testWidgets('kegagalan /me/group/tracker tidak mengubah tracker pribadi menjadi error', (
      tester,
    ) async {
      final api = TravelApi(
        ApiClient(
          baseUrl: 'http://test.local/api/v1',
          httpClient: MockClient((request) async {
            if (request.url.path.endsWith('/me/tracker')) {
              return _json({
                'status': 'success',
                'data': {
                  'identity': {'id': 6, 'name': 'Zara Anselma'},
                  'group': {'id': 1, 'name': 'Rombongan A'},
                  'last_location': {'latitude': 21.4225, 'longitude': 39.8262},
                  'location_status': {'state': 'available'},
                },
              }, 200);
            }
            if (request.url.path.endsWith('/me/group/tracker')) {
              return _json({'message': 'Boom'}, 500);
            }
            return _json({'message': 'Not found'}, 404);
          }),
        ),
      );

      await _pumpMaps(tester, api);

      expect(find.byKey(const Key('tracker-state-error')), findsNothing);
      expect(find.byKey(const Key('tracker-state-empty')), findsNothing);
      expect(find.textContaining('Rombongan A'), findsOneWidget);
    });
  });
}
