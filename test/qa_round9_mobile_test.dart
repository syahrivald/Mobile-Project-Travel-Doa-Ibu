import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/models/models.dart';
import 'package:mobile_project_doa_ibu/services/location_tracking_service.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/jemaah_services_pages.dart';
import 'package:mobile_project_doa_ibu/ui/profile_account_info_page.dart';
import 'package:mobile_project_doa_ibu/ui/profile_page.dart';
import 'package:mobile_project_doa_ibu/ui/sos/sos_pages.dart';

class _Api extends TravelApi {
  _Api({
    this.profile = const {},
    this.idCard = const {},
    this.departure,
    this.sos = const [],
    this.updateError,
  });

  final Map<String, dynamic> profile;
  final Map<String, dynamic> idCard;
  final Map<String, dynamic>? departure;
  final List<Map<String, dynamic>> sos;
  final ApiException? updateError;
  int updateCalls = 0;
  Map<String, dynamic>? lastUpdate;

  @override
  Future<Map<String, dynamic>> getProfile() async => profile;

  @override
  Future<Map<String, dynamic>> updateProfile(Map<String, dynamic> fields) async {
    updateCalls++;
    lastUpdate = fields;
    if (updateError != null) throw updateError!;
    return profile;
  }

  @override
  Future<Map<String, dynamic>> getIdCard() async => idCard;

  @override
  Future<Map<String, dynamic>?> getMyDeparture() async => departure;

  @override
  Future<List<Map<String, dynamic>>> getSosReports({
    String? status,
    int? page,
    int perPage = 20,
  }) async => sos;
}

class _LocationApi extends TravelApi {
  @override
  Future<Map<String, dynamic>> sendLocation({
    required double latitude,
    required double longitude,
    double? accuracyM,
    DateTime? recordedAt,
  }) async => {'received_at': DateTime.now().toIso8601String()};

  @override
  Future<Map<String, dynamic>> sendLocationStatus({
    required String state,
    DateTime? reportedAt,
  }) async => {};
}

