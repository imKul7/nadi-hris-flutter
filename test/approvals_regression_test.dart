import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nadi_hris/live/api.dart';
import 'package:nadi_hris/live/live_app.dart';

class FakeNadiApi extends NadiApi {
  FakeNadiApi({
    List<Map<String, dynamic>>? initialApprovals,
    this.decisionDelay = Duration.zero,
  }) : approvals = initialApprovals ??
            [
              {
                'id': 3,
                'user_id': 1,
                'employee_name': 'Raka Pratama',
                'employee_id': 'EMP-00042',
                'kind': 'cuti',
                'start_date': '2026-12-14',
                'end_date': '2026-12-15',
                'reason': 'keperluan keluarga',
                'status': 'menunggu_manajer',
              },
            ];

  List<Map<String, dynamic>> approvals;
  final Duration decisionDelay;
  final List<({String method, String path, Map<String, dynamic>? body})> calls =
      [];

  @override
  Future<Map<String, dynamic>> call(
    String method,
    String path, {
    String? token,
    Map<String, dynamic>? body,
  }) async {
    calls.add((method: method, path: path, body: body));
    if (method == 'GET' && path == '/api/attendance/today') {
      return {'attendance': null};
    }
    if (method == 'GET' && path == '/api/dashboard') {
      return {
        'stats': {
          'attendance_today': 1,
          'pending_requests': approvals.length,
          'pending_approvals': approvals.length,
          'my_pending_requests': 0,
        },
      };
    }
    if (method == 'GET' && path == '/api/approvals') {
      return {
        'requests': approvals.map((e) => Map<String, dynamic>.from(e)).toList(),
      };
    }
    if (method == 'POST' &&
        (path.endsWith('/approve') || path.endsWith('/reject'))) {
      if (decisionDelay > Duration.zero) {
        await Future<void>.delayed(decisionDelay);
      }
      final id = int.parse(path.split('/')[3]);
      approvals.removeWhere((r) => r['id'] == id);
      return {
        'request': {
          'id': id,
          'status': path.endsWith('/approve') ? 'menunggu_kepala' : 'ditolak',
        },
      };
    }
    if (method == 'POST' && path == '/api/me/password') {
      return {'ok': true};
    }
    return {'ok': true};
  }
}

LiveSession _managerSession(FakeNadiApi api) => LiveSession(
      api: api,
      token: 'fake-token-for-widget-test-1234567890',
      user: {
        'id': 2,
        'employee_id': 'MGR-00001',
        'name': 'Maya Putri',
        'email': 'maya@nadi.test',
        'role': 'manajer',
        'department_id': 1,
        'department_name': 'Quality Control',
      },
    );

