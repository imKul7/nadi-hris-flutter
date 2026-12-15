import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nadi_hris/live/api.dart';
import 'package:nadi_hris/live/live_app.dart';

class _DemoApi extends NadiApi {
  int checks = 0;
  @override
  Future<Map<String,dynamic>> call(String method,String path,
      {String? token,Map<String,dynamic>? body}) async {
    final office={'name':'Demo','latitude':-6.0,'longitude':107.0,'radius_m':350,'updated_at':'v1'};
    if(path=='/api/dashboard') return {'stats':<String,dynamic>{}};
    if(path=='/api/attendance/today') return {'attendance':null};
    if(path=='/api/office') return {'office':office};
    if(path=='/api/attendance/simulation'){
      final mode=body!['scenario'];
      return {'office':office,'distance_m':mode=='outside'?450:10,
        'accuracy_m':mode=='inaccurate'?150:5,'allowed':mode=='inside','reason':'Uji'};
    }
    if(path=='/api/attendance/check-in'){
      expect(body,{'scenario':'inside','office_version':'v1'});
      checks++;
      return {'attendance':{'check_in_demo':1}};
    }
    throw StateError(path);
  }
}

void main(){
  testWidgets('GPS mode is scoped to laptop and preview never saves attendance', (tester) async {
    tester.view.physicalSize=const Size(420,1100);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api=_DemoApi();
    final session=LiveSession(api:api,token:'test',user:{'role':'karyawan','name':'Raka'});
    await tester.pumpWidget(MaterialApp(home:LiveApp(session:session,onLogout:(){})));
    await tester.pumpAndSettle();
    Future<void> tap(String text) async {
      final f=find.text(text);
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }
    await tap('Buka Presensi GPS');
    const laptop = bool.fromEnvironment('NADI_LAPTOP');
    if(!laptop){
      expect(find.text('Dalam zona'),findsNothing);
      return;
    }
    for(final label in ['Luar zona','Akurasi rendah','Dalam zona']){
      await tap(label);
      await tap('Jalankan simulasi');
      expect(find.textContaining(label=='Dalam zona'?'Simulasi diterima':'Simulasi ditolak'),findsOneWidget);
      expect(api.checks,0);
    }
    await tap('Check-in simulasi');
    expect(api.checks,1);
    await tap('Lokasi aktual');
    expect(find.text('Check-in simulasi'),findsNothing);
  });
}