Future<void> _settle([int ms = 20]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

Map<String, dynamic> _profilePayload({
  bool nameAllowed = true,
  String? nameAvailableAt,
}) =>
    {
      'id': 3,
      'name': 'Zara Anselma',
      'email': 'zara@traveldoaibu.test',
      'phone': '081200000003',
      'role': 'jemaah',
      'profile': {'gender': 'P', 'birth_date': '1998-04-12'},
      'name_change': {'allowed': nameAllowed, 'available_at': nameAvailableAt},
    };

Map<String, dynamic> _idCardPayload({bool ready = true}) => ready
    ? {
        'ready': true,
        'missing': [],
        'card': {
          'card_number': 'TDI-J-000003',
          'jemaah': {
            'id': 3,
            'name': 'Zara Anselma',
            'gender': 'P',
            'birth_date': '1998-04-12',
            'passport_number': 'C1234567',
            'passport_expiry': '2031-08-30',
          },
          'package': {'id': 11, 'name': 'Paket Umrah 12 Hari'},
          'departure_group': {
            'id': 5,
            'name': 'Rombongan QA',
            'departure_date': '2027-01-05',
            'return_date': '2027-01-15',
            'flight_numbers': 'SV 821 / SV 822',
          },
          'airlines': ['Saudia'],
          'hotels': [
            {
              'text': 'Hotel Umat',
              'items': [
                {'text': 'Lantai 3'},
              ],
            },
          ],
          'muthawwif': {'name': 'Ust Felix', 'phone': '081200000002'},
          'tour_leader': {'name': 'Rizal Hakim', 'phone': '081234500000'},
          'travel_contact': {
            'name': 'Travel Doa Ibu',
            'whatsapp': '6282313072591',
            'phone': '021-12345678',
            'email': 'info@traveldoaibu.test',
          },
        },
      }
    : {
        'ready': false,
        'missing': [
          {'field': 'hotel', 'label': 'Hotel untuk keberangkatan ini belum ditetapkan.'},
        ],
        'card': null,
      };

Map<String, dynamic> _departurePayload() => {
      'id': 5,
      'name': 'Rombongan QA',
      'status': 'upcoming',
      'status_label': 'Akan berangkat',
      'departure_date': '2027-01-05',
      'return_date': '2027-01-15',
      'package': {'id': 11, 'name': 'Paket Umrah 12 Hari'},
      'muthawwif': {'id': 2, 'name': 'Ust Felix', 'phone': '081200000002'},
      'tour_leader': {'name': 'Rizal Hakim', 'phone': '081234500000'},
      'flight_numbers': 'SV 821 / SV 822',
      'transit_info': 'Transit Jeddah',
      'baggage_allowance': '30 kg',
      'meeting_point': 'Terminal 3 Soekarno-Hatta, pintu 2',
      'airlines': ['Saudia'],
      'hotels': [
        {
          'text': 'Hotel Umat',
          'items': [
            {'text': 'Lantai 3'},
          ],
        },
      ],
      'travel_contact': {
        'name': 'Travel Doa Ibu',
        'whatsapp': '6282313072591',
        'phone': '021-12345678',
        'email': 'info@traveldoaibu.test',
      },
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TravelApi.currentUser = AppUser(
      id: 3,
      name: 'Zara Anselma',
      email: 'zara@traveldoaibu.test',
      isAdmin: false,
      role: 'jemaah',
      roleLabel: 'Jemaah',
      phone: '081200000003',
    );
  });

  tearDown(() {
    TravelApi.currentUser = null;
  });

  group('A-30 — nama tidak bisa diubah sembarangan', () {
    testWidgets('ikon kunci + penolakan saat nama sedang cooldown 30 hari', (tester) async {
      final api = _Api(
        profile: _profilePayload(
          nameAllowed: false,
          nameAvailableAt: '2027-01-27T00:00:00+07:00',
        ),
      );
      await tester.pumpWidget(MaterialApp(
        home: ProfileAccountInfoPage(api: api, name: 'Zara Anselma'),
      ));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byIcon(Icons.edit_outlined), findsWidgets, reason: 'field lain tetap bisa diedit');

      await tester.tap(find.text('Nama Lengkap'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Ubah Nama Lengkap'), findsNothing);
      expect(find.textContaining('sekali dalam 30 hari'), findsOneWidget);
      expect(api.updateCalls, 0);
    });

    testWidgets('penolakan server tidak menampilkan pesan sukses palsu', (tester) async {
      final api = _Api(
        profile: _profilePayload(),
        updateError: ApiException(
          'Unprocessable',
          statusCode: 422,
          errors: const {
            'name': ['Nama hanya dapat diubah sekali dalam 30 hari.'],
          },
        ),
      );
      await tester.pumpWidget(MaterialApp(
        home: ProfileAccountInfoPage(api: api, name: 'Zara Anselma'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Nama Lengkap'));
      await tester.pumpAndSettle();
      expect(find.text('Ubah Nama Lengkap'), findsOneWidget);

      await tester.enterText(find.byType(TextField).last, 'Nama Baru');
      await tester.tap(find.text('Simpan Perubahan'));
      await tester.pumpAndSettle();

      expect(api.updateCalls, 1);
      expect(api.lastUpdate, {'name': 'Nama Baru'});
      expect(find.textContaining('berhasil diperbarui'), findsNothing);
      expect(find.textContaining('Gagal menyimpan Nama Lengkap'), findsOneWidget);
      expect(find.textContaining('sekali dalam 30 hari'), findsWidgets);
    });
  });

  group('A-31 — Kartu Identitas Digital di aplikasi', () {
    testWidgets('kartu siap menampilkan nama, hotel, telepon travel, dan nomor muthawwif', (tester) async {
      final api = _Api(idCard: _idCardPayload());
      await tester.pumpWidget(MaterialApp(home: IdCardPage(api: api)));
      await tester.pumpAndSettle();

      expect(find.text('Zara Anselma'), findsOneWidget);
      expect(find.text('TDI-J-000003'), findsOneWidget);
      expect(find.textContaining('Hotel Umat'), findsOneWidget);
      expect(find.text('Ust Felix'), findsOneWidget);
      expect(find.text('081200000002'), findsOneWidget);
      expect(find.textContaining('021-12345678'), findsOneWidget);
      expect(find.textContaining('Saudia'), findsOneWidget);
    });

    testWidgets('kartu belum siap menampilkan data yang kurang', (tester) async {
      final api = _Api(idCard: _idCardPayload(ready: false));
      await tester.pumpWidget(MaterialApp(home: IdCardPage(api: api)));
      await tester.pumpAndSettle();

      expect(find.text('Kartu belum siap'), findsOneWidget);
      expect(find.textContaining('Hotel untuk keberangkatan ini belum ditetapkan.'), findsOneWidget);
    });
  });

  group('A-36 — jadwal keberangkatan terpisah & lengkap', () {
    testWidgets('halaman jadwal memuat tour leader, titik kumpul, hotel, maskapai, kontak travel', (tester) async {
      tester.view.physicalSize = const Size(1000, 3200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final api = _Api(departure: _departurePayload());
      await tester.pumpWidget(MaterialApp(home: DepartureSchedulePage(api: api)));
      await tester.pumpAndSettle();

      expect(find.text('Jadwal Keberangkatan'), findsWidgets);
      expect(find.text('Rizal Hakim'), findsOneWidget);
      expect(find.text('081234500000'), findsOneWidget);
      expect(find.text('Terminal 3 Soekarno-Hatta, pintu 2'), findsOneWidget);
      expect(find.textContaining('Hotel Umat'), findsOneWidget);
      expect(find.textContaining('Saudia'), findsOneWidget);
      expect(find.textContaining('021-12345678'), findsOneWidget);
      expect(find.text('Akan berangkat'), findsOneWidget);
    });

    testWidgets('menu profil jemaah memisahkan Visa, Jadwal, Kartu Identitas, dan Laporan SOS', (tester) async {
      final api = _Api(profile: _profilePayload());
      await tester.pumpWidget(MaterialApp(
        home: ProfilePage(api: api, onLogout: () {}),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Visa'), findsOneWidget);
      expect(find.text('Jadwal Keberangkatan'), findsOneWidget);
      expect(find.text('Kartu Identitas Digital'), findsOneWidget);
      expect(find.text('Laporan SOS'), findsOneWidget);
      expect(find.text('Visa & Keberangkatan'), findsNothing);
    });
  });

  group('A-79 — status SOS terlihat oleh jemaah', () {
    Map<String, dynamic> report(int id, String status) => {
          'id': id,
          'status': status,
          'delivery': {'received_at': DateTime.now().toUtc().toIso8601String()},
          'location': {
            'available': true,
            'latitude': -6.976,
            'longitude': 107.6354,
            'recorded_at': DateTime.now().toUtc().toIso8601String(),
          },
          'group': {'departure_group': 'Rombongan QA'},
        };

    testWidgets('daftar SOS jemaah menampilkan Ditanggapi/Selesai dari server tanpa aksi petugas', (tester) async {
      final api = _Api(sos: [report(7, 'acknowledged'), report(6, 'resolved')]);
      await tester.pumpWidget(MaterialApp(
        home: SosListPage(api: api, title: 'Laporan SOS Saya', canHandle: false),
      ));
      await tester.pumpAndSettle();

      expect(find.text('Laporan SOS Saya'), findsOneWidget);
      expect(find.textContaining('Ditanggapi petugas'), findsOneWidget);
      expect(find.textContaining('· Selesai'), findsOneWidget);

      await tester.tap(find.textContaining('Ditanggapi petugas'));
      await tester.pumpAndSettle();

      expect(find.text('Ditanggapi petugas'), findsWidgets);
      expect(find.text('Tangani'), findsNothing);
      expect(find.text('Selesaikan'), findsNothing);
      expect(find.textContaining('sudah menanggapi'), findsOneWidget);
    });
  });

  group('A-41/A-43 — status GPS/izin pada layanan lokasi', () {
    test('GPS dimatikan tanpa siaran stream tetap terdeteksi lewat watchdog', () async {
      var enabled = true;
      var permission = LocationPermissionState.allowed;
      final statuses = <String>[];
      final serviceStatus = StreamController<ServiceStatus>.broadcast();
      final positions = StreamController<Position>.broadcast();
      final service = LocationTrackingService.forTest(
        serviceEnabled: () async => enabled,
        permissionAccess: ({required bool request}) async => permission,
        serviceStatusStream: () => serviceStatus.stream,
        positionStream: (_) => positions.stream,
        reportStatus: (state) async => statuses.add(state),
      );
      addTearDown(() async {
        await service.stop();
        await serviceStatus.close();
        await positions.close();
      });

      await service.start(_LocationApi(), userInitiated: true);
      await _settle();
      expect(service.state.value, LocationTrackingState.acquiring);

      enabled = false;
      await service.pollDeviceState();
      await _settle();
      expect(service.state.value, LocationTrackingState.gpsDisabled);
      expect(statuses, contains('gps_disabled'));

      enabled = true;
      await service.pollDeviceState();
      await _settle();
      expect(service.state.value, LocationTrackingState.acquiring);

      permission = LocationPermissionState.refused;
      await service.pollDeviceState();
      await _settle();
      expect(service.state.value, LocationTrackingState.permissionDenied);
      expect(statuses, contains('permission_denied'));
    });
  });
}
