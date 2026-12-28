import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mobile_project_doa_ibu/core/contact_privacy.dart';
import 'package:mobile_project_doa_ibu/models/models.dart';
import 'package:mobile_project_doa_ibu/models/muthawwif_models.dart';
import 'package:mobile_project_doa_ibu/services/location_tracking_service.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/maps_page.dart';
import 'package:mobile_project_doa_ibu/ui/muthawwif/muthawwif_member_detail_page.dart';
import 'package:mobile_project_doa_ibu/ui/profile_page.dart';
import 'package:mobile_project_doa_ibu/ui/widgets/floating_nav_metrics.dart';
import 'package:mobile_project_doa_ibu/ui/widgets/maps_canvas_view.dart';
import 'package:mobile_project_doa_ibu/ui/widgets/tracker_freshness.dart';
import 'support/muthawwif_fixtures.dart';

/// API palsu: getTracker mengembalikan payload apa adanya tanpa HTTP.
class _FakeApi extends TravelApi {
  _FakeApi(this.tracker);

  final Map<String, dynamic> tracker;

  @override
  Future<TrackerResult> getTracker() async => TrackerResult.ok(tracker);

  @override
  Future<Muthawwif?> myMuthawwif() async => null;

  @override
  Future<AppUser?> me() async => TravelApi.currentUser;

  @override
  Future<Map<String, dynamic>> getProfile() async => {};
}

Map<String, dynamic> _trackerPayload({
  required String updatedAtIso,
  String? groupCode = 'Rombongan A',
  String? locationState,
  List<Map<String, dynamic>> members = const [],
}) =>
    {
      'identity': {'name': 'Nadia Putri'},
      'group': {'code': groupCode},
      'members': members,
      if (locationState != null) 'location_status': {'state': locationState},
      'last_location': {
        'latitude': 21.4225,
        'longitude': 39.8262,
        'updated_at': updatedAtIso,
      },
    };

String _iso(Duration ago) =>
    DateTime.now().toUtc().subtract(ago).toIso8601String();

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

