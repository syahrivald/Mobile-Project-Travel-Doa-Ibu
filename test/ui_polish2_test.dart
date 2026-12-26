import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/core/contact_privacy.dart';
import 'package:mobile_project_doa_ibu/models/models.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/jemaah_services_pages.dart';
import 'package:mobile_project_doa_ibu/ui/maps_page.dart';
import 'package:mobile_project_doa_ibu/ui/muthawwif/muthawwif_member_detail_page.dart';
import 'package:mobile_project_doa_ibu/ui/profile_page.dart';
import 'package:mobile_project_doa_ibu/ui/widgets/floating_nav_metrics.dart';
import 'package:mobile_project_doa_ibu/ui/widgets/maps_canvas_view.dart';

/// API palsu: tracker bisa digerbangi (gate) agar indikator muat ulang dan
/// guard 30 detik dapat diuji tanpa HTTP.
class _FakeApi extends TravelApi {
  _FakeApi(this.tracker);

  Map<String, dynamic> tracker;
  int trackerCalls = 0;
  Completer<TrackerResult>? gate;

  @override
  Future<TrackerResult> getTracker() async {
    trackerCalls++;
    final g = gate;
    final result = g == null ? TrackerResult.ok(tracker) : await g.future;
    return result;
  }

  @override
  Future<Muthawwif?> myMuthawwif() async => null;

  @override
  Future<AppUser?> me() async => TravelApi.currentUser;

  @override
  Future<Map<String, dynamic>> getProfile() async => const {};
}

class _AdminApi extends TravelApi {
  @override
  Future<List<Map<String, dynamic>>> getAdminDepartureGroups({
    String? month,
    int? packageId,
  }) async =>
      [
        {
          'id': 7,
          'name': 'Rombongan A',
          'departure_date': '2026-11-20',
          'members_count': 1,
        },
      ];

  @override
  Future<List<Map<String, dynamic>>> getMuthawwifJemaah({
    String? query,
    int? departureGroupId,
  }) async =>
      [
        {
          'id': 42,
          'name': 'Zara Anselma',
          'visa_status': 'approved',
          'phone': '081200000003',
          'room_makkah': '101 (Double)',
          'room_madinah': '205 (Double)',
          'last_location': {
            'latitude': 21.4225,
            'longitude': 39.8262,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          },
        },
      ];

  @override
  Future<AppUser?> me() async => TravelApi.currentUser;

  @override
  Future<Map<String, dynamic>> getProfile() async => const {};
}

Map<String, dynamic> _peer({
  required String name,
  required double lat,
  required double lng,
  Duration age = const Duration(minutes: 2),
}) =>
    {
      'identity': {'name': name},
      'last_location': {
        'latitude': lat,
        'longitude': lng,
        'updated_at': DateTime.now().toUtc().subtract(age).toIso8601String(),
      },
    };

Map<String, dynamic> _trackerPayload({
  required Duration age,
  List<Map<String, dynamic>> members = const [],
  double lat = 21.4225,
  double lng = 39.8262,
}) =>
    {
      'identity': {'name': 'Nadia Putri'},
      'group': {'code': 'Rombongan A'},
      'members': members,
      'last_location': {
        'latitude': lat,
        'longitude': lng,
        'updated_at': DateTime.now().toUtc().subtract(age).toIso8601String(),
      },
    };

void _useScreen(WidgetTester tester, Size size, {double bottomInset = 0}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  tester.view.viewPadding = FakeViewPadding(bottom: bottomInset);
  tester.view.padding = FakeViewPadding(bottom: bottomInset);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetViewPadding);
  addTearDown(tester.view.resetPadding);
}

