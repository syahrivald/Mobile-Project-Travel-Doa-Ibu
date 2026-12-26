import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/core/group_label.dart';
import 'package:mobile_project_doa_ibu/models/admin_tracking_models.dart';
import 'package:mobile_project_doa_ibu/models/models.dart';
import 'package:mobile_project_doa_ibu/models/muthawwif_models.dart';
import 'package:mobile_project_doa_ibu/services/location_tracking_service.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/admin_maps_page.dart';
import 'package:mobile_project_doa_ibu/ui/muthawwif/muthawwif_home_page.dart';
import 'package:mobile_project_doa_ibu/ui/widgets/admin_jemaah_detail_sheet.dart';
import 'package:mobile_project_doa_ibu/ui/widgets/admin_map_markers.dart';
import 'package:mobile_project_doa_ibu/ui/widgets/admin_muthawwif_sheet.dart';

class _FakeApi extends TravelApi {}

class _EmptyDeparturesApi extends TravelApi {
  @override
  AppUser? get user => null;

  @override
  Future<List<Map<String, dynamic>>> getMuthawwifJemaahStrict({
    String? query,
    int? departureGroupId,
  }) async =>
      const [];

  @override
  Future<List<Map<String, dynamic>>> getDeparturesStrict({String? month}) =>
      getDepartures(month: month);

  @override
  Future<List<Map<String, dynamic>>> getDepartures({String? month}) async => [];
}

Future<void> _settle() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(const Duration(milliseconds: 5));
}