Future<void> _openApprovals(WidgetTester tester, FakeNadiApi api) async {
  await tester.pumpWidget(
    MaterialApp(
      home: LiveApp(
        session: _managerSession(api),
        onLogout: () {},
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    find.text('Pusat persetujuan'),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.tap(find.text('Pusat persetujuan'));
  await tester.pumpAndSettle();
  expect(find.text('Raka Pratama'), findsOneWidget);
}

void main() {
  testWidgets('menyetujui pengajuan dengan catatan tanpa framework exception',
      (tester) async {
    final api = FakeNadiApi();
    await _openApprovals(tester, api);

    await tester.tap(find.text('Setujui'));
    await tester.pumpAndSettle();
    expect(find.text('Setujui pengajuan?'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('approval_note_field')),
      'oke semoga bersenang sama keluarga',
    );
    await tester.tap(find.byKey(const Key('approval_confirm_button')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final approveCalls = api.calls
        .where((c) => c.method == 'POST' && c.path == '/api/requests/3/approve')
        .toList();
    expect(approveCalls.length, 1);
    expect(approveCalls.first.body?['note'], 'oke semoga bersenang sama keluarga');
    expect(find.text('00 pengajuan'), findsOneWidget);
    expect(find.text('Raka Pratama'), findsNothing);
  });

  testWidgets('menyetujui pengajuan tanpa catatan berhasil dan refresh data',
      (tester) async {
    final api = FakeNadiApi();
    await _openApprovals(tester, api);

    await tester.tap(find.text('Setujui'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('approval_confirm_button')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final approveCalls = api.calls
        .where((c) => c.method == 'POST' && c.path == '/api/requests/3/approve')
        .toList();
    expect(approveCalls.length, 1);
    expect(approveCalls.first.body?['note'], '');
    expect(find.text('00 pengajuan'), findsOneWidget);
  });

  testWidgets('menolak pengajuan dengan catatan berhasil tanpa exception',
      (tester) async {
    final api = FakeNadiApi();
    await _openApprovals(tester, api);

    await tester.tap(find.text('Tolak'));
    await tester.pumpAndSettle();
    expect(find.text('Tolak pengajuan?'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('approval_note_field')),
      'Jadwal tim sedang padat',
    );
    await tester.tap(find.byKey(const Key('approval_confirm_button')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final rejectCalls = api.calls
        .where((c) => c.method == 'POST' && c.path == '/api/requests/3/reject')
        .toList();
    expect(rejectCalls.length, 1);
    expect(rejectCalls.first.body?['note'], 'Jadwal tim sedang padat');
    expect(find.text('00 pengajuan'), findsOneWidget);
  });

  testWidgets('membatalkan dialog tidak memanggil API dan tidak ada exception',
      (tester) async {
    final api = FakeNadiApi();
    await _openApprovals(tester, api);

    await tester.tap(find.text('Setujui'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('approval_note_field')),
      'tidak jadi',
    );
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final decisionCalls = api.calls.where(
      (c) => c.method == 'POST' && (c.path.endsWith('/approve') || c.path.endsWith('/reject')),
    );
    expect(decisionCalls, isEmpty);
    expect(find.text('Raka Pratama'), findsOneWidget);
  });

  testWidgets('menutup dialog menggunakan tombol back tidak error dan tidak memanggil API',
      (tester) async {
    final api = FakeNadiApi();
    await _openApprovals(tester, api);

    await tester.tap(find.text('Setujui'));
    await tester.pumpAndSettle();
    expect(find.text('Setujui pengajuan?'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Setujui pengajuan?'), findsNothing);
    final decisionCalls = api.calls.where(
      (c) => c.method == 'POST' && (c.path.endsWith('/approve') || c.path.endsWith('/reject')),
    );
    expect(decisionCalls, isEmpty);
    expect(find.text('Raka Pratama'), findsOneWidget);
  });

  testWidgets('klik tombol berulang tidak membuka dialog ganda dan hanya memanggil API satu kali',
      (tester) async {
    final api = FakeNadiApi(decisionDelay: const Duration(milliseconds: 120));
    await _openApprovals(tester, api);

    // Rapid double tap on Setujui button before dialog transition finishes.
    await tester.tap(find.text('Setujui'));
    await tester.tap(find.text('Setujui'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);

    // Rapid double tap on confirm button inside dialog.
    await tester.tap(find.byKey(const Key('approval_confirm_button')));
    await tester.tap(find.byKey(const Key('approval_confirm_button')), warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final approveCalls = api.calls
        .where((c) => c.method == 'POST' && c.path == '/api/requests/3/approve')
        .toList();
    expect(approveCalls.length, 1);
    expect(find.text('00 pengajuan'), findsOneWidget);
  });

  testWidgets('bottom sheet ubah kata sandi menutup bersih tanpa controller exception',
      (tester) async {
    final api = FakeNadiApi();
    await tester.pumpWidget(
      MaterialApp(
        home: LiveApp(
          session: _managerSession(api),
          onLogout: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('live_tab_4')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Keamanan akun'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Keamanan akun'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('live_current_password')),
      'NadiDemo!2026',
    );
    await tester.enterText(
      find.byKey(const Key('live_new_password')),
      'NewSecurePass!2026',
    );
    await tester.tap(find.text('Simpan kata sandi'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final pwCalls = api.calls
        .where((c) => c.method == 'POST' && c.path == '/api/me/password')
        .toList();
    expect(pwCalls.length, 1);
  });

  testWidgets('responsive layout LiveApp tanpa overflow pada 320, 360, 390, dan 412px',
      (tester) async {
    const viewports = [
      Size(320, 640),
      Size(360, 800),
      Size(390, 844),
      Size(412, 915),
    ];
    for (final size in viewports) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = FakeNadiApi();
      await tester.pumpWidget(
        MaterialApp(
          home: LiveApp(
            session: _managerSession(api),
            onLogout: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Overflow pada $size');
    }
  });
}