Future<void> _pumpFrames(WidgetTester tester, {int frames = 10}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TravelApi.currentUser = AppUser(
      id: 4,
      name: 'Nadia Putri',
      email: 'nadia@traveldoaibu.test',
      isAdmin: false,
      role: 'jemaah',
      roleLabel: 'Jemaah',
      phone: '081200000002',
    );
  });

  tearDown(() {
    TravelApi.currentUser = null;
  });

  // =========================================================================
  // D-5a — tap marker anggota harus membuka detail
  // =========================================================================
  group('D-5a tap marker anggota', () {
    testWidgets(
        'marker yang bertumpuk dengan marker user tetap membuka bottom sheet',
        (tester) async {
      _useScreen(tester, const Size(402, 874));
      final api = _FakeApi(_trackerPayload(
        age: Duration.zero,
        members: [
          _peer(name: 'Zara Anselma', lat: 21.4225, lng: 39.8262),
        ],
      ));

      await tester.pumpWidget(MaterialApp(home: MapsPage(api: api)));
      await _pumpFrames(tester);

      final marker = find.byKey(const Key('peer-marker-0'));
      expect(marker, findsOneWidget);
      expect(tester.getSize(marker), const Size(64, 64));

      // Tap nyata pada koordinat marker (bukan memanggil callback langsung).
      await tester.tapAt(tester.getCenter(marker));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(const Key('peer-detail-sheet')), findsOneWidget);
      expect(find.text('Zara Anselma'), findsWidgets);
    });

    testWidgets('marker yang bertumpuk dengan label Ka\'bah membuka detail',
        (tester) async {
      _useScreen(tester, const Size(402, 874));
      Map<String, dynamic>? tapped;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MapsCanvasView(
              peerMembers: [
                _peer(name: 'Zara Anselma', lat: 21.4225, lng: 39.8262),
              ],
              userLat: 21.4229,
              userLng: 39.8266,
              onTapPeer: (p) => tapped = p,
            ),
          ),
        ),
      );
      await _pumpFrames(tester);

      final marker = find.byKey(const Key('peer-marker-0'));
      expect(marker, findsOneWidget);
      await tester.tapAt(tester.getCenter(marker));
      await tester.pump();

      expect(tapped, isNotNull);
      expect(tapped!['identity']['name'], 'Zara Anselma');
    });

    testWidgets('dua marker berbeda memanggil peer masing-masing',
        (tester) async {
      _useScreen(tester, const Size(402, 874));
      final api = _FakeApi(_trackerPayload(
        age: Duration.zero,
        members: [
          _peer(name: 'Zara Anselma', lat: 21.4225, lng: 39.8262),
          _peer(name: 'Raina Safitri', lat: 21.4215, lng: 39.8262),
        ],
      ));

      await tester.pumpWidget(MaterialApp(home: MapsPage(api: api)));
      await _pumpFrames(tester);

      final first = find.byKey(const Key('peer-marker-0'));
      final second = find.byKey(const Key('peer-marker-1'));
      expect(first, findsOneWidget);
      expect(second, findsOneWidget);
      expect(tester.getCenter(first), isNot(tester.getCenter(second)));

      await tester.tapAt(tester.getCenter(second));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('peer-detail-sheet')), findsOneWidget);
      expect(find.text('Raina Safitri'), findsWidgets);

      // Tutup sheet, lalu tap marker pertama.
      Navigator.of(tester.element(find.byKey(const Key('peer-detail-sheet'))))
          .pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      await tester.tapAt(tester.getCenter(first));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('peer-detail-sheet')), findsOneWidget);
      expect(find.text('Zara Anselma'), findsWidgets);
    });

    testWidgets('layer marker anggota berada paling atas di dalam FlutterMap',
        (tester) async {
      _useScreen(tester, const Size(402, 874));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MapsCanvasView(
              peerMembers: [
                _peer(name: 'Zara Anselma', lat: 21.4225, lng: 39.8262),
              ],
              userLat: 21.4225,
              userLng: 39.8262,
            ),
          ),
        ),
      );
      await _pumpFrames(tester);

      final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
      final layerKeys = map.children
          .whereType<MarkerLayer>()
          .map((layer) => layer.key)
          .toList();

      expect(layerKeys, contains(const Key('map-marker-layer-peers')));
      expect(layerKeys, contains(const Key('map-marker-layer-decoration')));
      expect(
        layerKeys.indexOf(const Key('map-marker-layer-peers')),
        greaterThan(layerKeys.indexOf(const Key('map-marker-layer-decoration'))),
        reason: 'layer marker anggota harus di atas layer dekoratif',
      );
      expect(map.children.last, isA<MarkerLayer>());
      expect(
        (map.children.last as MarkerLayer).key,
        const Key('map-marker-layer-peers'),
      );
    });
  });

  // =========================================================================
  // OBS-1 — refetch tracker saat aplikasi resume / tab kembali aktif
  // =========================================================================
  group('OBS-1 refetch tracker', () {
    testWidgets('resume setelah 30 detik memuat ulang tracker + indikator halus',
        (tester) async {
      _useScreen(tester, const Size(402, 874));
      var clock = DateTime(2026, 12, 1, 9, 0, 0);
      final api = _FakeApi(_trackerPayload(age: const Duration(hours: 2)));

      await tester.pumpWidget(
        MaterialApp(home: MapsPage(api: api, nowProvider: () => clock)),
      );
      await _pumpFrames(tester);

      expect(api.trackerCalls, 1);
      expect(find.text('Lokasi terakhir · 2 jam lalu'), findsOneWidget);

      // Masih di dalam jendela 30 detik: tidak boleh refetch.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _pumpFrames(tester);
      expect(api.trackerCalls, 1);

      // Lewat 30 detik: resume harus memicu refetch.
      clock = clock.add(const Duration(seconds: 31));
      api.tracker = _trackerPayload(age: Duration.zero);
      api.gate = Completer<TrackerResult>();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      expect(find.byKey(const Key('tracker-refresh-indicator')), findsOneWidget);

      api.gate!.complete(TrackerResult.ok(api.tracker));
      api.gate = null;
      await _pumpFrames(tester);

      expect(api.trackerCalls, 2);
      expect(find.byKey(const Key('tracker-refresh-indicator')), findsNothing);
      expect(find.text('Live Tracking'), findsOneWidget);
    });

    testWidgets('tab peta aktif kembali (TickerMode) memuat ulang tracker',
        (tester) async {
      _useScreen(tester, const Size(402, 874));
      var clock = DateTime(2026, 12, 1, 9, 0, 0);
      final api = _FakeApi(_trackerPayload(age: const Duration(hours: 2)));
      var tabActive = true;
      late StateSetter setOuter;

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              setOuter = setState;
              return TickerMode(
                enabled: tabActive,
                child: MapsPage(api: api, nowProvider: () => clock),
              );
            },
          ),
        ),
      );
      await _pumpFrames(tester);
      expect(api.trackerCalls, 1);

      // Tab ditinggalkan.
      tabActive = false;
      setOuter(() {});
      await _pumpFrames(tester);
      expect(api.trackerCalls, 1);

      // Tab dibuka kembali setelah 31 detik.
      clock = clock.add(const Duration(seconds: 31));
      api.tracker = _trackerPayload(age: Duration.zero);
      tabActive = true;
      setOuter(() {});
      await _pumpFrames(tester);

      expect(api.trackerCalls, 2);
      expect(find.text('Live Tracking'), findsOneWidget);
    });

    testWidgets('resume berulang tidak membanjiri server', (tester) async {
      _useScreen(tester, const Size(402, 874));
      var clock = DateTime(2026, 12, 1, 9, 0, 0);
      final api = _FakeApi(_trackerPayload(age: Duration.zero));

      await tester.pumpWidget(
        MaterialApp(home: MapsPage(api: api, nowProvider: () => clock)),
      );
      await _pumpFrames(tester);
      expect(api.trackerCalls, 1);

      for (var i = 0; i < 5; i++) {
        clock = clock.add(const Duration(seconds: 3));
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await _pumpFrames(tester, frames: 3);
      }
      expect(api.trackerCalls, 1);
    });
  });

  // =========================================================================
  // D-2a — subtitle kartu terakhir Profil tidak terpotong
  // =========================================================================
  group('D-2a subtitle Profil', () {
    Future<void> pumpProfile(WidgetTester tester, Size size,
        {double bottomInset = 0}) async {
      _useScreen(tester, size, bottomInset: bottomInset);
      final api = TravelApi(
        ApiClient(
          baseUrl: 'http://test.local/api',
          httpClient: MockClient((request) async => http.Response(
                jsonEncode({'status': 'success', 'data': <String, dynamic>{}}),
                200,
                headers: {'content-type': 'application/json'},
              )),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            extendBody: true,
            body: ProfilePage(api: api, onLogout: () {}),
            bottomNavigationBar: Padding(
              padding: const EdgeInsets.only(bottom: kFloatingNavMargin),
              child: SizedBox(
                height: kFloatingNavHeight,
                child: const Placeholder(),
              ),
            ),
          ),
        ),
      );
      await _pumpFrames(tester, frames: 12);
    }

    for (final entry in const [
      (Size(402, 874), 0.0),
      (Size(360, 800), 24.0),
    ]) {
      testWidgets(
          'subtitle kartu terakhir terlihat penuh di ${entry.$1.width.toInt()}x${entry.$1.height.toInt()}',
          (tester) async {
        await pumpProfile(tester, entry.$1, bottomInset: entry.$2);

        final subtitle = find.text('Status dan masa berlaku visa');
        expect(subtitle, findsOneWidget);

        final scroll = find.byKey(const Key('profile-scroll-view'));
        await tester.drag(scroll, const Offset(0, -4000));
        await _pumpFrames(tester, frames: 12);

        final navTop = entry.$1.height -
            entry.$2 -
            kFloatingNavMargin -
            kFloatingNavHeight;
        final viewportBottom = tester.getRect(scroll).bottom;
        final rect = tester.getRect(subtitle);
        expect(rect.height, greaterThan(0));
        // Subtitle harus benar-benar di atas pill nav...
        expect(
          rect.bottom,
          lessThanOrEqualTo(navTop - kFloatingNavGutter),
          reason: 'subtitle kartu terakhir tidak boleh tertutup nav',
        );
        // ...dan ruang tail padding harus benar-benar terpakai: setelah
        // scroll penuh masih tersisa gutter + tail padding di bawah subtitle.
        expect(
          viewportBottom - rect.bottom,
          greaterThanOrEqualTo(kFloatingNavGutter + kFloatingNavTailPadding),
          reason: 'tail padding scroll harus memberi ruang bawah tambahan',
        );
      });
    }
  });

  // =========================================================================
  // D-6a — detail anggota untuk admin dapat dicapai lewat UI
  // =========================================================================
  group('D-6a detail anggota admin', () {
    testWidgets('admin membuka Detail dari daftar jemaah dengan viewerRole admin',
        (tester) async {
      _useScreen(tester, const Size(402, 874));
      TravelApi.currentUser = AppUser(
        id: 1,
        name: 'Raina Safitri',
        email: 'raina@traveldoaibu.test',
        isAdmin: true,
        role: 'admin',
        roleLabel: 'Admin',
      );

      await tester.pumpWidget(
        MaterialApp(home: GroupManagementPage(api: _AdminApi(), isAdmin: true)),
      );
      await _pumpFrames(tester);

      await tester.tap(find.text('Rombongan A'));
      await _pumpFrames(tester);

      final detailButton = find.byKey(const Key('admin-member-detail-42'));
      expect(detailButton, findsOneWidget);

      await tester.tap(detailButton);
      await _pumpFrames(tester, frames: 20);

      expect(find.byType(MuthawwifMemberDetailPage), findsOneWidget);
      final page = tester.widget<MuthawwifMemberDetailPage>(
        find.byType(MuthawwifMemberDetailPage),
      );
      expect(page.viewerRole, MemberViewerRole.admin);
      // Nomor telepon hanya dirender untuk admin.
      expect(find.text('Nomor Telepon'), findsOneWidget);
      expect(find.text('081200000003'), findsOneWidget);
    });
  });
}
