import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/initial_landing_page.dart';
import 'package:mobile_project_doa_ibu/ui/widgets/design_frame.dart';

import 'support/test_fonts.dart';

/// UX-02: di 360x640 tombol LOGIN, Daftar, dan "Jelajahi tanpa akun" harus
/// terlihat utuh tanpa menggeser layar; di 414x896 tata letak Figma tetap.
void main() {
  setUpAll(() async {
    await installTestFonts();
  });

  TravelApi api() => TravelApi(
        ApiClient(
          httpClient: MockClient((request) async => http.Response(
                jsonEncode({'data': [], 'meta': {'current_page': 1, 'last_page': 1, 'total': 0}}),
                200,
                headers: {'content-type': 'application/json'},
              )),
          baseUrl: 'http://test/api/v1',
        ),
      );

  Future<void> pumpAt(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: InitialLandingPage(api: api(), onStart: () {}, onExploreAsGuest: () {}),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('360x640: LOGIN, Daftar, dan Jelajahi tanpa akun tampil utuh tanpa scroll', (tester) async {
    await pumpAt(tester, const Size(360, 640));

    for (final label in ['LOGIN', 'Daftar', 'Jelajahi tanpa akun']) {
      final rect = tester.getRect(find.text(label));
      expect(rect.top, greaterThanOrEqualTo(0), reason: '$label harus di dalam layar');
      expect(rect.bottom, lessThanOrEqualTo(640), reason: '$label terpotong di tepi bawah');
      expect(tester.getRect(find.text(label)).left, greaterThanOrEqualTo(0));
      expect(tester.getRect(find.text(label)).right, lessThanOrEqualTo(360));
    }
    await tester.tap(find.text('LOGIN'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('414x896 tetap memakai koordinat Figma asli (LOGIN di y=752)', (tester) async {
    await pumpAt(tester, const Size(414, 896));

    final login = tester.getRect(find.text('LOGIN'));
    expect(login.top, greaterThan(700), reason: 'mode ringkas tidak boleh aktif di layar tinggi');
    final frame = tester.getRect(find.byType(DesignFrame));
    expect(frame.width, closeTo(414, 1));
  });
}
