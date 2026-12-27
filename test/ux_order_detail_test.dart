import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_project_doa_ibu/services/ticket_service.dart';
import 'package:mobile_project_doa_ibu/ui/ticket_page.dart';

/// UX-11: detail order tidak boleh menampilkan kode penerbangan karangan
/// ("EK 357 · EK 318") yang bertentangan dengan nama maskapai.
void main() {
  test('flightCodePair memakai nomor penerbangan nyata, bukan kode contoh', () {
    final active = TicketService.instance.getActiveTickets();
    expect(active, isNotEmpty);
    for (final ticket in active) {
      expect(ticket.flightCodePair, isNot('EK 357 · EK 318'));
      expect(ticket.flightCodePair, ticket.flightNumber.trim());
    }
  });

  testWidgets('Detail Order tidak menampilkan kode penerbangan karangan', (tester) async {
    tester.view.physicalSize = const Size(414, 896);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: TicketPage()))));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Lihat Detail').first);
    await tester.pumpAndSettle();

    expect(find.text('Detail Pesanan'), findsOneWidget);
    expect(find.textContaining('EK 357'), findsNothing);
    expect(find.textContaining('EM 123'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
