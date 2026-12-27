import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_project_doa_ibu/core/api_client.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/assistant/assistant_panel.dart';

TravelApi _api(Future<http.Response> Function(http.Request) handler) => TravelApi(
      ApiClient(httpClient: MockClient(handler), baseUrl: 'https://staging.test/api/v1'),
    );

http.Response _json(Object body, [int code = 200]) => http.Response(
      jsonEncode(body),
      code,
      headers: {'content-type': 'application/json'},
    );

/// UX-13: status layanan jujur & jawaban out-of-scope lebih natural.
void main() {
  testWidgets('503: header berubah jadi "Tidak tersedia", bukan Online', (tester) async {
    final api = _api((_) async => _json({'message': 'Layanan sibuk'}, 503));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistantPanel(api: api))));
    expect(find.text('Online'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Halo');
    await tester.pump();
    await tester.tap(find.byTooltip('Kirim'));
    await tester.pumpAndSettle();

    expect(find.text('Tidak tersedia'), findsOneWidget);
    expect(find.text('Online'), findsNothing);
  });

  testWidgets('out_of_scope memakai kalimat natural, bukan template medis/hukum', (tester) async {
    final api = _api((_) async => _json({
          'data': {
            'status': 'out_of_scope',
            'message': 'Maaf, asisten tidak dapat memberi nasihat medis atau hukum.',
            'escalation': true,
          }
        }));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistantPanel(api: api))));
    await tester.enterText(find.byType(TextField), 'Apa resep rendang?');
    await tester.pump();
    await tester.tap(find.byTooltip('Kirim'));
    await tester.pumpAndSettle();

    expect(find.textContaining('di luar layanan Travel Doa Ibu'), findsOneWidget);
    expect(find.textContaining('nasihat medis atau hukum'), findsNothing);
    expect(find.textContaining('Hubungi Muthawwif'), findsOneWidget);
  });
}