Future<void> _pumpFrames(WidgetTester tester, {int frames = 8}) async {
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
    );
  });

  tearDown(() {
    TravelApi.currentUser = null;
  });

  // =========================================================================
  // D-1 — Label header tidak lagi terpotong menjadi ~57 px
  // =========================================================================

  group('D-1 label penugasan di header peta', () {
    testWidgets('label penuh mendapat lebar layar dan boleh dua baris (402x874)',
        (tester) async {
      _useScreen(tester, const Size(402, 874));
      final api = _FakeApi(_trackerPayload(updatedAtIso: _iso(Duration.zero)));

      await tester.pumpWidget(MaterialApp(home: MapsPage(api: api)));
      await _pumpFrames(tester);

      final label = find.byKey(const Key('assignment-label'));
      expect(label, findsOneWidget);
      final text = tester.widget<Text>(label);
      expect(text.data, 'Rombongan A · belum ada muthawwif');
      expect(text.maxLines, 2);
      expect(text.softWrap, isTrue);
      // Bug lama: Flexible + Spacer membagi rata ruang → hanya ~57 px.
      expect(tester.getSize(label).width, greaterThan(180));
      // Ikon panah bawah hiasan yang tidak bisa ditekan sudah dihapus.
      expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('label tetap punya ruang di layar 360 dp tanpa overflow',
        (tester) async {
      _useScreen(tester, const Size(360, 800));
      final api = _FakeApi(_trackerPayload(updatedAtIso: _iso(Duration.zero)));

      await tester.pumpWidget(MaterialApp(home: MapsPage(api: api)));
      await _pumpFrames(tester);

      final label = find.byKey(const Key('assignment-label'));
      expect(tester.getSize(label).width, greaterThan(130));
      expect(tester.takeException(), isNull);
    });
  });

  // =========================================================================
  // D-2 — Safe area Profil: viewport berhenti di atas nav
  // =========================================================================

  group('D-2 safe area Profil', () {
    testWidgets(
        'konten tidak pernah di bawah nav + item terakhir berhenti di atas nav',
        (tester) async {
      const screen = Size(402, 874);
      const bottomInset = 24.0;
      _useScreen(tester, screen, bottomInset: bottomInset);

      await tester.pumpWidget(MaterialApp(
        home: ProfilePage(
          api: _FakeApi(_trackerPayload(updatedAtIso: _iso(Duration.zero))),
          onLogout: () {},
        ),
      ));
      await _pumpFrames(tester, frames: 12);

      final navTop = floatingNavTop(screen, bottomInset);
      final safeArea =
          tester.widget<Padding>(find.byKey(const Key('profile-nav-safe-area')));
      final padding = safeArea.padding as EdgeInsets;
      expect(
        padding.bottom,
        kFloatingNavHeight + kFloatingNavMargin + bottomInset + kFloatingNavGutter,
      );

      final viewport = tester.getRect(find.byKey(const Key('profile-scroll-view')));
      expect(viewport.bottom, lessThanOrEqualTo(navTop));

      await tester.drag(
        find.byKey(const Key('profile-scroll-view')),
        const Offset(0, -4000),
      );
      await tester.pumpAndSettle();

      final visa = tester.getRect(find.byKey(const Key('profile-menu-visa')));
      expect(visa.bottom, lessThanOrEqualTo(navTop - kFloatingNavGutter + 0.5));
      expect(visa.height, greaterThan(40));
    });

    testWidgets('lebar 360 dp tetap aman', (tester) async {
      _useScreen(tester, const Size(360, 800), bottomInset: 16);
      await tester.pumpWidget(MaterialApp(
        home: ProfilePage(
          api: _FakeApi(_trackerPayload(updatedAtIso: _iso(Duration.zero))),
          onLogout: () {},
        ),
      ));
      await _pumpFrames(tester, frames: 12);

      final navTop = floatingNavTop(const Size(360, 800), 16);
      final viewport = tester.getRect(find.byKey(const Key('profile-scroll-view')));
      expect(viewport.bottom, lessThanOrEqualTo(navTop));
      expect(tester.takeException(), isNull);
    });
  });

  // =========================================================================
  // D-3 — GPS off: status berubah, umur lokasi menua
  // =========================================================================

  group('D-3 GPS off dan umur label', () {
    test('gps_disabled dan acquisition_failed diterjemahkan ke pesan UI', () {
      expect(locationIssueLabel(serverState: 'gps_disabled'), 'GPS nonaktif');
      expect(
        locationIssueLabel(serverState: 'acquisition_failed'),
        'Lokasi gagal dibaca',
      );
      expect(locationIssueLabel(serverState: 'available'), isNull);
      expect(
        locationIssueLabel(deviceState: LocationTrackingState.gpsDisabled),
        'GPS nonaktif',
      );
    });

    test('gangguan GPS menang atas status device yang masih running', () {
      expect(
        locationHeadline(
          issue: 'GPS nonaktif',
          deviceState: LocationTrackingState.running,
          hasLocation: true,
          live: false,
          address: '',
        ),
        'GPS nonaktif',
      );
    });

    testWidgets('payload gps_disabled mengubah kartu alamat jadi GPS nonaktif',
        (tester) async {
      _useScreen(tester, const Size(402, 874));
      final api = _FakeApi(_trackerPayload(
        updatedAtIso: _iso(const Duration(minutes: 5)),
        locationState: 'gps_disabled',
      ));

      await tester.pumpWidget(MaterialApp(home: MapsPage(api: api)));
      await _pumpFrames(tester);

      expect(find.text('GPS nonaktif'), findsOneWidget);
      expect(find.text('Lokasi terakhir · 5 menit lalu'), findsOneWidget);
      expect(find.text('Live Tracking'), findsNothing);
    });

    testWidgets('umur label dihitung ulang dari updated_at oleh timer',
        (tester) async {
      final fixAt = DateTime(2026, 12, 1, 10, 0, 0);
      var now = fixAt.add(const Duration(seconds: 30));
      await tester.pumpWidget(MaterialApp(
        home: PresenceTicker(
          clock: () => now,
          builder: (context, at) =>
              Text(liveStatusLabel(live: false, fixAt: fixAt, now: at)),
        ),
      ));
      await tester.pump();
      expect(find.text('Lokasi terakhir · baru saja'), findsOneWidget);

      now = fixAt.add(const Duration(minutes: 1, seconds: 5));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Lokasi terakhir · 1 menit lalu'), findsOneWidget);

      now = fixAt.add(const Duration(minutes: 9));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Lokasi terakhir · 9 menit lalu'), findsOneWidget);
    });
  });

  // =========================================================================
  // D-4 — "Live" hanya untuk fix < 60 detik
  // =========================================================================

  group('D-4 ambang Live 59/60/61 detik', () {
    final fixAt = DateTime(2026, 12, 1, 10, 0, 0);

    test('59 detik masih live, 60 dan 61 detik tidak', () {
      expect(
        isLiveFix(
          hasLocation: true,
          fixAt: fixAt,
          now: fixAt.add(const Duration(seconds: 59)),
        ),
        isTrue,
      );
      expect(
        isLiveFix(
          hasLocation: true,
          fixAt: fixAt,
          now: fixAt.add(const Duration(seconds: 60)),
        ),
        isFalse,
      );
      expect(
        isLiveFix(
          hasLocation: true,
          fixAt: fixAt,
          now: fixAt.add(const Duration(seconds: 61)),
        ),
        isFalse,
      );
    });

    test('label status pada batas 59/60/61 detik', () {
      expect(
        liveStatusLabel(
          live: true,
          fixAt: fixAt,
          now: fixAt.add(const Duration(seconds: 59)),
        ),
        'Live Tracking',
      );
      expect(
        liveStatusLabel(
          live: false,
          fixAt: fixAt,
          now: fixAt.add(const Duration(seconds: 60)),
        ),
        'Lokasi terakhir · 1 menit lalu',
      );
      expect(
        liveStatusLabel(
          live: false,
          fixAt: fixAt,
          now: fixAt.add(const Duration(seconds: 61)),
        ),
        'Lokasi terakhir · 1 menit lalu',
      );
    });

    testWidgets('data 7 menit tidak pernah tampil sebagai Live Tracking',
        (tester) async {
      _useScreen(tester, const Size(402, 874));
      final api = _FakeApi(
        _trackerPayload(updatedAtIso: _iso(const Duration(minutes: 7))),
      );

      await tester.pumpWidget(MaterialApp(home: MapsPage(api: api)));
      await _pumpFrames(tester);

      expect(find.text('Live Tracking'), findsNothing);
      expect(find.text('Lokasi terakhir · 7 menit lalu'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('location-status'))).data,
        'Lokasi terakhir · 7 menit lalu',
      );
    });
  });

  // =========================================================================
  // D-5 — Baris anggota dan marker bisa di-tap
  // =========================================================================

  group('D-5 tap anggota dan marker', () {
    Map<String, dynamic> peer() => {
          'identity': {'name': 'Zara Anselma'},
          'last_location': {
            'latitude': 21.4230,
            'longitude': 39.8266,
            'updated_at': _iso(const Duration(minutes: 2)),
          },
        };

    testWidgets('baris anggota membuka detail dengan target minimal 44x44',
        (tester) async {
      _useScreen(tester, const Size(402, 874));
      final api = _FakeApi(_trackerPayload(
        updatedAtIso: _iso(Duration.zero),
        members: [peer()],
      ));

      await tester.pumpWidget(MaterialApp(home: MapsPage(api: api)));
      await _pumpFrames(tester);

      final row = find.byKey(const Key('peer-row-0'));
      expect(row, findsOneWidget);
      expect(tester.getSize(row).height, greaterThanOrEqualTo(44));

      await tester.tap(row);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('peer-detail-sheet')), findsOneWidget);
      expect(find.text('Zara Anselma'), findsWidgets);
      expect(find.text('21.4230 N, 39.8266 E'), findsWidgets);
    });

    testWidgets('marker anggota berukuran 64x64 dan meneruskan tap',
        (tester) async {
      _useScreen(tester, const Size(402, 874));
      Map<String, dynamic>? tapped;

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: MapsCanvasView(
            peerMembers: [peer()],
            userLat: 21.4225,
            userLng: 39.8262,
            onTapPeer: (p) => tapped = p,
          ),
        ),
      ));
      await _pumpFrames(tester);

      final marker = find.byKey(const Key('peer-marker-0'));
      expect(marker, findsOneWidget);
      final size = tester.getSize(marker);
      expect(size.width, greaterThanOrEqualTo(44));
      expect(size.height, greaterThanOrEqualTo(44));

      final gesture = tester.widget<GestureDetector>(marker);
      expect(gesture.behavior, HitTestBehavior.opaque);
      expect(gesture.onTap, isNotNull);

      gesture.onTap!.call();
      await tester.pump();
      expect(tapped?['identity']['name'], 'Zara Anselma');
    });
  });

  // =========================================================================
  // D-6 — Nomor telepon hanya untuk admin
  // =========================================================================

  group('D-6 privasi nomor telepon', () {
    const member = MuthawwifMemberInfo(
      id: 101,
      name: 'Zara Anselma',
      roleLabel: 'Ketua Rombongan',
      isLeader: true,
      phone: '+62 812 3456 7890',
      roomMakkah: '101 (Double)',
      roomMadinah: '205 (Double)',
    );

    test('kebijakan: hanya admin yang boleh melihat telepon', () {
      expect(canViewMemberPhone(MemberViewerRole.admin), isTrue);
      expect(canViewMemberPhone(MemberViewerRole.muthawwif), isFalse);
      expect(canViewMemberPhone(MemberViewerRole.jemaah), isFalse);
      expect(
        memberViewerRole(isAdmin: false, isMuthawwif: true),
        MemberViewerRole.muthawwif,
      );
      expect(
        memberViewerRole(isAdmin: true, isMuthawwif: false),
        MemberViewerRole.admin,
      );
    });

    testWidgets('muthawwif tidak melihat nomor telepon + tercatat di log',
        (tester) async {
      final logs = <String>[];
      final original = contactPrivacyLog;
      contactPrivacyLog = logs.add;
      addTearDown(() => contactPrivacyLog = original);

      await tester.pumpWidget(MaterialApp(
        home: MuthawwifMemberDetailPage(
          api: _FakeApi(_trackerPayload(updatedAtIso: _iso(Duration.zero))),
          member: member,
          group: sampleMuthawwifGroup(),
        ),
      ));
      await _pumpFrames(tester);

      expect(find.text('Nomor Telepon'), findsNothing);
      expect(find.text('+62 812 3456 7890'), findsNothing);
      expect(find.text('Kamar'), findsOneWidget);
      expect(
        logs.any((l) => l.contains('nomor telepon') && l.contains('muthawwif')),
        isTrue,
      );
    });

    testWidgets('admin tetap melihat nomor telepon', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: MuthawwifMemberDetailPage(
          api: _FakeApi(_trackerPayload(updatedAtIso: _iso(Duration.zero))),
          member: member,
          group: sampleMuthawwifGroup(),
          viewerRole: MemberViewerRole.admin,
        ),
      ));
      await _pumpFrames(tester);

      expect(find.text('Nomor Telepon'), findsOneWidget);
      expect(find.text('+62 812 3456 7890'), findsOneWidget);
    });
  });
}
