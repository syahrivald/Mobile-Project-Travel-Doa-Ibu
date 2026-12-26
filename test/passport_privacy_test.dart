import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mobile_project_doa_ibu/core/contact_privacy.dart';
import 'package:mobile_project_doa_ibu/models/muthawwif_models.dart';
import 'package:mobile_project_doa_ibu/services/travel_api.dart';
import 'package:mobile_project_doa_ibu/ui/jemaah_services_pages.dart';
import 'package:mobile_project_doa_ibu/ui/muthawwif/muthawwif_member_detail_page.dart';
import 'package:mobile_project_doa_ibu/ui/muthawwif/muthawwif_member_list_page.dart';
import 'support/muthawwif_fixtures.dart';

class _MuthawwifApi extends TravelApi {
  @override
  Future<List<Map<String, dynamic>>> getMuthawwifJemaah({
    String? query,
    int? departureGroupId,
  }) async {
    return [
      {
        'id': 101,
        'name': 'Zara Anselma',
        'is_leader': true,
        'passport_number': 'A1234567',
        'birth_date': '12 Januari 2004',
        'phone': '+62 812 3456 7890',
        'room_makkah': '101 (Double)',
        'room_madinah': '205 (Double)',
      },
    ];
  }
}

class _JemaahApi extends TravelApi {
  @override
  Future<Map<String, dynamic>> getProfile() async {
    return {
      'profile': {
        'visa_status': 'processing',
        'visa_number': 'V-778899',
        'visa_expiry': '2026-12-01',
        'passport_number': 'C1234567',
        'passport_expiry': '2031-08-30',
      },
      'departure_group': {
        'name': 'Rombongan A',
        'departure_date': '2026-11-07',
        'return_date': '2026-12-07',
        'tour_leader_name': 'Ust. Felix',
      },
    };
  }
}

void main() {
  testWidgets('detail anggota muthawwif tidak menampilkan paspor atau DOB', (
    tester,
  ) async {
    const member = MuthawwifMemberInfo(
      id: 101,
      name: 'Zara Anselma',
      roleLabel: 'Ketua Rombongan',
      isLeader: true,
      phone: '+62 812 3456 7890',
      roomMakkah: '101 (Double)',
      roomMadinah: '205 (Double)',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: MuthawwifMemberDetailPage(
          member: member,
          api: _MuthawwifApi(),
          group: sampleMuthawwifGroup(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Nomor Paspor'), findsNothing);
    expect(find.text('Tanggal Lahir'), findsNothing);
    expect(find.text('A1234567'), findsNothing);
    expect(find.text('12 Januari 2004'), findsNothing);
    // Nomor telepon juga PII: muthawwif tidak boleh menerimanya.
    expect(find.text('Nomor Telepon'), findsNothing);
    expect(find.text('+62 812 3456 7890'), findsNothing);
    expect(find.text('Kamar'), findsOneWidget);
  });

  testWidgets('admin tetap melihat nomor telepon anggota', (tester) async {
    const member = MuthawwifMemberInfo(
      id: 101,
      name: 'Zara Anselma',
      phone: '+62 812 3456 7890',
      roomMakkah: '101 (Double)',
      roomMadinah: '205 (Double)',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: MuthawwifMemberDetailPage(
          member: member,
          api: _MuthawwifApi(),
          group: sampleMuthawwifGroup(),
          viewerRole: MemberViewerRole.admin,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Nomor Telepon'), findsOneWidget);
    expect(find.text('+62 812 3456 7890'), findsOneWidget);
  });

  testWidgets(
    'paspor dari backend tidak dipakai sebagai kata kunci pencarian',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MuthawwifMemberListPage(
            api: _MuthawwifApi(),
            group: sampleMuthawwifGroup(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Zara Anselma'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'A1234567');
      await tester.pump();

      expect(find.text('Tidak ada anggota ditemukan'), findsOneWidget);
      expect(find.text('Zara Anselma'), findsNothing);
    },
  );

  testWidgets('halaman visa jemaah tidak menampilkan nomor paspor', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: VisaPage(api: _JemaahApi())),
    );
    await tester.pumpAndSettle();

    expect(find.text('V-778899'), findsOneWidget);
    expect(find.text('C1234567'), findsNothing);
    expect(find.text('Paspor'), findsNothing);
    expect(find.text('Masa paspor'), findsNothing);
  });
}
