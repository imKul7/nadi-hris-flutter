import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nadi_hris/live/api.dart';
import 'package:nadi_hris/live/live_app.dart';

class _Api extends NadiApi {
  final names = <String>[];
  @override
  Future<Map<String, dynamic>> call(String method, String path,
      {String? token, Map<String, dynamic>? body}) async {
    if (path == '/api/dashboard') return {'stats': {'active_staff': 2}};
    if (path == '/api/departments') {
      if (method == 'POST') names.add(body!['name'] as String);
      return {'departments': [for (final name in names) {'name':name,'id':17}]};
    }
    if (path == '/api/hrd/attendance') {
      return {'date':'2026-12-16','attendance':[
        {'name':'Dina','employee_id':'EMP-9','check_in_at':'2026-12-16T01:30:00Z'},
      ]};
    }
    throw StateError(path);
  }
}

Future<void> open(WidgetTester tester, String title) async {
  final session = LiveSession(api: _Api(), token:'test', user:{'role':'hrd'});
  await tester.pumpWidget(MaterialApp(home:LiveApp(session:session,onLogout:(){})));
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(find.text(title), 120, scrollable:find.byType(Scrollable).first);
  await tester.pumpAndSettle();
  await tester.tap(find.text(title));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('HRD saves a department and sees refreshed list', (tester) async {
    await open(tester,'Master departemen');
    await tester.tap(find.text('Tambah departemen'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField),'Logistik');
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();
    expect(find.text('Logistik'), findsOneWidget);
  });
  testWidgets('Daily summary shows WIB and pending checkout', (tester) async {
    await open(tester,'Rekap presensi');
    expect(find.text('1 hadir'), findsOneWidget);
    expect(find.textContaining('08:30'), findsOneWidget);
    expect(find.textContaining('1 belum check-out'), findsOneWidget);
  });
}
