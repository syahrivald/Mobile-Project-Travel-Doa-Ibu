import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/maps_my_location_sheet.dart';
import 'package:mobile_project_doa_ibu/ui/maps_page.dart';
import 'package:mobile_project_doa_ibu/ui/maps_track_muthawwif_view.dart';
import 'package:mobile_project_doa_ibu/ui/muthawwif/muthawwif_maps_page.dart';

/// Residual FEA-9BFE: konsumen sekunder, `getDepartureGroupTracker`,
/// stale member, dan sesi 401.
///
/// Semua test memakai `ApiClient` + `MockClient` agar klasifikasi HTTP
/// (401/5xx/soket) benar-benar diuji lewat jalur produksi, bukan lewat
/// stub yang mengembalikan status buatan.

http.Response _json(Object body, int statusCode) => http.Response(
      jsonEncode(body),
      statusCode,
      headers: {'content-type': 'application/json'},
    );

TravelApi _apiWith(Future<http.Response> Function(http.Request) handler) =>
    TravelApi(
      ApiClient(
        baseUrl: 'http://test.local/api/v1',
        httpClient: MockClient(handler),
      ),
    );

const _member = {
  'identity': {'id': 101, 'name': 'Rina Kartika'},
  'location_text': 'Ajyad',
  'last_location': {
    // Sama dengan pusat peta awal agar marker benar-benar dirender
    // (FlutterMap menyaring marker di luar viewport).
    'latitude': 21.4225,
    'longitude': 39.8262,
    'updated_at': '2026-12-04T09:45:00Z',
  },
};

const _groupTrackerBody = {
  'status': 'success',
  'data': {
    'group': {'id': 7, 'code': 'AGR-7', 'name': 'Rombongan A'},
    'members': [_member],
  },
};

const _trackerBody = {
  'status': 'success',
  'data': {
    'identity': {'id': 6, 'name': 'Bell Cone'},
    'group': {'id': 7, 'code': 'AGR-7', 'name': 'Rombongan A'},
    'members': [_member],
    'last_location': {
      'latitude': 21.4225,
      'longitude': 39.8262,
      'address': 'Masjidil Haram',
      'updated_at': '2026-12-04T09:45:00Z',
    },
  },
};

