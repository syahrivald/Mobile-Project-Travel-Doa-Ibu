import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/jemaah_services_pages.dart';

/// UX-16: satu CTA unggah + ukuran berkas < 1 KB tidak tampil "0 KB".
void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });
  tearDownAll(() {
    GoogleFonts.config.allowRuntimeFetching = true;
  });

  TravelApi api({List<Map<String, dynamic>>? docs}) => TravelApi(ApiClient(
        baseUrl: 'http://test/api/v1',
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/documents')) {
            return http.Response(jsonEncode({'data': docs ?? []}), 200,
                headers: {'content-type': 'application/json'});
          }
          return http.Response('{"data":[]}', 200, headers: {'content-type': 'application/json'});
        }),
      ));

  testWidgets('dokumen 542 B tampil "542 B" dan hanya satu CTA unggah', (tester) async {
    tester.view.physicalSize = const Size(414, 896);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(
      home: DocumentsPage(api: api(docs: [
        {
          'id': 1,
          'document_type': 'paspor',
          'original_name': 'paspor.pdf',
          'file_name': 'paspor.pdf',
          'size': 542,
          'uploaded_at': '2026-12-26T10:00:00Z',
          'is_image': false,
        },
      ])),
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('542 B'), findsOneWidget);
    expect(find.textContaining('0 KB'), findsNothing);
    expect(find.text('Unggah Dokumen'), findsOneWidget);
    expect(find.byTooltip('Unggah dokumen'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('daftar kosong juga hanya satu CTA unggah', (tester) async {
    await tester.pumpWidget(MaterialApp(home: DocumentsPage(api: api())));
    await tester.pumpAndSettle();

    expect(find.text('Belum ada dokumen'), findsOneWidget);
    expect(find.text('Unggah sekarang'), findsNothing);
    expect(find.text('Unggah Dokumen'), findsOneWidget);
    expect(find.byTooltip('Unggah dokumen'), findsNothing);
  });
}
