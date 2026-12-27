import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/core/storage/app_storage.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/profile_account_info_page.dart';
import 'package:mobile_project_doa_ibu/ui/profile_page.dart';

/// UX-14: struktur profil berkelompok, Keluar paling bawah, istilah Pembayaran
/// sesuai transfer manual, serta NIK/paspor/tanggal lahir tersinkron.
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

  TravelApi api() => TravelApi(ApiClient(
        baseUrl: 'http://test/api/v1',
        httpClient: MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/me/profile')) {
            return http.Response(
              jsonEncode({
                'name': 'Zara Anselma',
                'email': 'zara@traveldoaibu.test',
                'phone': '081200000003',
                'profile': {
                  'nik': '3201010101010001',
                  'birth_date': '1992-05-17',
                  'passport_number': 'C1234567',
                  'gender': 'P',
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (path.endsWith('/auth/me')) {
            return http.Response(
              jsonEncode({
                'data': {
                  'id': 3,
                  'name': 'Zara Anselma',
                  'email': 'zara@traveldoaibu.test',
                  'role': 'jemaah',
                  'is_admin': false,
                }
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('{"data":[]}', 200, headers: {'content-type': 'application/json'});
        }),
      ));

  testWidgets('Profil: judul Indonesia, kartu Pembayaran (bukan Digital Payment), Keluar paling bawah', (tester) async {
    tester.view.physicalSize = const Size(414, 896);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(home: ProfilePage(api: api(), onLogout: () {})));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Profil'), findsOneWidget);
    expect(find.text('Profile'), findsNothing);
    expect(find.text('Pembayaran'), findsOneWidget);
    expect(find.text('Digital Payment'), findsNothing);
    expect(find.text('Layanan Jemaah'), findsOneWidget);

    final yInfo = tester.getTopLeft(find.text('Informasi Akun')).dy;
    final ySos = tester.getTopLeft(find.text('Laporan SOS')).dy;
    final yKeluar = tester.getTopLeft(find.text('Keluar')).dy;
    expect(ySos, greaterThan(yInfo));
    expect(yKeluar, greaterThan(ySos), reason: 'Keluar harus setelah seluruh menu layanan');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Informasi Akun menampilkan NIK, paspor, dan tanggal lahir dari profil', (tester) async {
    tester.view.physicalSize = const Size(414, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(home: ProfileAccountInfoPage(api: api())));
    await tester.pumpAndSettle();

    expect(find.text('Tanggal Lahir'), findsOneWidget);
    expect(find.text('17 Mei 1992'), findsOneWidget);
    expect(find.text('NIK'), findsOneWidget);
    expect(find.text('3201010101010001'), findsOneWidget);
    expect(find.text('Nomor Paspor'), findsOneWidget);
    expect(find.text('C1234567'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
