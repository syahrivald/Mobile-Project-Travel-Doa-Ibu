import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/core/storage/app_storage.dart';
import 'package:mobile_project_doa_ibu/main.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/homepage_jemaah.dart';
import 'package:mobile_project_doa_ibu/ui/login_page.dart';
import 'package:mobile_project_doa_ibu/ui/register_page.dart';

/// UX-08: daftar dari halaman LOGIN tidak boleh mendarat di Login kosong;
/// "Masuk Sekarang" harus membawa user baru ke beranda dengan toast konteks baru.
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

  Map<String, dynamic> jemaahJson() => {
        'id': 77,
        'name': 'Budi Baru',
        'email': 'budi.baru@traveldoaibu.test',
        'phone': '081234560088',
        'role': 'jemaah',
        'role_label': 'Jemaah',
        'is_admin': false,
      };

  testWidgets('Login -> Daftar -> "Masuk Sekarang" masuk ke beranda, bukan Login kosong', (tester) async {
    tester.view.physicalSize = const Size(414, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final client = ApiClient(
      httpClient: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/auth/register')) {
          return http.Response(
            jsonEncode({'token': 'register_session_token', 'user': jemaahJson()}),
            201,
            headers: {'content-type': 'application/json'},
          );
        }
        if (path.endsWith('/auth/me')) {
          return http.Response(jsonEncode({'data': jemaahJson()}), 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response(
          jsonEncode({'data': [], 'meta': {'current_page': 1, 'last_page': 1, 'total': 0}}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
      baseUrl: 'http://test',
    );
    final api = TravelApi(client);

    await tester.pumpWidget(MaterialApp(home: RootNavigation(api: api)));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    await tester.tap(find.text('LOGIN'));
    await tester.pumpAndSettle();
    expect(find.byType(LoginPage), findsOneWidget);

    await tester.tap(find.text('Daftar').hitTestable().last);
    await tester.pumpAndSettle();
    expect(find.byType(RegisterPage), findsOneWidget);

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Budi Baru');
    await tester.enterText(fields.at(1), 'budi.baru@traveldoaibu.test');
    await tester.enterText(fields.at(2), '081234560088');
    await tester.enterText(fields.at(3), 'Rahasia12345');
    await tester.enterText(fields.at(4), 'Rahasia12345');
    await tester.tap(find.text('DAFTAR'));
    await tester.pumpAndSettle();

    expect(find.text('Pendaftaran Berhasil!'), findsOneWidget);
    await tester.tap(find.text('Masuk Sekarang'));
    await tester.pumpAndSettle();

    expect(find.byType(RegisterPage), findsNothing);
    expect(find.byType(LoginPage), findsNothing, reason: 'tidak boleh mendarat di layar LOGIN kosong');
    expect(find.byType(HomepageJemaah), findsOneWidget);
    expect(find.textContaining('Selamat datang, Budi Baru!'), findsOneWidget);
    expect(find.textContaining('Selamat datang kembali'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pump();
  });
}