AdminDepartureGroupTrack _group({
  String? muthawwifName,
  List<AdminTrackingMember> members = const [],
}) {
  return AdminDepartureGroupTrack(
    id: 1,
    code: 'Rombongan A',
    packageName: 'Paket Umrah',
    city: 'Makkah',
    muthawwifId: muthawwifName == null ? 0 : 9,
    muthawwifName: muthawwifName,
    totalJemaah: members.length,
    safeCount: members.length,
    outOfRadiusCount: 0,
    sosCount: 0,
    members: members,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('D1 — dialog izin tidak boleh storm', () {
    test('satu deny = satu permintaan walau 36 resume', () async {
      final serviceStatus = StreamController<ServiceStatus>.broadcast();
      final positions = <StreamController<Position>>[];
      var prompts = 0;
      var statusChecks = 0;

      final service = LocationTrackingService.forTest(
        serviceEnabled: () async => true,
        permissionAccess: ({required bool request}) async {
          if (request) {
            prompts++;
            return LocationPermissionState.refused;
          }
          statusChecks++;
          return LocationPermissionState.refused;
        },
        serviceStatusStream: () => serviceStatus.stream,
        positionStream: (_) {
          final controller = StreamController<Position>.broadcast();
          positions.add(controller);
          return controller.stream;
        },
        reportStatus: (_) async {},
        permissionPromptDebounce: const Duration(milliseconds: 5),
      );
      addTearDown(() async {
        await service.stop();
        await serviceStatus.close();
        for (final controller in positions) {
          await controller.close();
        }
      });

      await service.start(_FakeApi(), userInitiated: true);
      await _settle();

      expect(prompts, 1, reason: 'aksi user pertama membuka tepat satu dialog');
      expect(service.permissionRequestCount, 1);
      expect(service.state.value, LocationTrackingState.permissionDenied);
      expect(service.permissionPromptDeclined.value, isTrue);
      expect(positions, isEmpty);

      for (var i = 0; i < 36; i++) {
        service.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await _settle();
      }

      expect(prompts, 1,
          reason: 'resume setelah deny tidak boleh membuka dialog lagi');
      expect(positions, isEmpty, reason: 'tanpa izin tidak ada stream GPS');
      expect(statusChecks, greaterThan(0));
    });

    test('permanentlyDenied tidak meminta ulang, harus lewat Settings', () async {
      final serviceStatus = StreamController<ServiceStatus>.broadcast();
      var prompts = 0;
      var settingsOpened = 0;

      final service = LocationTrackingService.forTest(
        serviceEnabled: () async => true,
        permissionAccess: ({required bool request}) async {
          if (request) {
            prompts++;
            return LocationPermissionState.blocked;
          }
          return LocationPermissionState.blocked;
        },
        serviceStatusStream: () => serviceStatus.stream,
        positionStream: (_) => const Stream.empty(),
        reportStatus: (_) async {},
        openSettings: () async {
          settingsOpened++;
          return true;
        },
      );
      addTearDown(() async {
        await service.stop();
        await serviceStatus.close();
      });

      final granted = await service.requestPermissions(userInitiated: true);
      expect(granted, isFalse);
      expect(prompts, 0, reason: 'OS sudah memblokir; dialog tidak dipanggil');
      expect(service.permissionPermanentlyDenied.value, isTrue);

      await service.requestPermissions(userInitiated: true);
      expect(prompts, 0);

      await service.openAppSettings();
      expect(settingsOpened, 1);
    });

    test('aksi user kedua tetap boleh meminta sekali (bukan loop)', () async {
      final serviceStatus = StreamController<ServiceStatus>.broadcast();
      var prompts = 0;

      final service = LocationTrackingService.forTest(
        serviceEnabled: () async => true,
        permissionAccess: ({required bool request}) async {
          if (request) {
            prompts++;
            return LocationPermissionState.refused;
          }
          return LocationPermissionState.refused;
        },
        serviceStatusStream: () => serviceStatus.stream,
        positionStream: (_) => const Stream.empty(),
        reportStatus: (_) async {},
        permissionPromptDebounce: const Duration(milliseconds: 20),
      );
      addTearDown(() async {
        await service.stop();
        await serviceStatus.close();
      });

      await service.requestPermissions(userInitiated: true);
      expect(prompts, 1);

      // Tap ganda dalam debounce window tidak membuka dialog kedua.
      await service.requestPermissions(userInitiated: true);
      expect(prompts, 1);

      await Future<void>.delayed(const Duration(milliseconds: 30));
      await service.requestPermissions(userInitiated: true);
      expect(prompts, 2, reason: 'satu aksi user baru = satu permintaan baru');
    });
  });

  group('F-01 — tidak ada grup preset fiktif', () {
    test('fromBackend tidak mengarang nama, tanggal, hotel, atau jumlah', () {
      final group = MuthawwifGroupInfo.fromBackend(groupData: const {'id': 7});

      expect(group.name, 'Grup tanpa nama');
      expect(group.code, '-');
      expect(group.departureDate, 'Belum ditentukan');
      expect(group.airline, 'Belum ditentukan');
      expect(group.hotelMakkah, 'Belum ditentukan');
      expect(group.membersCount, 0);
      expect(group.safeCount, 0);
      expect(group.outOfRadiusCount, 0);
      expect(group.muthawwifName, isNull);
      expect(group.muthawwifDisplayName, 'Belum ada muthawwif');
    });

    testWidgets('home muthawwif tanpa /departures menampilkan empty state',
        (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(home: MuthawwifHomePage(api: _EmptyDeparturesApi())),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const Key('muthawwif-empty-group')), findsOneWidget);
      expect(find.textContaining('Rombongan Umrah Reguler Januari 2027'),
          findsNothing);
      expect(find.text('Detail Rombongan'), findsNothing);
      expect(find.text('Jadwal Kegiatan'), findsNothing);
    });
  });

  group('F-02 — marker admin bisa di-tap', () {
    testWidgets('area transparan marker tetap menerima tap', (tester) async {
      var tapped = 0;
      const member = AdminTrackingMember(
        id: 3,
        name: 'Zara Anselma',
        locationText: 'Abraj Al Bait',
        latitude: 21.4225,
        longitude: 39.8262,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 56,
                height: 56,
                child: AdminMemberMarker(
                  member: member,
                  selected: false,
                  onTap: () => tapped++,
                ),
              ),
            ),
          ),
        ),
      );

      final rect = tester.getRect(find.byType(AdminMemberMarker));
      // Titik di luar lingkaran 28 px tetapi masih di dalam kotak marker.
      await tester.tapAt(rect.topLeft + const Offset(2, 2));
      expect(tapped, 1);
    });

    testWidgets('tap marker jemaah di AdminMapsPage membuka detail',
        (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = TravelApi(
        ApiClient(
          baseUrl: 'http://test.local/api',
          httpClient: MockClient((request) async {
            if (request.url.path.contains('/admin/departure-groups')) {
              return http.Response(
                '{"status":"success","data":[{"id":1,"name":"Rombongan A",'
                '"code":"Rombongan A","package":{"name":"Paket Umrah"},'
                '"muthawwif":null,"members_count":2}]}',
                200,
              );
            }
            if (request.url.path.contains('/departure-groups/1/tracker')) {
              final now = DateTime.now().toUtc().toIso8601String();
              return http.Response(
                '{"status":"success","data":{"members":['
                '{"identity":{"id":1,"name":"Zara Anselma"},'
                '"last_location":{"latitude":21.4225,"longitude":39.8262,'
                '"updated_at":"$now"}},'
                '{"identity":{"id":2,"name":"Nadia Putri"},'
                '"last_location":{"latitude":21.4230,"longitude":39.8270,'
                '"updated_at":"$now"}}]}}',
                200,
              );
            }
            if (request.url.path.contains('/sos')) {
              return http.Response('{"status":"success","data":[]}', 200);
            }
            return http.Response('{"status":"success","data":[]}', 200);
          }),
        ),
      );

      await tester.pumpWidget(MaterialApp(home: AdminMapsPage(api: api)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(const Key('admin-marker-layer-interactive')),
          findsOneWidget);
      expect(find.byKey(const Key('admin-member-marker-1')), findsNothing,
          reason: 'overview belum merender marker anggota');

      await tester.tap(find.byKey(const Key('admin-group-marker-1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(const Key('admin-member-marker-1')), findsOneWidget);

      // Tap di sudut area marker (di luar lingkaran 28 px) — sekaligus
      // membuktikan hit area opaque, bukan hanya bagian yang dicat.
      final markerRect =
          tester.getRect(find.byKey(const Key('admin-member-marker-1')));
      await tester.tapAt(markerRect.topLeft + const Offset(4, 4));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Lacak Jemaah'), findsOneWidget);
      expect(find.text('Zara Anselma'), findsWidgets);
    });
  });

  group('F-03 — badge Live hanya untuk data segar', () {
    testWidgets('detail admin data 9 jam: Lokasi terakhir, bukan Live',
        (tester) async {
      final member = AdminTrackingMember(
        id: 3,
        name: 'Zara Anselma',
        locationText: 'Abraj Al Bait',
        latitude: 21.4225,
        longitude: 39.8262,
        updatedAt: DateTime.now().subtract(const Duration(hours: 9)),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminJemaahDetailSheet(
              member: member,
              group: _group(muthawwifName: 'Ust. Felix', members: [member]),
              onClose: () {},
              onCallJemaah: () {},
              onCallMuthawwif: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('Lokasi terakhir · 9 jam lalu'),
          findsOneWidget);
      expect(find.text('Live'), findsNothing);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('detail admin data 30 detik: Live', (tester) async {
      final member = AdminTrackingMember(
        id: 4,
        name: 'Nadia Putri',
        locationText: 'Misfalah',
        latitude: 21.4230,
        longitude: 39.8270,
        updatedAt: DateTime.now().subtract(const Duration(seconds: 30)),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminJemaahDetailSheet(
              member: member,
              group: _group(muthawwifName: 'Ust. Felix', members: [member]),
              onClose: () {},
              onCallJemaah: () {},
              onCallMuthawwif: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('Live'), findsOneWidget);
      expect(find.textContaining('Lokasi terakhir'), findsNothing);

      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('A-47: detail admin menampilkan jam pembaruan lokasi', (tester) async {
      final at = DateTime(2026, 12, 27, 5, 31);
      final member = AdminTrackingMember(
        id: 3,
        name: 'Zara Anselma',
        locationText: 'Abraj Al Bait',
        latitude: 21.4225,
        longitude: 39.8262,
        updatedAt: at,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminJemaahDetailSheet(
              member: member,
              group: _group(muthawwifName: 'Ust. Felix', members: [member]),
              onClose: () {},
              onCallJemaah: () {},
              onCallMuthawwif: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      final local = at.toLocal();
      final jam = '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
      expect(find.text('Diperbarui $jam'), findsOneWidget);
      expect(find.byKey(const Key('admin-member-updated-at')), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('F-04 — cluster grup memakai posisi anggota bila muthawwif kosong', () {
    test('center jatuh ke rata-rata koordinat anggota', () {
      const group = AdminDepartureGroupTrack(
        id: 1,
        code: 'Rombongan A',
        packageName: 'Paket Umrah',
        city: 'Makkah',
        muthawwifId: 0,
        muthawwifName: null,
        totalJemaah: 2,
        safeCount: 2,
        outOfRadiusCount: 0,
        sosCount: 0,
        members: [
          AdminTrackingMember(
            id: 1,
            name: 'Zara',
            locationText: 'A',
            latitude: 21.42,
            longitude: 39.82,
          ),
          AdminTrackingMember(
            id: 2,
            name: 'Nadia',
            locationText: 'B',
            latitude: 21.44,
            longitude: 39.84,
          ),
        ],
      );

      expect(group.clusterLatitude, closeTo(21.43, 1e-9));
      expect(group.clusterLongitude, closeTo(39.83, 1e-9));
      expect(group.centerLatitude, closeTo(21.43, 1e-9));
    });

    test('grup tanpa koordinat sama sekali tetap null (tidak dikarang)', () {
      final group = _group(muthawwifName: null);
      expect(group.clusterLatitude, isNull);
      expect(group.clusterLongitude, isNull);
    });

    testWidgets('overview admin menggambar cluster untuk grup tanpa muthawwif',
        (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = TravelApi(
        ApiClient(
          baseUrl: 'http://test.local/api',
          httpClient: MockClient((request) async {
            if (request.url.path.contains('/admin/departure-groups')) {
              return http.Response(
                '{"status":"success","data":[{"id":2,"name":"Rombongan A",'
                '"package":{"name":"Paket Umrah"},"muthawwif":null,'
                '"members_count":1}]}',
                200,
              );
            }
            if (request.url.path.contains('/departure-groups/2/tracker')) {
              return http.Response(
                '{"status":"success","data":{"members":['
                '{"identity":{"id":1,"name":"Zara"},'
                '"last_location":{"latitude":21.4225,"longitude":39.8262}}]}}',
                200,
              );
            }
            return http.Response('{"status":"success","data":[]}', 200);
          }),
        ),
      );

      await tester.pumpWidget(MaterialApp(home: AdminMapsPage(api: api)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(const Key('admin-group-marker-2')), findsOneWidget);
    });

    testWidgets('muthawwif tanpa GPS tidak digambar di posisi jemaah',
        (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = TravelApi(
        ApiClient(
          baseUrl: 'http://test.local/api',
          httpClient: MockClient((request) async {
            if (request.url.path.contains('/admin/departure-groups')) {
              return http.Response(
                '{"status":"success","data":[{"id":3,"name":"Rombongan B",'
                '"package":{"name":"Paket Umrah"},'
                '"muthawwif":{"id":9,"name":"Ust. Felix"},'
                '"members_count":1}]}',
                200,
              );
            }
            if (request.url.path.contains('/departure-groups/3/tracker')) {
              return http.Response(
                '{"status":"success","data":{"members":['
                '{"identity":{"id":1,"name":"Zara"},'
                '"last_location":{"latitude":21.4225,"longitude":39.8262}}]}}',
                200,
              );
            }
            return http.Response('{"status":"success","data":[]}', 200);
          }),
        ),
      );

      await tester.pumpWidget(MaterialApp(home: AdminMapsPage(api: api)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Cluster tetap ada (dari posisi anggota) ...
      expect(find.byKey(const Key('admin-group-marker-3')), findsOneWidget);

      await tester.tap(find.byKey(const Key('admin-group-marker-3')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // ... tetapi marker muthawwif tidak boleh muncul di titik jemaah.
      expect(find.byType(AdminMuthawwifMarker), findsNothing);
      expect(find.byKey(const Key('admin-member-marker-1')), findsOneWidget);
    });
  });

  group('F-05 — label grup tidak berulang', () {
    test('prefiks hanya ditambah sekali', () {
      expect(groupDisplayLabel('Rombongan A'), 'Rombongan A');
      expect(groupDisplayLabel('rombongan A'), 'rombongan A');
      expect(groupDisplayLabel('Grup A'), 'Grup A');
      expect(groupDisplayLabel('AGR-12'), 'Rombongan AGR-12');
      expect(groupDisplayLabel('  '), 'Rombongan');
      expect(groupDisplayLabel(null), 'Rombongan');
    });

    testWidgets('detail jemaah menampilkan Rombongan A, bukan ganda',
        (tester) async {
      const member = AdminTrackingMember(
        id: 3,
        name: 'Zara Anselma',
        locationText: 'Abraj Al Bait',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminJemaahDetailSheet(
              member: member,
              group: _group(muthawwifName: 'Ust. Felix', members: [member]),
              onClose: () {},
              onCallJemaah: () {},
              onCallMuthawwif: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Rombongan A'), findsOneWidget);
      expect(find.text('Rombongan Rombongan A'), findsNothing);

      await tester.pumpWidget(const SizedBox());
    });
  });

  group('F-06 — muthawwif kosong jujur', () {
    testWidgets('sheet admin menampilkan Belum ada muthawwif', (tester) async {
      final group = _group(muthawwifName: null, members: const [
        AdminTrackingMember(
          id: 1,
          name: 'Zara Anselma',
          locationText: 'Abraj Al Bait',
        ),
      ]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminMuthawwifSheet(
              group: group,
              onSelectMember: (_) {},
              onCallMuthawwif: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Belum ada muthawwif'), findsOneWidget);
      expect(find.text('Ust. Ahmad Fauzi'), findsNothing);
      expect(find.text('AF'), findsNothing);
      expect(group.muthawwifInitials, '?');
    });
  });
}
