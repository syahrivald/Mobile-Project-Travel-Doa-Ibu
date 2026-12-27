import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:mobile_project_doa_ibu/services/location_tracking_service.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';

/// Observasi build 14: setelah pengalih "Bagikan ke Rombongan" dimatikan,
/// reporter lokasi periodik masih mengirim `POST /me/location` ±20 detik
/// kemudian. Backend mencatat setiap POST lokasi sebagai status `available`,
/// sehingga status server kembali `available` walau pengguna sudah OFF.
/// Saat OFF reporter harus berhenti mengirim lokasi; saat ON kembali mengirim.
class _RecordingApi extends TravelApi {
  final sent = <Map<String, double>>[];

  @override
  Future<Map<String, dynamic>> sendLocation({
    required double latitude,
    required double longitude,
    double? accuracyM,
    DateTime? recordedAt,
  }) async {
    sent.add({'lat': latitude, 'lng': longitude});
    return {'received_at': DateTime.now().toIso8601String()};
  }

  @override
  Future<Map<String, dynamic>> sendLocationStatus({
    required String state,
    DateTime? reportedAt,
  }) async => {};
}

Position _position(double lat) => Position(
      latitude: lat,
      longitude: 107.6,
      timestamp: DateTime.now(),
      accuracy: 5,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

Future<void> _settle([int ms = 20]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('reporter berhenti mengirim lokasi saat berbagi OFF, lanjut saat ON', () async {
    final serviceStatus = StreamController<ServiceStatus>.broadcast();
    final positions = StreamController<Position>.broadcast();
    final reported = <String>[];
    final service = LocationTrackingService.forTest(
      serviceEnabled: () async => true,
      permissionAccess: ({required bool request}) async => LocationPermissionState.allowed,
      serviceStatusStream: () => serviceStatus.stream,
      positionStream: (_) => positions.stream,
      reportStatus: (state) async => reported.add(state),
    );
    addTearDown(() async {
      await service.stop();
      await serviceStatus.close();
      await positions.close();
    });
    final api = _RecordingApi();

    await service.start(api, userInitiated: true);
    await _settle();

    // ON: posisi pertama dikirim.
    positions.add(_position(21.42));
    await _settle();
    expect(api.sent, hasLength(1));

    // OFF: posisi berikutnya TIDAK dikirim (server tidak menerima available baru).
    service.setSharingEnabled(false);
    positions.add(_position(21.43));
    await _settle();
    expect(api.sent, hasLength(1),
        reason: 'saat OFF tidak boleh ada POST /me/location');
    expect(service.sharingEnabled, isFalse);

    // ON lagi: pengiriman langsung dilanjutkan.
    service.setSharingEnabled(true);
    positions.add(_position(21.44));
    await _settle();
    expect(api.sent, hasLength(2));
    expect(api.sent.last['lat'], 21.44);
    expect(service.sharingEnabled, isTrue);
  });
}