void _useScreen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<void> _pumpMaps(WidgetTester tester, TravelApi api) async {
  _useScreen(tester, const Size(430, 932));
  await tester.pumpWidget(MaterialApp(home: MapsPage(api: api)));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  // ---------------------------------------------------------------------------
  // 1. getDepartureGroupTracker — hasil terklasifikasi, bukan `{}`.
  // ---------------------------------------------------------------------------
  group('getDepartureGroupTracker — klasifikasi', () {
    test('200 dengan anggota → ok dan anggota terbaca', () async {
      final api = _apiWith((_) async => _json(_groupTrackerBody, 200));

      final result = await api.getDepartureGroupTracker(7);

      expect(result.status, TrackerStatus.ok);
      expect(result.isOk, isTrue);
      expect(result.canRetry, isFalse);
      expect(result.data['group']['code'], 'AGR-7');
      expect(result.members, hasLength(1));
      expect(result.members.first['identity']['name'], 'Rina Kartika');
    });

    test('200 tanpa anggota → empty', () async {
      final api = _apiWith(
        (_) async => _json({
          'status': 'success',
          'data': {'group': {'id': 7}, 'members': <Object>[]},
        }, 200),
      );

      final result = await api.getDepartureGroupTracker(7);

      expect(result.status, TrackerStatus.empty);
      expect(result.isOk, isFalse);
      expect(result.canRetry, isFalse);
      expect(result.members, isEmpty);
    });

    test('401 → unauthorized dan tidak bisa diretry', () async {
      final api = _apiWith(
        (_) async => _json({'message': 'Unauthenticated.'}, 401),
      );

      final result = await api.getDepartureGroupTracker(7);

      expect(result.status, TrackerStatus.unauthorized);
      expect(result.statusCode, 401);
      expect(result.canRetry, isFalse);
      expect(result.members, isEmpty);
    });

    test('500 → server dan bisa diretry', () async {
      final api = _apiWith((_) async => _json({'message': 'Boom'}, 500));

      final result = await api.getDepartureGroupTracker(7);

      expect(result.status, TrackerStatus.server);
      expect(result.statusCode, 500);
      expect(result.canRetry, isTrue);
    });

    test('kegagalan soket → network dengan pesan asli', () async {
      final api = _apiWith(
        (_) async => throw const SocketException('no route to host'),
      );

      final result = await api.getDepartureGroupTracker(7);

      expect(result.status, TrackerStatus.network);
      expect(result.canRetry, isTrue);
      // ApiClient membungkus SocketException menjadi pesan yang aman untuk UI.
      expect(result.message, contains('Tidak dapat terhubung ke server'));
    });

    test('payload `data` bukan objek → server, bukan grup kosong', () async {
      final api = _apiWith(
        (_) async => _json({'status': 'success', 'data': 'oops'}, 200),
      );

      final result = await api.getDepartureGroupTracker(7);

      expect(result.status, TrackerStatus.server);
      expect(result.message, contains('tidak valid'));
    });
  });

  // ---------------------------------------------------------------------------
  // 2a. Konsumen sekunder: sheet "Lokasi Saya".
  // ---------------------------------------------------------------------------
  group('MapsMyLocationSheet — status tracker terlihat', () {
    Future<void> pumpSheet(WidgetTester tester, TravelApi api) async {
      _useScreen(tester, const Size(430, 1200));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MapsMyLocationSheet(
              api: api,
              address: 'Masjidil Haram',
              coordinates: '21.4225, 39.8262',
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('401 menampilkan "Tidak punya akses" tanpa retry', (
      tester,
    ) async {
      final api = _apiWith(
        (_) async => _json({'message': 'Unauthenticated.'}, 401),
      );

      await pumpSheet(tester, api);

      expect(find.byKey(const Key('my-location-state-unauthorized')), findsOneWidget);
      expect(find.byKey(const Key('my-location-retry')), findsNothing);
      expect(find.byKey(const Key('my-location-state-network')), findsNothing);
    });

    testWidgets('gangguan jaringan membedakan diri dari kegagalan server', (
      tester,
    ) async {
      final api = _apiWith(
        (_) async => throw const SocketException('no route to host'),
      );

      await pumpSheet(tester, api);

      final banner = find.byKey(const Key('my-location-state-network'));
      expect(banner, findsOneWidget);
      expect(
        find.descendant(of: banner, matching: find.text('Tidak dapat terhubung')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('my-location-state-server')), findsNothing);
      expect(find.byKey(const Key('my-location-retry')), findsOneWidget);
    });

    testWidgets('5xx menampilkan state server lalu retry memulihkan', (
      tester,
    ) async {
      var calls = 0;
      final api = _apiWith((_) async {
        calls++;
        if (calls == 1) return _json({'message': 'Boom'}, 500);
        return _json(_trackerBody, 200);
      });

      await pumpSheet(tester, api);

      expect(find.byKey(const Key('my-location-state-server')), findsOneWidget);
      expect(find.byKey(const Key('my-location-state-network')), findsNothing);

      await tester.tap(find.byKey(const Key('my-location-retry')));
      await tester.pump(const Duration(milliseconds: 100));

      expect(calls, 2);
      expect(find.byKey(const Key('my-location-state-server')), findsNothing);
    });

    testWidgets('200 tanpa grup menampilkan state empty, bukan diam', (
      tester,
    ) async {
      final api = _apiWith(
        (_) async => _json({
          'status': 'success',
          'data': {'identity': {'name': 'Bell Cone'}},
        }, 200),
      );

      await pumpSheet(tester, api);

      expect(find.byKey(const Key('my-location-state-empty')), findsOneWidget);
      expect(find.byKey(const Key('my-location-retry')), findsNothing);
    });
  });

  // ---------------------------------------------------------------------------
  // 2b. Konsumen sekunder: halaman "Lacak Muthawwif".
  // ---------------------------------------------------------------------------
  group('MapsTrackMuthawwifView — status tracker terlihat', () {
    Future<void> pumpView(WidgetTester tester, TravelApi api) async {
      _useScreen(tester, const Size(430, 932));
      await tester.pumpWidget(
        MaterialApp(
          home: MapsTrackMuthawwifView(api: api, groupId: 'AGR-7'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('403 menampilkan state unauthorized tanpa retry', (
      tester,
    ) async {
      final api = _apiWith((request) async {
        if (request.url.path.endsWith('/me/tracker')) {
          return _json({'message': 'Forbidden'}, 403);
        }
        return _json({'message': 'Not found'}, 404);
      });

      await pumpView(tester, api);

      expect(
        find.byKey(const Key('track-muthawwif-state-unauthorized')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('track-muthawwif-retry')), findsNothing);
    });

    testWidgets('5xx menampilkan state server lalu retry memulihkan', (
      tester,
    ) async {
      var calls = 0;
      final api = _apiWith((request) async {
        if (request.url.path.endsWith('/me/tracker')) {
          calls++;
          if (calls == 1) return _json({'message': 'Boom'}, 500);
          return _json(_trackerBody, 200);
        }
        return _json({'message': 'Not found'}, 404);
      });

      await pumpView(tester, api);

      expect(
        find.byKey(const Key('track-muthawwif-state-server')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('track-muthawwif-retry')));
      await tester.pump(const Duration(milliseconds: 100));

      expect(calls, 2);
      expect(
        find.byKey(const Key('track-muthawwif-state-server')),
        findsNothing,
      );
    });

    testWidgets('200 tanpa grup menampilkan state empty', (tester) async {
      final api = _apiWith((request) async {
        if (request.url.path.endsWith('/me/tracker')) {
          return _json({
            'status': 'success',
            'data': {'identity': {'name': 'Bell Cone'}},
          }, 200);
        }
        return _json({'message': 'Not found'}, 404);
      });

      await pumpView(tester, api);

      expect(find.byKey(const Key('track-muthawwif-state-empty')), findsOneWidget);
    });
  });

  // ---------------------------------------------------------------------------
  // 2c. Konsumen sekunder: halaman peta muthawwif.
  // ---------------------------------------------------------------------------
  group('MuthawwifMapsPage — tracker grup tidak lagi ditelan', () {
    const groupJson = {
      'id': 7,
      'name': 'Rombongan A',
      'package': {'id': 1, 'name': 'Paket QA'},
      'muthawwif': {'id': 2, 'name': 'Ust. Felix'},
      'members': <Object>[],
    };

    Future<void> pumpPage(
      WidgetTester tester,
      TravelApi api,
    ) async {
      _useScreen(tester, const Size(430, 932));
      await tester.pumpWidget(
        MaterialApp(home: MuthawwifMapsPage(api: api)),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('5xx tracker grup menampilkan banner server + retry', (
      tester,
    ) async {
      final api = _apiWith((request) async {
        final path = request.url.path;
        if (path.endsWith('/departures')) {
          return _json({'data': [groupJson]}, 200);
        }
        if (path.contains('/sos')) return _json({'data': <Object>[]}, 200);
        if (path.contains('/departure-groups/7/tracker')) {
          return _json({'message': 'Boom'}, 500);
        }
        if (path.endsWith('/me/tracker')) {
          return _json({'message': 'Forbidden'}, 403);
        }
        return _json({'message': 'Not found'}, 404);
      });

      await pumpPage(tester, api);

      final banner = find.byKey(const Key('muthawwif-maps-state-server'));
      expect(banner, findsOneWidget);
      expect(find.byKey(const Key('muthawwif-maps-retry')), findsOneWidget);
      expect(
        find.descendant(of: banner, matching: find.text('Server bermasalah')),
        findsOneWidget,
      );
    });

    testWidgets('401 tracker grup menampilkan state unauthorized', (
      tester,
    ) async {
      final api = _apiWith((request) async {
        final path = request.url.path;
        if (path.endsWith('/departures')) {
          return _json({'data': [groupJson]}, 200);
        }
        if (path.contains('/sos')) return _json({'data': <Object>[]}, 200);
        if (path.contains('/departure-groups/7/tracker')) {
          return _json({'message': 'Unauthenticated.'}, 401);
        }
        if (path.endsWith('/me/tracker')) {
          return _json({'message': 'Forbidden'}, 403);
        }
        return _json({'message': 'Not found'}, 404);
      });

      await pumpPage(tester, api);

      expect(
        find.byKey(const Key('muthawwif-maps-state-unauthorized')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('muthawwif-maps-retry')), findsNothing);
    });
  });

  // ---------------------------------------------------------------------------
  // 3. Stale member — marker anggota lama dibersihkan saat refresh gagal.
  // ---------------------------------------------------------------------------
  group('MapsPage — stale member', () {
    testWidgets('refresh 5xx menghapus marker anggota dari respons lama', (
      tester,
    ) async {
      var calls = 0;
      var clock = DateTime(2026, 12, 4, 10, 0, 0);
      final api = _apiWith((request) async {
        if (request.url.path.endsWith('/me/tracker')) {
          calls++;
          if (calls == 1) return _json(_trackerBody, 200);
          return _json({'message': 'Boom'}, 500);
        }
        return _json({'message': 'Not found'}, 404);
      });

      _useScreen(tester, const Size(430, 932));
      await tester.pumpWidget(
        MaterialApp(
          home: MapsPage(api: api, nowProvider: () => clock),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(calls, 1);
      expect(find.byKey(const Key('peer-marker-0')), findsOneWidget);
      expect(find.byKey(const Key('peer-row-0')), findsOneWidget);

      // Lewat guard 30 detik, lalu aplikasi kembali ke depan.
      clock = clock.add(const Duration(minutes: 2));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(calls, 2);
      expect(find.byKey(const Key('peer-marker-0')), findsNothing);
      expect(find.byKey(const Key('peer-row-0')), findsNothing);
      expect(find.byKey(const Key('tracker-state-error')), findsOneWidget);
    });

    testWidgets('refresh 200 tanpa anggota juga membuang marker lama', (
      tester,
    ) async {
      var calls = 0;
      var clock = DateTime(2026, 12, 4, 10, 0, 0);
      final api = _apiWith((request) async {
        if (request.url.path.endsWith('/me/tracker')) {
          calls++;
          if (calls == 1) return _json(_trackerBody, 200);
          return _json({
            'status': 'success',
            'data': {'identity': {'name': 'Bell Cone'}, 'members': <Object>[]},
          }, 200);
        }
        return _json({'message': 'Not found'}, 404);
      });

      _useScreen(tester, const Size(430, 932));
      await tester.pumpWidget(
        MaterialApp(
          home: MapsPage(api: api, nowProvider: () => clock),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const Key('peer-marker-0')), findsOneWidget);

      clock = clock.add(const Duration(minutes: 2));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(calls, 2);
      expect(find.byKey(const Key('peer-marker-0')), findsNothing);
      expect(find.byKey(const Key('tracker-state-empty')), findsOneWidget);
    });
  });

  // ---------------------------------------------------------------------------
  // 4. Sesi 401 — state unauthorized tampil dan tidak ada retry otomatis.
  // ---------------------------------------------------------------------------
  group('MapsPage — sesi 401 end-to-end', () {
    testWidgets('401 menampilkan unauthorized, satu request, tanpa tombol retry', (
      tester,
    ) async {
      var calls = 0;
      final api = _apiWith((request) async {
        if (request.url.path.endsWith('/me/tracker')) {
          calls++;
          return _json({'message': 'Unauthenticated.'}, 401);
        }
        return _json({'message': 'Not found'}, 404);
      });

      await _pumpMaps(tester, api);

      final banner = find.byKey(const Key('tracker-state-unauthorized'));
      expect(banner, findsOneWidget);
      expect(
        find.descendant(of: banner, matching: find.text('Tidak punya akses')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('tracker-retry')), findsNothing);
      expect(find.byKey(const Key('tracker-state-error')), findsNothing);
      expect(calls, 1);

      // Tidak ada retry otomatis: diam beberapa detik tetap satu request.
      await tester.pump(const Duration(seconds: 2));
      expect(calls, 1);
    });

    testWidgets('resume dalam jendela guard tidak memicu retry 401', (
      tester,
    ) async {
      var calls = 0;
      final api = _apiWith((request) async {
        if (request.url.path.endsWith('/me/tracker')) {
          calls++;
          return _json({'message': 'Unauthenticated.'}, 401);
        }
        return _json({'message': 'Not found'}, 404);
      });

      await _pumpMaps(tester, api);
      expect(calls, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(calls, 1);
      expect(find.byKey(const Key('tracker-state-unauthorized')), findsOneWidget);
      expect(find.byKey(const Key('tracker-retry')), findsNothing);
    });
  });
}
