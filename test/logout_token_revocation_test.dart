import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/core/storage/app_storage.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';

/// BUG-042: `TravelApi.logout()` dulu menghapus token SEBELUM `POST /auth/logout`
/// sehingga request tidak membawa Authorization → server 401 → token tidak dicabut.
/// Sekarang server dipanggil dengan token lama terpasang, baru token dibersihkan.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppStorage.instance.clear();
    TravelApi.currentUser = null;
  });

  tearDown(() {
    TravelApi.currentUser = null;
    AppStorage.instance.clear();
  });

  test('logout mengirim Authorization token lama ke server lalu membersihkan token', () async {
    final calls = <String>[];
    String? logoutAuth;
    final api = TravelApi(ApiClient(
      baseUrl: 'http://test/api/v1',
      httpClient: MockClient((request) async {
        calls.add(request.method);
        if (request.url.path.endsWith('/auth/logout')) {
          logoutAuth = request.headers['authorization'] ??
              request.headers['Authorization'];
          return http.Response(jsonEncode({'message': 'OK'}), 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('{"data":[]}', 200,
            headers: {'content-type': 'application/json'});
      }),
    ));
    AppStorage.instance.set('auth_token', 'token-lama-berlaku');
    api.client.token = 'token-lama-berlaku';
    TravelApi.currentUser = null;

    await api.logout();

    expect(calls, ['POST']);
    expect(logoutAuth, 'Bearer token-lama-berlaku',
        reason: 'POST /auth/logout wajib membawa token agar token dicabut server');
    expect(api.client.token, isNull);
    expect(AppStorage.instance.get('auth_token'), isNull);
    expect(AppStorage.instance.get('user_profile'), isNull);
  });

  test('server 401 saat logout: tetap logout lokal dan token dibersihkan', () async {
    final api = TravelApi(ApiClient(
      baseUrl: 'http://test/api/v1',
      httpClient: MockClient((request) async {
        expect(request.headers['authorization'] ?? request.headers['Authorization'],
            'Bearer token-kedaluwarsa');
        return http.Response('{"message":"Unauthenticated."}', 401,
            headers: {'content-type': 'application/json'});
      }),
    ));
    api.client.token = 'token-kedaluwarsa';

    await api.logout();

    expect(api.client.token, isNull);
    expect(TravelApi.currentUser, isNull);
    expect(AppStorage.instance.get('auth_token'), isNull);
  });

  test('gangguan jaringan saat logout: tidak melempar, token tetap dibersihkan', () async {
    final api = TravelApi(ApiClient(
      baseUrl: 'http://test/api/v1',
      httpClient: MockClient((_) async => throw Exception('socket down')),
    ));
    api.client.token = 'token-lama';

    await api.logout();

    expect(api.client.token, isNull);
    expect(AppStorage.instance.get('auth_token'), isNull);
  });

  test('pesan error koneksi tidak membocorkan URL API internal', () async {
    final api = TravelApi(ApiClient(
      baseUrl: 'http://127.0.0.1:8012/api/v1',
      httpClient: MockClient((_) async => throw Exception('socket down')),
    ));

    ApiException? caught;
    try {
      await api.settings();
    } on ApiException catch (e) {
      caught = e;
    }

    expect(caught, isNotNull);
    expect(caught!.message, 'Tidak dapat terhubung ke server. Periksa koneksi lalu coba lagi.');
    expect(caught.message.contains('127.0.0.1'), isFalse);
    expect(caught.message.contains('http'), isFalse);
  });
}
