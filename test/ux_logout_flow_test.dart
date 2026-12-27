import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/core/storage/app_storage.dart';
import 'package:mobile_project_doa_ibu/main.dart';
import 'package:mobile_project_doa_ibu/models/models.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/initial_landing_page.dart';
import 'package:mobile_project_doa_ibu/ui/profile_page.dart';

/// UX-15: setelah logout, aplikasi wajib meninggalkan Profil dan menghapus
/// identitas (tidak boleh tersisa "Jemaah"/"Hi, Jemah" palsu).
void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });
  tearDownAll(() {
    GoogleFonts.config.allowRuntimeFetching = true;
  });
  setUp(() {
    AppStorage.instance.clear();
    TravelApi.currentUser = null;
  });
  tearDown(() {
    TravelApi.currentUser = null;
    AppStorage.instance.clear();
  });

  testWidgets('logout dari Profil kembali ke layar sambutan dan membersihkan identitas', (tester) async {
    tester.view.physicalSize = const Size(414, 896);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    AppStorage.instance.set('auth_token', 'sesi-aktif');
    final user = AppUser(id: 77, name: 'Siti Uji', email: 'siti@traveldoaibu.test', isAdmin: false);
    final api = TravelApi(ApiClient(
      httpClient: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/auth/me')) {
          return http.Response(jsonEncode({'data': user.toJson()}), 200,
              headers: {'content-type': 'application/json'});
        }
        if (path.endsWith('/auth/logout')) {
          return http.Response('{}', 200, headers: {'content-type': 'application/json'});
        }
        if (path.endsWith('/me/profile')) {
          return http.Response(jsonEncode({'name': user.name, 'email': user.email, 'profile': {}}), 200,
              headers: {'content-type': 'application/json'});
        }
        if (path.endsWith('/packages')) {
          return http.Response(jsonEncode({'data': [], 'meta': {'current_page': 1, 'last_page': 1, 'total': 0}}),
              200, headers: {'content-type': 'application/json'});
        }
        return http.Response('{"data":[]}', 200, headers: {'content-type': 'application/json'});
      }),
      baseUrl: 'http://test/api/v1',
    ));
    TravelApi.currentUser = user;

    await tester.pumpWidget(MaterialApp(home: RootNavigation(api: api)));
    await tester.pumpAndSettle();

    expect(find.text('Hi, Siti Uji'), findsOneWidget);

    // Buka tab Profil lewat ikon navigasi bawah.
    await tester.tap(find.byIcon(Icons.person_outline).last);
    await tester.pumpAndSettle();
    expect(find.byType(ProfilePage), findsOneWidget);

    // Keluar → halaman konfirmasi → tombol Keluar.
    final menuKeluar = find.text('Keluar');
    await tester.scrollUntilVisible(menuKeluar, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(menuKeluar);
    await tester.pumpAndSettle();
    expect(find.text('Keluar dari Akun?'), findsOneWidget);

    await tester.tap(find.widgetWithText(ElevatedButton, 'Keluar'));
    await tester.pumpAndSettle();

    expect(find.byType(InitialLandingPage), findsOneWidget, reason: 'logout harus ke layar sambutan');
    expect(find.byType(ProfilePage), findsNothing);
    expect(find.text('Jemaah'), findsNothing, reason: 'identitas hantu tidak boleh tampil');
    expect(find.textContaining('Hi,'), findsNothing);
    expect(TravelApi.currentUser, isNull);
    expect(api.client.token, isNull);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
