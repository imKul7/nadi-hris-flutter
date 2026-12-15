import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'api.dart';
import '../profile/photo.dart';
import '../profile/details.dart';
import '../firebase/nadi_firebase.dart';

class _C {
  static const navy=Color(0xFF12283F);
  static const blue=Color(0xFF245BE8);
  static const red=Color(0xFFE34E54);
  static const canvas=Color(0xFFF6F8FC);
  static const green=Color(0xFF11866B);
  static const grey=Color(0xFF71849A);
  static const line=Color(0xFFE1E8F2);
  static const amber=Color(0xFFB67813);
}

class LiveApp extends StatefulWidget {
  final LiveSession session;
  final VoidCallback onLogout;
  const LiveApp({super.key,required this.session,required this.onLogout});
  @override State<LiveApp> createState()=>_LiveAppState();
}
class _LiveAppState extends State<LiveApp> {
  int tab=0;
  int revision=0;
  StreamSubscription<dynamic>? _fcmSub;
  @override
  void initState() {
    super.initState();
    _fcmSub = NadiFirebase.listenForegroundMessages((title, body) {
      if (!mounted) return;
      _UI.toast(context, body.isEmpty ? title : '$title — $body');
      refresh();
    });
  }
  @override
  void dispose() {
    _fcmSub?.cancel();
    super.dispose();
  }
  void refresh(){if(mounted)setState(()=>revision++);}
  void changeTab(int index){setState(()=>tab=index);}
  void go(Widget page){Navigator.of(context).push(MaterialPageRoute(builder:(_)=>page)).then((_)=>refresh());}
  @override Widget build(BuildContext context){
    final s=widget.session;
    final pages=<Widget>[
      if(s.role=='hrd') _HrdHome(session:s,onOpen:go,revision:revision) else _Dashboard(session:s,onOpen:go,onTab:changeTab,revision:revision),
      _Requests(session:s,onCreate:()=>changeTab(2),revision:revision),
      if(s.role=='hrd') _Approvals(session:s) else _Apply(session:s,onSuccess:()=>changeTab(1)),
      _Schedule(session:s,revision:revision),
      _Profile(session:s,onLogout:() async {
        final fcmToken = NadiFirebase.registeredFcmToken;
        try {
          await s.api.call(
            'POST',
            '/api/logout',
            token: s.token,
            body: fcmToken != null ? {'fcm_token': fcmToken} : null,
          );
        } catch (_) {}
        await NadiFirebase.logout();
        widget.onLogout();
      }),
    ];
    final labels=['Beranda','Riwayat',s.role=='hrd'?'Persetujuan':'Pengajuan','Jadwal','Profil'];
    const icons=[Icons.home_outlined,Icons.history_rounded,Icons.description_outlined,Icons.calendar_month_outlined,Icons.person_outline];
    const active=[Icons.home_rounded,Icons.history_rounded,Icons.description_rounded,Icons.calendar_month_rounded,Icons.person_rounded];
    return Scaffold(backgroundColor:_C.canvas,
      body: SafeArea(child:AnimatedSwitcher(duration:const Duration(milliseconds:230),switchInCurve:Curves.easeOutCubic,
        transitionBuilder:(child,animation)=>FadeTransition(opacity:animation,child:SlideTransition(
          position:Tween<Offset>(begin:const Offset(.035,.012),end:Offset.zero).animate(animation),child:child)),
        child:KeyedSubtree(key:ValueKey(tab),child:pages[tab]))),
      bottomNavigationBar:SafeArea(top:false,child:Container(
        decoration:const BoxDecoration(color:Colors.white,border:Border(top:BorderSide(color:_C.line))),
        padding:const EdgeInsets.fromLTRB(5,4,5,4),height:70,
        child:Row(children:List.generate(5,(i)=>Expanded(child:InkWell(
          key:Key('live_tab_$i'),borderRadius:BorderRadius.circular(14),onTap:()=>changeTab(i),
          child:Column(mainAxisAlignment:MainAxisAlignment.center,mainAxisSize:MainAxisSize.min,children:[
            AnimatedContainer(duration:const Duration(milliseconds:210),curve:Curves.easeOut,
              padding:const EdgeInsets.symmetric(horizontal:10,vertical:3),
              decoration:BoxDecoration(color:tab==i?const Color(0xFFE8EFFF):Colors.transparent,borderRadius:BorderRadius.circular(12)),
              child:Icon(tab==i?active[i]:icons[i],size:20,color:tab==i?_C.navy:_C.grey)),
            const SizedBox(height:2),Text(labels[i],maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:10,fontWeight:tab==i?FontWeight.w800:FontWeight.w500,
              color:tab==i?_C.navy:_C.grey)),
          ]))))))),
    );
  }
}

class _UI {
  static Widget text(String t,{double size=13,Color color=_C.navy,FontWeight weight=FontWeight.w500})=>
    Text(t,style:TextStyle(fontSize:size,color:color,fontWeight:weight,height:1.35));
  static Widget title(String t,{double size=24})=>text(t,size:size,weight:FontWeight.w800);
  static Widget panel(Widget child,{Color color=Colors.white,EdgeInsets? padding})=>Container(width:double.infinity,
    padding:padding??const EdgeInsets.all(17),decoration:BoxDecoration(color:color,borderRadius:BorderRadius.circular(18),
    border:Border.all(color:color==Colors.white?_C.line:color)),child:child);
  static Widget bigButton(String label,VoidCallback? onTap,{IconData? icon,Color bg=_C.blue})=>SizedBox(width:double.infinity,height:48,
    child:FilledButton(onPressed:onTap,style:FilledButton.styleFrom(backgroundColor:bg,
      padding:const EdgeInsets.symmetric(horizontal:12),
      shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(12))),child:Row(mainAxisAlignment:MainAxisAlignment.center,mainAxisSize:MainAxisSize.min,
      children:[if(icon!=null)...[Icon(icon,size:18),const SizedBox(width:8)],Flexible(child:Text(label,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontWeight:FontWeight.w700)))])));
  static Widget stat(String caption,String value,{Color color=_C.blue})=>Expanded(child:panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Icon(Icons.insights_outlined,color:color,size:20),const SizedBox(height:6),title(value,size:23),
    text(caption,size:11,color:_C.grey)])));
  static Widget chip(String name,{Color bg=const Color(0xFFE8EFFF),Color fg=_C.blue})=>Container(
    padding:const EdgeInsets.symmetric(horizontal:12,vertical:6),decoration:BoxDecoration(color:bg,borderRadius:BorderRadius.circular(30)),
    child:text(name,size:11,color:fg,weight:FontWeight.w700));
  static Color statusColor(String status)=> status=='disetujui'?_C.green:status=='ditolak'?_C.red:_C.amber;
  static String statusText(String status)=>switch(status){
    'menunggu_manajer'=>'Menunggu Manajer','menunggu_kepala'=>'Menunggu Kepala Departemen','menunggu_hrd'=>'Menunggu HRD',
    'disetujui'=>'Disetujui','ditolak'=>'Ditolak',_=>status};
  static void toast(BuildContext context,String message){if(!context.mounted)return;ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()..showSnackBar(SnackBar(content:Text(message),behavior:SnackBarBehavior.floating));}
  static Widget loading()=>const Padding(padding:EdgeInsets.all(50),child:Center(child:CircularProgressIndicator()));
  static Widget error(String e,VoidCallback retry)=>panel(Column(children:[const Icon(Icons.error_outline,color:_C.red),const SizedBox(height:8),
    text(e,color:_C.red),TextButton(onPressed:retry,child:const Text('Coba lagi'))]));
}
class _Page extends StatelessWidget {
  final String title,caption;
  final List<Widget> children;
  final Widget? trailing;
  const _Page({required this.title,required this.caption,required this.children}) : trailing = null;
  @override Widget build(BuildContext context)=>ListView(padding:const EdgeInsets.fromLTRB(20,24,20,30),children:[
    Row(children:[Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[_UI.title(title),
      const SizedBox(height:5),_UI.text(caption,size:12,color:_C.grey)])),if(trailing!=null)trailing!]),
    const SizedBox(height:23),...children]);
}
class _Load extends StatefulWidget {
  final Future<Map<String,dynamic>> Function() get;
  final Widget Function(Map<String,dynamic>) builder;
  final int revision;
  const _Load({required this.get,required this.builder,this.revision=0});
  @override State<_Load> createState()=>_LoadState();
}
class _LoadState extends State<_Load>{
  late Future<Map<String,dynamic>> future;
  @override void initState(){super.initState();future=widget.get();}
  @override void didUpdateWidget(covariant _Load old){super.didUpdateWidget(old);if(old.revision!=widget.revision)future=widget.get();}
  @override Widget build(BuildContext context)=>FutureBuilder<Map<String,dynamic>>(future:future,builder:(context,s){
    if(s.connectionState!=ConnectionState.done)return _UI.loading();
    if(s.hasError)return _UI.error(s.error.toString(),()=>setState(()=>future=widget.get()));
    return widget.builder(s.data??{});
  });
}
String _time(String? iso){if(iso==null)return '--:--';try{final d=DateTime.parse(iso).toUtc().add(const Duration(hours:7));return '${d.hour.toString().padLeft(2,'0')}:${d.minute.toString().padLeft(2,'0')}';}catch(_){return '--:--';}}
Map<String,dynamic> _cast(dynamic value)=>(value as Map).cast<String,dynamic>();
List<Map<String,dynamic>> _rows(dynamic value)=>(value as List? ?? []).map(_cast).toList();

class _Dashboard extends StatefulWidget {
  final LiveSession session;
  final void Function(Widget) onOpen;
  final void Function(int) onTab;
  final int revision;
  const _Dashboard({required this.session,required this.onOpen,required this.onTab,this.revision=0});
  @override State<_Dashboard> createState()=>_DashboardState();
}
class _DashboardState extends State<_Dashboard>{
  int version=0;
  Future<Map<String,dynamic>> load()async{
    final s=widget.session;
    final today=await s.api.call('GET','/api/attendance/today',token:s.token);
    final dashboard=await s.api.call('GET','/api/dashboard',token:s.token);
    return {'attendance':today['attendance'],'stats':dashboard['stats']};
  }
  @override Widget build(BuildContext context)=>_Load(get:load,revision:version+widget.revision,builder:(data){
    final s=widget.session;final at=data['attendance'];final stats=_cast(data['stats']);
    return _Page(title:'Selamat bekerja,',caption:'Satu ritme. Untuk seluruh tim.',children:[
      _UI.title('${s.name.split(' ').first}.',size:25),const SizedBox(height:12),
      _UI.chip('${_roleName(s.role)} · ${s.department}'),const SizedBox(height:24),
      Container(padding:const EdgeInsets.all(20),decoration:BoxDecoration(color:_C.navy,
        borderRadius:BorderRadius.circular(19),border:const Border(top:BorderSide(color:_C.blue,width:4))),child:Column(
        crossAxisAlignment:CrossAxisAlignment.start,children:[
          _UI.text('PRESENSI HARI INI',size:11,color:const Color(0xFFB9CADA),weight:FontWeight.w700),
          const SizedBox(height:9),_UI.text(at==null?'Belum check-in':'Masuk ${_time(_cast(at)['check_in_at'] as String?)}',
            size:28,color:Colors.white,weight:FontWeight.w800),const SizedBox(height:10),
          _UI.chip(at==null?'Menunggu presensi':(_cast(at)['check_out_at']==null?'Sedang bekerja':'Sudah check-out'),
            bg:const Color(0xFF194F52),fg:const Color(0xFFA5ECD7)),
          const SizedBox(height:18),_UI.bigButton('Buka Presensi GPS',()=>widget.onOpen(_Attendance(session:s)),icon:Icons.my_location),
        ])),const SizedBox(height:22),
      _UI.title('Ringkasan kerja',size:17),const SizedBox(height:12),
      Row(children:[_UI.stat('Presensi hari ini', '${stats['attendance_today']??0}',color:_C.blue),
        const SizedBox(width:10),_UI.stat(
          ['manajer','kepala_departemen'].contains(s.role)?'Perlu persetujuan':'Pengajuan saya',
          '${['manajer','kepala_departemen'].contains(s.role)?(stats['pending_approvals']??stats['pending_requests']??0):(stats['my_pending_requests']??stats['pending_requests']??0)}',
          color:_C.red)]),
      const SizedBox(height:22),_UI.title('Aksi cepat',size:17),const SizedBox(height:10),
      _Action(Icons.history_toggle_off,'Riwayat presensi','Catatan check-in & check-out dari database',()=>widget.onOpen(_AttendanceHistory(session:s))),
      const SizedBox(height:10),_Action(Icons.add_circle_outline,'Buat pengajuan','Cuti, izin, sakit, dan lembur',()=>widget.onTab(2)),
      if(['manajer','kepala_departemen','hrd'].contains(s.role)) ...[
        const SizedBox(height:10),_Action(Icons.fact_check_outlined,'Pusat persetujuan','Keputusan sesuai tingkat otorisasi',
          ()=>widget.onOpen(_Approvals(session:s))),
      ],
      const SizedBox(height:10),_Action(Icons.calendar_today_outlined,'Lihat jadwal','Jadwal shift dari database',()=>widget.onTab(3)),
      const SizedBox(height:14),TextButton.icon(onPressed:()=>setState(()=>version++),icon:const Icon(Icons.refresh),label:const Text('Segarkan data')),
    ]);
  });
}
String _roleName(String role)=>switch(role){'manajer'=>'Manajer Bagian','kepala_departemen'=>'Kepala Departemen','hrd'=>'HRD',_=>'Karyawan'};
class _Action extends StatelessWidget{
  final IconData icon;final String title,desc;final VoidCallback onTap;
  const _Action(this.icon,this.title,this.desc,this.onTap);
  @override Widget build(BuildContext context)=>Material(color:Colors.white,borderRadius:BorderRadius.circular(16),
    child:InkWell(borderRadius:BorderRadius.circular(16),onTap:onTap,child:Container(padding:const EdgeInsets.all(14),
      decoration:BoxDecoration(border:Border.all(color:_C.line),borderRadius:BorderRadius.circular(16)),
      child:Row(children:[Container(width:39,height:39,decoration:BoxDecoration(color:const Color(0xFFEAF0FF),
        borderRadius:BorderRadius.circular(12)),child:Icon(icon,color:_C.blue)),const SizedBox(width:12),
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[_UI.text(title,weight:FontWeight.w700),
          _UI.text(desc,size:11,color:_C.grey)])),const Icon(Icons.chevron_right_rounded,color:_C.grey)]))));
}

const _laptopDemo = bool.fromEnvironment('NADI_LAPTOP');
const _modes = {
  'actual': 'Lokasi aktual',
  'inside': 'Dalam zona',
  'outside': 'Luar zona',
  'inaccurate': 'Akurasi rendah',
};

String _simulationNote(Map<String,dynamic> row) {
  final parts = [if(row['check_in_demo']==1) 'masuk', if(row['check_out_demo']==1) 'pulang'];
  return parts.isEmpty ? '' : 'SIMULASI GPS · ${parts.join(' dan ')}';
}

class _Attendance extends StatefulWidget{
  final LiveSession session;
  const _Attendance({required this.session});
  @override State<_Attendance> createState()=>_AttendanceState();
}
class _AttendanceState extends State<_Attendance>{
  String mode = 'actual';
  Map<String,dynamic>? preview;
  bool get simulating => _laptopDemo && mode != 'actual';
  bool get previewAllowed => preview?['allowed'] == true;

  Future<void> simulate() async {
    if (busy || !simulating) return;
    setState(() { busy = true; preview = null; message = 'Menghitung jarak di server…'; });
    try {
      await readOffice();
      if (!mounted) return;
      final result = await widget.session.api.call('POST','/api/attendance/simulation',
        token:widget.session.token, body:{'scenario':mode});
      if (!mounted) return;
      setState(() {
        preview = result;
        office = _cast(result['office']);
        message = result['allowed']==true
          ? 'Simulasi diterima. Presensi baru tercatat setelah tombol check-in atau check-out ditekan.'
          : 'Simulasi ditolak. ${result['reason']}.';
      });
    } catch (e) {
      if (mounted) setState(() => message = e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Position? position;
  Map<String,dynamic>? office,attendance;
  bool busy=false;
  String message='Tekan periksa GPS untuk membaca lokasi secara langsung.';
  @override void initState(){super.initState();load();}
  Future<void> load()async{
    setState(()=>busy=true);
    try{await readOffice();}
    catch(e){if(mounted)setState(()=>message=e.toString());}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> readOffice()async{
    final o=await widget.session.api.call('GET','/api/office',token:widget.session.token);
    final a=await widget.session.api.call('GET','/api/attendance/today',token:widget.session.token);
    if(mounted)setState((){office=_cast(o['office']);attendance=a['attendance']==null?null:_cast(a['attendance']);});
  }
  Future<void> gps()async{
    if(busy)return;
    setState((){busy=true;position=null;message='Memperbarui zona kantor dan GPS…';});
    try{
      await readOffice();
      if(!mounted)return;
      if(!await Geolocator.isLocationServiceEnabled())throw Exception('Layanan lokasi perangkat belum aktif');
      var perm=await Geolocator.checkPermission();
      if(perm==LocationPermission.denied)perm=await Geolocator.requestPermission();
      if(perm==LocationPermission.denied||perm==LocationPermission.deniedForever)throw Exception('Izin lokasi belum diberikan');
      Position? p;
      try {
        p=await Geolocator.getCurrentPosition(locationSettings:const LocationSettings(accuracy:LocationAccuracy.high,timeLimit:Duration(seconds:20)));
      } on TimeoutException {
        if(kIsWeb)throw Exception('Lokasi belum ditemukan. Izinkan lokasi di browser dan Windows lalu coba lagi.');
        p=await Geolocator.getLastKnownPosition();
        if (p==null) {
          throw Exception('Waktu tunggu GPS habis. Pastikan layanan lokasi aktif atau kirim ulang koordinat GPS.');
        }
        if (DateTime.now().difference(p.timestamp).abs() > const Duration(minutes: 2)) {
          throw Exception('Lokasi GPS terakhir sudah kedaluwarsa (>2 menit). Aktifkan GPS dan coba lagi.');
        }
      }
      if(mounted)setState((){position=p;message='Lokasi GPS diperbarui. Akurasi ±${p!.accuracy.toStringAsFixed(0)} m.';});
    }catch(e){if(mounted)setState(()=>message=e.toString());}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> action(String type)async{
    if(busy)return;
    if(position!=null && DateTime.now().difference(position!.timestamp).abs()>const Duration(minutes:2)){
      setState((){position=null;message='Lokasi sudah kedaluwarsa. Periksa GPS kembali.';});
      return;
    }
    if(simulating ? !previewAllowed : position==null){
      _UI.toast(context,'Periksa lokasi terlebih dahulu.');return;
    }
    setState(()=>busy=true);
    try{
      final r=await widget.session.api.call('POST','/api/attendance/$type',token:widget.session.token,
        body:simulating ? {'scenario':mode,'office_version':office!['updated_at']} : {
        'latitude':position!.latitude,'longitude':position!.longitude,'accuracy_m':position!.accuracy});
      if(mounted){setState((){attendance=_cast(r['attendance']);position=null;preview=null;message=simulating?'Simulasi tersimpan. Jalankan lagi untuk transaksi berikutnya.':'Presensi tersimpan. Periksa GPS lagi untuk transaksi berikutnya.';});_UI.toast(context,'${type=='check-in'?'Check-in':'Check-out'} tersimpan di database.');}
    }catch(e){if(mounted)_UI.toast(context,e.toString());}
    finally{if(mounted)setState(()=>busy=false);}
  }
  @override Widget build(BuildContext context){
    final p=position,o=office;
    final accuracy=simulating?(preview?['accuracy_m'] as num?)?.toDouble():p?.accuracy;
    final dist=simulating?(preview?['distance_m'] as num?)?.toDouble():p!=null&&o!=null?Geolocator.distanceBetween(p.latitude,p.longitude,
      (o['latitude'] as num).toDouble(),(o['longitude'] as num).toDouble()):null;
    final radius=o==null?350.0:(o['radius_m'] as num).toDouble();
    final allowed=simulating ? previewAllowed
      : dist!=null && accuracy!=null && accuracy<=100 && dist+accuracy<=radius;
    return Scaffold(appBar:AppBar(title:const Text('Presensi GPS'),backgroundColor:_C.canvas),
      backgroundColor:_C.canvas,body:ListView(padding:const EdgeInsets.all(20),children:[
        _UI.title('Validasi lokasi kerja'),
        if (_laptopDemo) ...[
          const SizedBox(height:12),
          _UI.panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            _UI.text('Sumber lokasi',weight:FontWeight.w800),
            const SizedBox(height:8),
            Wrap(spacing:8,runSpacing:6,children:[
              for(final option in _modes.entries)
                ChoiceChip(label:Text(option.value),selected:mode==option.key,
                  onSelected:busy?null:(_){
                    setState((){
                      mode=option.key;
                      preview=null;
                      position=null;
                      message=simulating?'Jalankan simulasi untuk memeriksa skenario.':'Tekan periksa GPS untuk membaca lokasi perangkat.';
                    });
                  }),
            ]),
            const SizedBox(height:8),
            _UI.text(simulating?'SIMULASI GPS · Data latihan, tanpa lokasi perangkat.':'Lokasi aktual menggunakan izin lokasi browser.',
              size:12,color:simulating?_C.amber:_C.grey,weight:FontWeight.w700),
          ])),
        ] else _UI.text('GPS perangkat • verifikasi juga di server',color:_C.grey,size:12),
        const SizedBox(height:18),
        if(simulating)
          _UI.panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            _UI.title(o?['name']?.toString()??'Zona kantor',size:16),
            _UI.text('Radius ${radius.toStringAsFixed(0)} m · Batas akurasi 100 m'),
            if(attendance!=null)_UI.text(attendance!['check_out_at']==null?'Sudah check-in hari ini':'Presensi hari ini sudah lengkap',color:_C.blue),
          ]))
        else Container(height:215,decoration:BoxDecoration(borderRadius:BorderRadius.circular(20),
          gradient:const LinearGradient(colors:[Color(0xFFF1F7FF),Color(0xFFE3EDF7)])),
          child:Stack(alignment:Alignment.center,children:[
            ...List.generate(4,(i)=>Positioned(left:(i+1)*50.0,top:0,bottom:0,child:Container(width:1,color:const Color(0xFFCEDEEC)))),
            ...List.generate(3,(i)=>Positioned(top:(i+1)*50.0,left:0,right:0,child:Container(height:1,color:const Color(0xFFCEDEEC)))),
            Container(width:140,height:140,decoration:BoxDecoration(shape:BoxShape.circle,color:_C.blue.withValues(alpha:.10),border:Border.all(color:_C.blue.withValues(alpha:.48),width:2))),
            const Icon(Icons.location_on_rounded,color:_C.blue,size:42),
            Positioned(bottom:13,left:13,right:13,child:_UI.panel(Row(children:[const Icon(Icons.business_outlined,color:_C.green),
              const SizedBox(width:10),Expanded(child:_UI.text(o == null ? 'Memuat zona' : (o['name']?.toString() ?? 'Kantor Utama'),size:12,weight:FontWeight.w700)),
              _UI.chip(o==null?'—':'${radius.toStringAsFixed(0)} m')]),padding:const EdgeInsets.all(10))),
          ])),
        const SizedBox(height:18),_UI.title('Akurasi & keamanan',size:17),const SizedBox(height:11),
        Row(children:[_UI.stat('Jarak ke kantor',dist==null?'--':'${dist.toStringAsFixed(0)} m'),
          const SizedBox(width:10),_UI.stat('Akurasi GPS',accuracy==null?'--':'${accuracy.toStringAsFixed(0)} m',color:(accuracy??0)>100?_C.red:_C.green)]),
        const SizedBox(height:14),_UI.panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          _UI.chip(dist==null?'Belum diperiksa':allowed?'Lokasi dalam zona':(accuracy??0)>100?'Akurasi rendah':'Di luar batas zona',bg:allowed?const Color(0xFFE4F5EE):const Color(0xFFFFF2D9),fg:allowed?_C.green:_C.amber),
          if(dist!=null && accuracy!=null)...[
            const SizedBox(height:8),
            _UI.text('Jarak + akurasi: ${(dist+accuracy).toStringAsFixed(1)} m · radius ${radius.toStringAsFixed(0)} m',size:12),
            if(!allowed && !simulating)_UI.text(accuracy>100?'Akurasi harus 100 m atau lebih baik.':'Posisi dan rentang akurasi belum sepenuhnya di dalam zona.',color:_C.amber,size:12),
          ],
          const SizedBox(height:8),_UI.text(message,size:12,color:_C.grey),
        ])),const SizedBox(height:15),
        _UI.bigButton(busy?'Memproses...':simulating?'Jalankan simulasi':'Periksa GPS perangkat',busy?null:simulating?simulate:gps,icon:Icons.gps_fixed),
        const SizedBox(height:10),_UI.bigButton(simulating?'Check-in simulasi':'Check-in',busy||!allowed||attendance!=null?null:()=>action('check-in'),icon:Icons.login),
        const SizedBox(height:10),_UI.bigButton(simulating?'Check-out simulasi':'Check-out',busy||!allowed||attendance==null||attendance!['check_out_at']!=null?null:()=>action('check-out'),icon:Icons.logout,bg:_C.navy),
        const SizedBox(height:10),TextButton.icon(onPressed:()=>Navigator.of(context).push(MaterialPageRoute(builder:(_)=>_AttendanceHistory(session:widget.session))),icon:const Icon(Icons.history_rounded),label:const Text('Lihat riwayat presensi')),
        const SizedBox(height:10),_UI.text('Zona kantor contoh belum diverifikasi untuk pemakaian nyata. Akurasi GPS tidak membuktikan anti-spoofing.',size:11,color:_C.grey),
      ]));
  }
}

class _AttendanceHistory extends StatefulWidget{
  final LiveSession session;
  const _AttendanceHistory({required this.session});
  @override State<_AttendanceHistory> createState()=>_AttendanceHistoryState();
}
class _AttendanceHistoryState extends State<_AttendanceHistory>{
  int v=0;
  Future<Map<String,dynamic>> load()=>widget.session.api.call('GET','/api/attendance',token:widget.session.token);
  @override Widget build(BuildContext context)=>Scaffold(
    backgroundColor:_C.canvas,
    appBar:AppBar(title:const Text('Riwayat presensi'),backgroundColor:_C.canvas),
    body:_Load(get:load,revision:v,builder:(d){
      final rows=_rows(d['attendance']);
      return _Page(title:'Catatan kehadiran',caption:'Data presensi tersimpan di database',children:[
        _UI.panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          _UI.chip('RIWAYAT PRESENSI',bg:const Color(0xFFDEE9FF)),
          const SizedBox(height:12),_UI.title('${rows.length} hari tercatat',size:20),
          const SizedBox(height:5),_UI.text('Menampilkan hingga 60 catatan terakhir',size:12,color:_C.grey),
        ])),
        const SizedBox(height:17),
        if(rows.isEmpty)_UI.panel(_UI.text('Belum ada riwayat presensi tercatat.',color:_C.grey))
        else ...rows.map((r){
          final checkedOut=r['check_out_at']!=null;
          return Padding(padding:const EdgeInsets.only(bottom:10),child:_UI.panel(Column(
            crossAxisAlignment:CrossAxisAlignment.start,children:[
              Row(children:[
                Expanded(child:_UI.text(r['work_date'].toString(),weight:FontWeight.w800)),
                _UI.chip(checkedOut?'Lengkap':'Belum check-out',
                  bg:checkedOut?const Color(0xFFE4F5EE):const Color(0xFFFFF2D9),
                  fg:checkedOut?_C.green:_C.amber),
              ]),
              const SizedBox(height:9),
              Row(children:[
                Expanded(child:_UI.text('Masuk: ${_time(r['check_in_at'] as String?)}',size:12,color:_C.navy)),
                Expanded(child:_UI.text('Pulang: ${_time(r['check_out_at'] as String?)}',size:12,color:_C.navy)),
              ]),
              const SizedBox(height:5),
              if(_simulationNote(r).isNotEmpty)_UI.text(_simulationNote(r),color:_C.amber,weight:FontWeight.w700),
              _UI.text('Akurasi GPS masuk: ±${((r['check_in_accuracy'] as num?)??0).toStringAsFixed(0)} m',size:11,color:_C.grey),
            ])));
        }),
        TextButton.icon(onPressed:()=>setState(()=>v++),icon:const Icon(Icons.refresh),label:const Text('Segarkan riwayat')),
      ]);
    }),
  );
}

class _Apply extends StatefulWidget {
  final LiveSession session;final VoidCallback onSuccess;
  const _Apply({required this.session,required this.onSuccess});
  @override State<_Apply> createState()=>_ApplyState();
}
class _ApplyState extends State<_Apply>{
  String kind='cuti';DateTime from=DateTime.now(),to=DateTime.now();bool busy=false;
  final reason=TextEditingController();
  @override void dispose(){reason.dispose();super.dispose();}
  Future<void> date(bool start)async{
    final result=await showDatePicker(context:context,initialDate:start?from:to,
      firstDate:DateTime(2024),lastDate:DateTime(2035));
    if(result!=null&&mounted)setState((){if(start){from=result;if(to.isBefore(from))to=from;}else{to=result;}});
  }
  Future<void> send()async{
    if(busy)return;
    if(reason.text.trim().length<8){_UI.toast(context,'Alasan minimal 8 karakter.');return;}
    if(to.isBefore(from)){_UI.toast(context,'Tanggal selesai tidak boleh mendahului tanggal mulai.');return;}
    setState(()=>busy=true);
    String fmt(DateTime d)=>'${d.year}-${d.month.toString().padLeft(2,'0')}-${d.day.toString().padLeft(2,'0')}';
    try{
      await widget.session.api.call('POST','/api/requests',token:widget.session.token,body:{
        'kind':kind,'start_date':fmt(from),'end_date':fmt(to),'reason':reason.text.trim()});
      if(mounted){_UI.toast(context,'Pengajuan tersimpan, silakan lihat Riwayat.');reason.clear();widget.onSuccess();}
    }catch(e){if(mounted)_UI.toast(context,e.toString());}
    finally{if(mounted)setState(()=>busy=false);}
  }
  @override Widget build(BuildContext context)=>_Page(title:'Pengajuan baru',caption:'Cuti, izin, sakit, dan lembur',children:[
    _UI.panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      _UI.title('Jenis pengajuan',size:15),const SizedBox(height:12),Wrap(spacing:8,runSpacing:8,
        children:['cuti','izin','sakit','lembur'].map((k)=>ChoiceChip(label:Text(k[0].toUpperCase()+k.substring(1)),selected:kind==k,
          selectedColor:const Color(0xFFDFE9FF),onSelected:(_)=>setState(()=>kind=k))).toList()),
      const SizedBox(height:19),_UI.title('Tanggal mulai',size:13),const SizedBox(height:8),
      _DateRow(date:from,onTap:()=>date(true)),const SizedBox(height:14),_UI.title('Tanggal selesai',size:13),
      const SizedBox(height:8),_DateRow(date:to,onTap:()=>date(false)),const SizedBox(height:14),
      _UI.title('Alasan',size:13),const SizedBox(height:8),TextField(controller:reason,maxLines:4,maxLength:1000,
        decoration:InputDecoration(hintText:'Jelaskan keperluan Anda secara singkat',filled:true,fillColor:_C.canvas,
          border:OutlineInputBorder(borderRadius:BorderRadius.circular(13),borderSide:const BorderSide(color:_C.line)))),
    ])),const SizedBox(height:16),_UI.bigButton(busy?'Mengirim...':'Kirim Pengajuan',busy?null:send,icon:Icons.send_outlined),
    const SizedBox(height:12),_UI.text('Status awal masuk ke alur persetujuan manajer dan kepala departemen, bukan persetujuan otomatis.',color:_C.grey,size:11),
  ]);
}
class _DateRow extends StatelessWidget{
  final DateTime date;final VoidCallback onTap;
  const _DateRow({required this.date,required this.onTap});
  @override Widget build(BuildContext context)=>_Action(Icons.event_outlined,
    '${date.day.toString().padLeft(2,'0')}-${date.month.toString().padLeft(2,'0')}-${date.year}',
    'Ketuk untuk memilih tanggal',onTap);
}

class _Requests extends StatefulWidget{
  final LiveSession session;final VoidCallback onCreate;final int revision;
  const _Requests({required this.session,required this.onCreate,this.revision=0});
  @override State<_Requests> createState()=>_RequestsState();
}
class _RequestsState extends State<_Requests>{String filter='Semua';int version=0;
  Future<Map<String,dynamic>> fetch()=>widget.session.api.call('GET','/api/requests',token:widget.session.token);
  @override Widget build(BuildContext context)=>_Load(get:fetch,revision:version+widget.revision,builder:(data){
    final rows=_rows(data['requests']);
    final visible=filter=='Semua'?rows:rows.where((r)=>filter=='Menunggu'?r['status'].toString().startsWith('menunggu'):r['status']==filter.toLowerCase()).toList();
    return _Page(title:'Pengajuan',caption:'Riwayat dan transparansi keputusan',children:[
      Wrap(spacing:6,runSpacing:6,children:['Semua','Menunggu','Disetujui','Ditolak'].map((f)=>ChoiceChip(label:Text(f),
        selected:filter==f,selectedColor:const Color(0xFFDEE9FF),onSelected:(_)=>setState(()=>filter=f))).toList()),
      const SizedBox(height:21),
      if(visible.isEmpty)_UI.panel(_UI.text('Belum ada pengajuan untuk filter ini.',color:_C.grey))
      else ...visible.map((r)=>Padding(padding:const EdgeInsets.only(bottom:10),child:_UI.panel(Column(
        crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[Expanded(child:_UI.text(r['kind'].toString().toUpperCase(),weight:FontWeight.w800)),
          _UI.chip(_UI.statusText(r['status'].toString()),fg:_UI.statusColor(r['status'].toString()),bg:_UI.statusColor(r['status'].toString()).withValues(alpha:.10))]),
          const SizedBox(height:8),_UI.text('${r['start_date']} s.d. ${r['end_date']}',size:12,color:_C.grey),
          const SizedBox(height:8),_UI.text(r['reason'].toString(),size:12),
          if((r['latest_note']??'').toString().trim().isNotEmpty)...[
            const SizedBox(height:8),
            Container(width:double.infinity,padding:const EdgeInsets.all(10),decoration:BoxDecoration(color:_C.canvas,borderRadius:BorderRadius.circular(10),border:Border.all(color:_C.line)),
              child:_UI.text('Catatan reviewer: ${r['latest_note']}',size:11,color:_C.navy)),
          ],
        ])))),
      const SizedBox(height:14),_UI.bigButton('Buat pengajuan baru',widget.onCreate,icon:Icons.add_rounded),
      TextButton(onPressed:()=>setState(()=>version++),child:const Text('Segarkan daftar')),
    ]);
  });
}

class _Schedule extends StatefulWidget{
  final LiveSession session;final int revision;
  const _Schedule({required this.session,this.revision=0});
  @override State<_Schedule> createState()=>_ScheduleState();
}
class _ScheduleState extends State<_Schedule>{int v=0;
  Future<Map<String,dynamic>> load()=>widget.session.api.call('GET','/api/schedules',token:widget.session.token);
  @override Widget build(BuildContext context)=>_Load(get:load,revision:widget.revision+v,builder:(d){
    final rows=_rows(d['schedules']);
    return _Page(title:'Jadwal kerja',caption:'Shift kerja terhubung database',children:[
      _UI.panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[_UI.chip('JADWAL SHIFT',bg:const Color(0xFFDEE9FF)),
        const SizedBox(height:12),_UI.title('${rows.length} jadwal tercatat',size:20),
        const SizedBox(height:5),_UI.text('Ditetapkan oleh HRD',size:12,color:_C.grey)])),
      const SizedBox(height:17),if(rows.isEmpty)_UI.panel(_UI.text('Belum ada jadwal. Hubungi HRD.',color:_C.grey))
      else ...rows.map((r)=>Padding(padding:const EdgeInsets.only(bottom:9),child:_UI.panel(Row(children:[
        Container(width:4,height:46,decoration:BoxDecoration(color:_C.blue,borderRadius:BorderRadius.circular(4))),
        const SizedBox(width:12),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          _UI.text(r['work_date'].toString(),size:11,color:_C.grey),const SizedBox(height:5),_UI.text(r['shift_name'].toString(),weight:FontWeight.w800)])),
        _UI.text('${r['start_time']}–${r['end_time']}',size:11,color:_C.blue),
      ])))),TextButton(onPressed:()=>setState(()=>v++),child:const Text('Segarkan jadwal')),
    ]);
  });
}

class _ApprovalDecisionDialog extends StatefulWidget {
  final bool approve;
  const _ApprovalDecisionDialog({required this.approve});

  @override
  State<_ApprovalDecisionDialog> createState() =>
      _ApprovalDecisionDialogState();
}

class _ApprovalDecisionDialogState extends State<_ApprovalDecisionDialog> {
  final _noteController = TextEditingController();
  bool _submitted = false;

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  void _close(String? result) {
    if (_submitted) return;
    _submitted = true;
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.approve ? 'Setujui pengajuan?' : 'Tolak pengajuan?'),
        content: TextField(
          key: const Key('approval_note_field'),
          controller: _noteController,
          maxLines: 3,
          maxLength: 500,
          decoration: const InputDecoration(
            labelText: 'Catatan (opsional)',
            hintText: 'Tambahkan catatan keputusan jika perlu',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => _close(null),
            child: const Text('Batal'),
          ),
          FilledButton(
            key: const Key('approval_confirm_button'),
            style: FilledButton.styleFrom(
              backgroundColor: widget.approve ? _C.blue : _C.red,
            ),
            onPressed: () => _close(_noteController.text.trim()),
            child: Text(widget.approve ? 'Setujui' : 'Tolak'),
          ),
        ],
      );
}

class _Approvals extends StatefulWidget{
  final LiveSession session;const _Approvals({required this.session});
  @override State<_Approvals> createState()=>_ApprovalsState();
}
class _ApprovalsState extends State<_Approvals>{int v=0;bool busy=false;bool _dialogOpen=false;
  Future<Map<String,dynamic>> load()=>widget.session.api.call('GET','/api/approvals',token:widget.session.token);
  Future<void> decide(int id,bool approve)async{
    if(busy||_dialogOpen)return;
    _dialogOpen=true;
    String? note;
    try{
      note=await showDialog<String>(
        context:context,
        builder:(_)=>_ApprovalDecisionDialog(approve:approve),
      );
    }finally{
      _dialogOpen=false;
    }
    if(note==null||!mounted)return;
    setState(()=>busy=true);
    try{await widget.session.api.call('POST','/api/requests/$id/${approve?'approve':'reject'}',token:widget.session.token,body:{'note':note});
      if(mounted){_UI.toast(context,approve?'Disetujui untuk tahap ini':'Pengajuan ditolak');setState(()=>v++);}}
    catch(e){if(mounted)_UI.toast(context,e.toString());}
    finally{if(mounted)setState(()=>busy=false);}
  }
  @override Widget build(BuildContext context)=>Scaffold(backgroundColor:_C.canvas,appBar:AppBar(title:const Text('Pusat persetujuan'),backgroundColor:_C.canvas),
    body:_Load(get:load,revision:v,builder:(d){final rows=_rows(d['requests']);return _Page(
      title:'Pusat persetujuan',caption:_roleName(widget.session.role),children:[
        _UI.panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[_UI.text('MENUNGGU KEPUTUSAN',size:11,color:_C.grey),
          const SizedBox(height:10),_UI.title('${rows.length.toString().padLeft(2,'0')} pengajuan',size:25)])),
        const SizedBox(height:17),if(rows.isEmpty)_UI.panel(_UI.text('Tidak ada pengajuan yang memerlukan keputusan Anda.')),
        ...rows.map((r)=>Padding(padding:const EdgeInsets.only(bottom:12),child:_UI.panel(Column(
          crossAxisAlignment:CrossAxisAlignment.start,children:[_UI.title(r['employee_name'].toString(),size:16),
          const SizedBox(height:5),_UI.text('${r['kind']} · ${r['start_date']} — ${r['end_date']}',size:12,color:_C.grey),
          const SizedBox(height:9),_UI.text(r['reason'].toString(),size:12),const SizedBox(height:14),
          Row(children:[Expanded(child:_UI.bigButton('Tolak',busy?null:()=>decide(r['id'] as int,false),bg:_C.red)),
            const SizedBox(width:9),Expanded(child:_UI.bigButton('Setujui',busy?null:()=>decide(r['id'] as int,true)))])])))),
      ]); }));
}

class _HrdHome extends StatefulWidget {
  final LiveSession session;final void Function(Widget) onOpen;final int revision;
  const _HrdHome({required this.session,required this.onOpen,this.revision=0});
  @override State<_HrdHome> createState()=>_HrdHomeState();
}
class _HrdHomeState extends State<_HrdHome>{int rev=0;
  Future<Map<String,dynamic>> load()=>widget.session.api.call('GET','/api/dashboard',token:widget.session.token);
  @override Widget build(BuildContext context)=>_Load(get:load,revision:rev+widget.revision,builder:(d){
    final stats=_cast(d['stats']);
    return _Page(title:'Operasional HRD',caption:'Pantau tim, lokasi, dan penjadwalan',children:[
      Container(padding:const EdgeInsets.all(20),decoration:BoxDecoration(color:_C.navy,borderRadius:BorderRadius.circular(18)),
      child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[_UI.text('TENAGA KERJA AKTIF',color:const Color(0xFFBED0E2),size:11),
        const SizedBox(height:8),_UI.text('${stats['active_staff']??0}',color:Colors.white,size:38,weight:FontWeight.w900),
        const SizedBox(height:6),_UI.chip('${stats['departments']??0} Divisi',bg:const Color(0xFF20505A),fg:const Color(0xFFADE8D5))])),
      const SizedBox(height:24),_UI.title('Kelola sistem',size:17),const SizedBox(height:13),
      _Action(Icons.people_outline,'Data karyawan','Lihat & tambah akun karyawan',()=>widget.onOpen(_Staff(session:widget.session))),
      const SizedBox(height:10),_Action(Icons.location_on_outlined,'Lokasi Geofencing','Koordinat kantor dan radius',()=>widget.onOpen(_OfficeAdmin(session:widget.session))),
      const SizedBox(height:10),_Action(Icons.groups_outlined,'Master departemen','Tambah dan ubah departemen',()=>widget.onOpen(_MasterPage(widget.session,shift:false))),
      const SizedBox(height:10),_Action(Icons.schedule,'Master shift','Tambah dan ubah jam kerja',()=>widget.onOpen(_MasterPage(widget.session,shift:true))),
      const SizedBox(height:10),_Action(Icons.event_available,'Rekap presensi','Jam masuk dan pulang per tanggal',()=>widget.onOpen(_DailyAttendance(widget.session))),
      const SizedBox(height:10),_Action(Icons.calendar_month_outlined,'Shift & Jadwal','Penugasan shift ke karyawan',()=>widget.onOpen(_ShiftAdmin(session:widget.session))),
      const SizedBox(height:10),_Action(Icons.fact_check_outlined,'Persetujuan HRD','Permohonan kepala departemen',()=>widget.onOpen(_Approvals(session:widget.session))),
      const SizedBox(height:10),_Action(Icons.insights_outlined,'Audit dan laporan','Log aktivitas sistem',()=>widget.onOpen(_Audit(session:widget.session))),
      const SizedBox(height:12),TextButton.icon(onPressed:()=>setState(()=>rev++),icon:const Icon(Icons.refresh),label:const Text('Segarkan dashboard')),
    ]);
  });
}
class _Staff extends StatefulWidget{final LiveSession session;const _Staff({required this.session});@override State<_Staff> createState()=>_StaffState();}
class _StaffState extends State<_Staff>{int v=0;bool _dialogOpen=false;
  Future<void> addUser()async{
    if(_dialogOpen)return;
    _dialogOpen=true;
    try{
      final added=await showDialog<bool>(context:context,builder:(ctx)=>_NewStaff(session:widget.session,onDone:()=>Navigator.pop(ctx,true)));
      if(added==true&&mounted)setState(()=>v++);
    }finally{_dialogOpen=false;}
  }
  Future<Map<String,dynamic>> _loadStaff()=>widget.session.api.call('GET','/api/staff',token:widget.session.token);
  @override Widget build(BuildContext context)=>Scaffold(backgroundColor:_C.canvas,appBar:AppBar(title:const Text('Data karyawan'),backgroundColor:_C.canvas),
    body:_Load(revision:v,get:_loadStaff,builder:(d){
      final rows=_rows(d['staff']);return _Page(title:'Tim aktif',caption:'Akun dan pembagian peran',children:[
        _UI.bigButton('Tambah karyawan',addUser,icon:Icons.person_add_alt_1_outlined),const SizedBox(height:15),
        ...rows.map((r){
          final displayName=r['name'].toString().trim();
          final initial=displayName.isEmpty?'?':displayName[0].toUpperCase();
          return Padding(padding:const EdgeInsets.only(bottom:10),child:_UI.panel(Row(children:[
            CircleAvatar(backgroundColor:const Color(0xFFE8EFFF),child:_UI.text(initial,color:_C.blue)),
            const SizedBox(width:12),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              _UI.text(displayName.isEmpty?'-':displayName,weight:FontWeight.w700),
              _UI.text('${r['employee_id']} · ${_roleName(r['role'].toString())}',size:11,color:_C.grey)]))])));
        }),
      ]); }));
}
class _NewStaff extends StatefulWidget{
  final LiveSession session;final VoidCallback onDone;const _NewStaff({required this.session,required this.onDone});
  @override State<_NewStaff> createState()=>_NewStaffState();
}
class _NewStaffState extends State<_NewStaff>{
  final id=TextEditingController(),name=TextEditingController(),email=TextEditingController(),pass=TextEditingController();
  String role='karyawan';int? dept;bool busy=false;
  List<Map<String,dynamic>> departments=const [];
  String? deptError;
  @override
  void initState(){
    super.initState();
    _loadDepartments();
  }
  Future<void> _loadDepartments()async{
    try{
      final d=await widget.session.api.call('GET','/api/departments',token:widget.session.token);
      final list=_rows(d['departments']);
      if(list.isEmpty)throw Exception("Tambahkan departemen terlebih dahulu.");
      if(mounted){
        setState((){
          departments=list;deptError=null;
          if(!departments.any((item)=>item['id']==dept))dept=departments.first['id'] as int;
        });
      }
    }catch(e){if(mounted)setState(()=>deptError=e.toString());}
  }
  @override void dispose(){id.dispose();name.dispose();email.dispose();pass.dispose();super.dispose();}
  Future<void> save()async{if(busy)return;setState(()=>busy=true);try{
    await widget.session.api.call('POST','/api/staff',token:widget.session.token,body:{'employee_id':id.text,
      'name':name.text,'email':email.text,'password':pass.text,'role':role,'department_id':dept});
    if(mounted)widget.onDone();
  }catch(e){if(mounted)_UI.toast(context,e.toString());}finally{if(mounted)setState(()=>busy=false);}}
  @override Widget build(BuildContext context)=>AlertDialog(title:const Text('Tambah karyawan'),content:SingleChildScrollView(child:
    SizedBox(width:310,child:Column(mainAxisSize:MainAxisSize.min,children:[
      for(final pair in [(id,'ID Karyawan'),(name,'Nama'),(email,'Email'),(pass,'Password minimal 10 karakter')])...[
        TextField(controller:pair.$1,obscureText:identical(pair.$1,pass),decoration:InputDecoration(labelText:pair.$2)),const SizedBox(height:9)],
      DropdownButtonFormField<String>(initialValue:role,isExpanded:true,items:['karyawan','manajer','kepala_departemen','hrd']
        .map((r)=>DropdownMenuItem(value:r,child:Text(_roleName(r)))).toList(),onChanged:(r)=>setState(()=>role=r??role)),
      const SizedBox(height:10),DropdownButtonFormField<int>(isExpanded:true,initialValue:dept,decoration:const InputDecoration(labelText:'Departemen'),items:departments
        .map((d)=>DropdownMenuItem(value:d['id'] as int,child:Text(d['name'].toString()))).toList(),
        onChanged:(v)=>setState(()=>dept=v??dept)),
      if(deptError!=null) _UI.error(deptError!,_loadDepartments),
    ]))),actions:[TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Batal')),
      FilledButton(onPressed:busy||dept==null?null:save,child:const Text('Simpan'))]);
}
class _OfficeAdmin extends StatefulWidget{final LiveSession session;const _OfficeAdmin({required this.session});@override State<_OfficeAdmin> createState()=>_OfficeAdminState();}
class _OfficeAdminState extends State<_OfficeAdmin>{
  final name=TextEditingController(),lat=TextEditingController(),lon=TextEditingController(),radius=TextEditingController();
  bool ready=false,busy=false;
  @override void dispose(){name.dispose();lat.dispose();lon.dispose();radius.dispose();super.dispose();}
  Future<Map<String,dynamic>> load()async{final d=await widget.session.api.call('GET','/api/office',token:widget.session.token);
    if(!ready&&mounted){final x=_cast(d['office']);name.text=x['name'].toString();lat.text=x['latitude'].toString();
      lon.text=x['longitude'].toString();radius.text=x['radius_m'].toString();ready=true;}return d;}
  Future<void> locate() async {
    if (busy) return;
    setState(() => busy=true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) throw Exception('Aktifkan GPS perangkat.');
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
      if (permission != LocationPermission.always && permission != LocationPermission.whileInUse) {
        throw Exception('Izinkan lokasi untuk mengisi koordinat.');
      }
      final fix = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high, timeLimit: Duration(seconds:20)));
      if (!mounted) return;
      if (fix.accuracy > 100 || DateTime.now().difference(fix.timestamp).abs() > const Duration(minutes:2)) {
        _UI.toast(context,'Lokasi belum cukup akurat atau sudah kedaluwarsa. Coba lagi di area terbuka.');
        return;
      }
      lat.text=fix.latitude.toStringAsFixed(6);
      lon.text=fix.longitude.toStringAsFixed(6);
      _UI.toast(context,'Koordinat terisi (±${fix.accuracy.round()} m). Periksa lalu simpan untuk menerapkan.');
    } on TimeoutException {
      if (mounted) _UI.toast(context,'GPS belum merespons. Coba lagi di area terbuka.');
    } catch (e) {
      if (mounted) _UI.toast(context,e.toString());
    } finally {
      if (mounted) setState(() => busy=false);
    }
  }
  Future<void> save()async{
    if(busy)return;
    final parsedLat=double.tryParse(lat.text.trim().replaceAll(',', '.'));
    final parsedLon=double.tryParse(lon.text.trim().replaceAll(',', '.'));
    final parsedRadius=double.tryParse(radius.text.trim());
    if(parsedLat==null||parsedLon==null||parsedRadius==null){
      _UI.toast(context,'Latitude, Longitude, dan Radius harus berupa angka yang valid.');
      return;
    }
    setState(()=>busy=true);
    try{await widget.session.api.call('PATCH','/api/office',token:widget.session.token,body:{
      'name':name.text.trim(),'latitude':parsedLat,'longitude':parsedLon,'radius_m':parsedRadius});
      if(mounted)_UI.toast(context,'Zona kantor disimpan di database.');
    }catch(e){if(mounted)_UI.toast(context,e.toString());}finally{if(mounted)setState(()=>busy=false);}}
  @override Widget build(BuildContext context)=>Scaffold(backgroundColor:_C.canvas,appBar:AppBar(title:const Text('Zona Geofencing'),backgroundColor:_C.canvas),
    body:_Load(get:load,builder:(_)=>_Page(title:'Lokasi kantor',caption:'Radius 30–5.000 meter. Gunakan titik lokasi pengujian yang disetujui.',children:[
      OutlinedButton.icon(onPressed:busy?null:locate,icon:const Icon(Icons.my_location),
        label:const Text('Isi titik dari GPS perangkat')),
      const SizedBox(height:12),
      for(final p in [(name,'Nama kantor'),(lat,'Latitude'),(lon,'Longitude'),(radius,'Radius (meter)')])...[
        TextField(controller:p.$1,decoration:InputDecoration(labelText:p.$2)),const SizedBox(height:13)],
      _UI.bigButton(busy?'Memproses...':'Simpan konfigurasi',busy?null:save),const SizedBox(height:15),
      _UI.text('PERINGATAN: koordinat awal adalah titik contoh studi kasus. Ganti dengan titik kantor yang terverifikasi sebelum penggunaan nyata.',size:11,color:_C.red)])));
}
class _ShiftAdmin extends StatefulWidget{final LiveSession session;const _ShiftAdmin({required this.session});@override State<_ShiftAdmin> createState()=>_ShiftAdminState();}
class _ShiftAdminState extends State<_ShiftAdmin>{
  int? selectedUser,selectedShift;String? receipt;DateTime day=DateTime.now();bool busy=false;
  Future<Map<String,dynamic>> load()async{final a=await widget.session.api.call('GET','/api/staff',token:widget.session.token);
    final b=await widget.session.api.call('GET','/api/shifts',token:widget.session.token);final shifts=_rows(b['shifts']);
    if(shifts.isNotEmpty)selectedShift=shifts.first['id'] as int;
    return {'staff':_rows(a['staff']).where((u)=>u['active']!=0).toList(),'shifts':shifts};}
  Future<void> save(String summary)async{if(busy||selectedUser==null||selectedShift==null)return;setState(()=>busy=true);try{
    final date='${day.year}-${day.month.toString().padLeft(2,'0')}-${day.day.toString().padLeft(2,'0')}';
    await widget.session.api.call('POST','/api/schedules/assign',token:widget.session.token,body:{'user_id':selectedUser,'shift_id':selectedShift,'work_date':date});
    if(mounted)setState(()=>receipt='Jadwal tersimpan · $date\n$summary');
  }catch(e){if(mounted)_UI.toast(context,e.toString());}finally{if(mounted)setState(()=>busy=false);}}
  @override Widget build(BuildContext context)=>Scaffold(backgroundColor:_C.canvas,appBar:AppBar(title:const Text('Penugasan shift'),backgroundColor:_C.canvas),
    body:_Load(get:load,builder:(d){final staff=_rows(d['staff']),shifts=_rows(d['shifts']);return _Page(
      title:'Atur jadwal',caption:'Penugasan berbasis data karyawan',children:[
        _UI.panel(Column(children:[DropdownButtonFormField<int>(isExpanded:true,initialValue:selectedUser,decoration:const InputDecoration(labelText:'Karyawan'),
          items:staff.map((u)=>DropdownMenuItem(value:u['id'] as int,child:Text(u['name'].toString()))).toList(),onChanged:busy?null:(v)=>setState(()=>selectedUser=v)),
          const SizedBox(height:15),DropdownButtonFormField<int>(isExpanded:true,initialValue:selectedShift,
          decoration:const InputDecoration(labelText:'Shift'),items:shifts.map((s)=>DropdownMenuItem(value:s['id'] as int,
            child:Text('${s['name']} (${s['start_time']}–${s['end_time']})'))).toList(),onChanged:busy?null:(v)=>setState(()=>selectedShift=v)),
          const SizedBox(height:13),_DateRow(date:day,onTap:()async{final d=await showDatePicker(context:context,initialDate:day,
            firstDate:DateTime(2024),lastDate:DateTime(2035));if(d!=null&&mounted)setState(()=>day=d);}),
          const SizedBox(height:18),_UI.bigButton(busy?'Menyimpan...':'Tetapkan shift',busy||selectedUser==null||selectedShift==null?null:()=>save(
            "${staff.firstWhere((u)=>u['id']==selectedUser)['name']} · ${shifts.firstWhere((s)=>s['id']==selectedShift)['name']}")),
          if(receipt!=null)Padding(padding:const EdgeInsets.only(top:14),child:_UI.text(receipt!,color:_C.green)),
          if(shifts.isEmpty)_UI.text('Tambahkan master shift terlebih dahulu.'),
        ])),
      ]); }));
}
class _Audit extends StatelessWidget {final LiveSession session;const _Audit({required this.session});
  @override Widget build(BuildContext context)=>Scaffold(backgroundColor:_C.canvas,appBar:AppBar(title:const Text('Log aktivitas'),backgroundColor:_C.canvas),
    body:_Load(get:()=>session.api.call('GET','/api/audit',token:session.token),builder:(d){final rows=_rows(d['logs']);
      return _Page(title:'Audit trail',caption:'Riwayat tindakan pada sistem',children:[
        if(rows.isEmpty)_UI.panel(_UI.text('Belum ada aktivitas')),
        ...rows.map((r)=>Padding(padding:const EdgeInsets.only(bottom:9),child:_UI.panel(Row(children:[
          const Icon(Icons.history_toggle_off,color:_C.blue),const SizedBox(width:11),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,
            children:[_UI.text(r['action'].toString(),weight:FontWeight.w700),
              _UI.text("${r['actor_name']??'Sistem'} · ${r['entity']} #${r['entity_id']??'-'}",size:12),
              _UI.text("${DateTime.parse(r['created_at']).toUtc().add(const Duration(hours:7)).toIso8601String().substring(0,10)} · ${_time(r['created_at'])} WIB",size:11,color:_C.grey)]))])))),
      ]); }));
}
class _PasswordChangeSheet extends StatefulWidget {
  final LiveSession session;
  final VoidCallback onSuccess;
  const _PasswordChangeSheet({required this.session, required this.onSuccess});

  @override
  State<_PasswordChangeSheet> createState() => _PasswordChangeSheetState();
}

class _PasswordChangeSheetState extends State<_PasswordChangeSheet> {
  final _currentPassword = TextEditingController();
  final _newPassword = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _currentPassword.dispose();
    _newPassword.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    if (_currentPassword.text.isEmpty || _newPassword.text.length < 10) {
      _UI.toast(context, 'Isi password lama dan password baru minimal 10 karakter.');
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.session.api.call(
        'POST',
        '/api/me/password',
        token: widget.session.token,
        body: {
          'current_password': _currentPassword.text,
          'new_password': _newPassword.text,
        },
      );
      if (mounted) {
        Navigator.of(context).pop();
        widget.onSuccess();
      }
    } catch (error) {
      if (mounted) _UI.toast(context, error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('live_current_password'),
            controller: _currentPassword,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Kata sandi saat ini',
              prefixIcon: Icon(Icons.lock_outline),
            ),
          ),
          const SizedBox(height: 13),
          TextField(
            key: const Key('live_new_password'),
            controller: _newPassword,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Kata sandi baru (minimal 10 karakter)',
              prefixIcon: Icon(Icons.shield_outlined),
            ),
          ),
          const SizedBox(height: 16),
          _UI.bigButton(
            _saving ? 'Menyimpan...' : 'Simpan kata sandi',
            _saving ? null : _submit,
            icon: Icons.check_circle_outline,
          ),
          const SizedBox(height: 10),
          const Text(
            'Setelah diganti, sesi di perangkat lain dinonaktifkan. Jangan bagikan kata sandi.',
            style: TextStyle(color: _C.grey, fontSize: 12),
          ),
        ],
      );
}

class _Profile extends StatefulWidget {
  final LiveSession session;
  final VoidCallback onLogout;
  const _Profile({required this.session, required this.onLogout});

  @override
  State<_Profile> createState() => _ProfileState();
}

class _ProfileState extends State<_Profile> {
  bool savingPhoto = false;

  Future<void> _saveAvatar(String? avatar) async {
    if (savingPhoto) return;
    setState(() => savingPhoto = true);
    try {
      final result = await widget.session.api.call(
        'PATCH',
        '/api/me/avatar',
        token: widget.session.token,
        body: {'avatar_data': avatar},
      );
      if (!mounted) return;
      widget.session.user
        ..clear()
        ..addAll((result['user'] as Map).cast<String, dynamic>());
      setState(() {});
      _UI.toast(context, avatar == null
          ? 'Foto profil berhasil dihapus.'
          : 'Foto profil tersimpan di database NADI.');
    } catch (error) {
      if (mounted) _UI.toast(context, error.toString());
    } finally {
      if (mounted) setState(() => savingPhoto = false);
    }
  }

  Future<void> _pickAvatar() async {
    if (savingPhoto) return;
    try {
      final photo = await chooseProfilePhoto();
      if (photo != null && mounted) await _saveAvatar(photo);
    } catch (error) {
      if (mounted) _UI.toast(context, error.toString());
    }
  }

  void _showPersonal() {
    final user = widget.session.user;
    showProfileSheet(context, title: 'Data pribadi', children: [
      ProfileDetailRow(label: 'Nama lengkap', value: widget.session.name),
      ProfileDetailRow(label: 'ID karyawan', value: (user['employee_id'] ?? '-').toString()),
      ProfileDetailRow(label: 'Email', value: (user['email'] ?? '-').toString()),
      ProfileDetailRow(label: 'Role', value: _roleName(widget.session.role)),
      ProfileDetailRow(label: 'Departemen', value: widget.session.department),
      const Text(
        'Informasi diambil dari database NADI. Perubahan identitas dilakukan oleh HRD.',
        style: TextStyle(color: _C.grey, fontSize: 12),
      ),
    ]);
  }

  void _showPreferences() {
    showProfileSheet(context, title: 'Preferensi profil', children: [
      StatefulBuilder(
        builder: (sheetContext, updateSheet) => Column(
          children: [
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Tampilkan ID karyawan'),
              subtitle: const Text('Tampilkan ID pada kartu profil'),
              value: widget.session.showEmployeeId,
              onChanged: (v) {
                widget.session.showEmployeeId = v;
                updateSheet(() {});
                setState(() {});
              },
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Tampilkan departemen'),
              subtitle: const Text('Tampilkan departemen di kartu profil'),
              value: widget.session.showDepartment,
              onChanged: (v) {
                widget.session.showDepartment = v;
                updateSheet(() {});
                setState(() {});
              },
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      const Text(
        'Preferensi tampilan berlaku selama sesi login ini. Foto profil disimpan terpisah di database.',
        style: TextStyle(color: _C.grey, fontSize: 12),
      ),
    ]);
  }

  bool _passwordSheetOpen = false;

  Future<void> _showPasswordChange() async {
    if (_passwordSheetOpen) return;
    _passwordSheetOpen = true;
    try {
      await showProfileSheet(context, title: 'Ubah kata sandi', children: [
        _PasswordChangeSheet(
          session: widget.session,
          onSuccess: () {
            if (mounted) _UI.toast(context, 'Kata sandi berhasil diganti.');
          },
        ),
      ]);
    } finally {
      _passwordSheetOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final data = session.user['avatar_data'] as String?;
    return _Page(
      title: 'Profil',
      caption: 'Identitas dan akses akun Anda',
      children: [
        _UI.panel(
          Row(children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                profileAvatar(name: session.name, data: data, radius: 36),
                Positioned(
                  bottom: -4,
                  right: -4,
                  child: Material(
                    color: _C.blue,
                    shape: const CircleBorder(),
                    child: IconButton(
                      key: const Key('live_avatar_edit'),
                      tooltip: 'Tambah atau ganti foto profil',
                      onPressed: savingPhoto ? null : _pickAvatar,
                      icon: const Icon(Icons.camera_alt_outlined, color: Colors.white, size: 17),
                      constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(width: 15),
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _UI.title(session.name, size: 16),
                if (session.showDepartment)
                  _UI.text(
                    '${_roleName(session.role)} · ${session.department}',
                    size: 12,
                    color: _C.grey,
                  )
                else
                  _UI.text(_roleName(session.role), size: 12, color: _C.grey),
                if (session.showEmployeeId) ...[
                  const SizedBox(height: 7),
                  _UI.chip((session.user['employee_id'] ?? '-').toString()),
                ],
                const SizedBox(height: 6),
                _UI.text('Foto profil opsional', size: 11, color: _C.blue),
              ],
            )),
          ]),
        ),
        if (savingPhoto) ...[
          const SizedBox(height: 9),
          const Center(child: CircularProgressIndicator()),
        ],
        if (data != null) ...[
          const SizedBox(height: 5),
          TextButton.icon(
            key: const Key('live_avatar_remove'),
            onPressed: savingPhoto ? null : () => _saveAvatar(null),
            icon: const Icon(Icons.delete_outline, size: 18),
            label: const Text('Hapus foto profil'),
          ),
        ],
        const SizedBox(height: 24),
        _UI.title('Pengaturan akun', size: 17),
        const SizedBox(height: 12),
        _Action(
          Icons.person_outline,
          'Data pribadi',
          'Informasi dari database NADI',
          _showPersonal,
        ),
        const SizedBox(height: 10),
        _Action(
          Icons.security_outlined,
          'Keamanan akun',
          'Ubah kata sandi akun',
          _showPasswordChange,
        ),
        const SizedBox(height: 10),
        _Action(
          Icons.tune_outlined,
          'Preferensi',
          'Tampilan informasi profil',
          _showPreferences,
        ),
        const SizedBox(height: 10),
        _Action(
          Icons.help_outline,
          'Bantuan & dukungan',
          'Panduan penggunaan fitur',
          () => showProfileSheet(
            context,
            title: 'Bantuan & dukungan',
            children: [profileHelpContent()],
          ),
        ),
        if (NadiFirebase.initialized) ...[
          const SizedBox(height: 10),
          _Action(
            Icons.notifications_active_outlined,
            'Notifikasi Firebase',
            'Buka kotak masuk Firestore akun ini',
            () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => Scaffold(
                  appBar: AppBar(title: const Text('Notifikasi Firebase')),
                  body: const FirebaseNotificationInbox(),
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: 26),
        _UI.bigButton(
          'Keluar',
          widget.onLogout,
          icon: Icons.logout,
          bg: _C.navy,
        ),
      ],
    );
  }
}

class _MasterPage extends StatefulWidget {
  final LiveSession session;
  final bool shift;
  const _MasterPage(this.session, {required this.shift});
  @override
  State<_MasterPage> createState() => _MasterPageState();
}

class _MasterPageState extends State<_MasterPage> {
  int revision = 0;
  String get resource => widget.shift ? 'shifts' : 'departments';
  String get label => widget.shift ? 'shift' : 'departemen';

  Future<void> edit([Map<String,dynamic>? item]) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _MasterEditor(widget.session, resource, label, item),
    );
    if (mounted && saved == true) {
      setState(() => revision++);
      _UI.toast(context, 'Data $label tersimpan.');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _C.canvas,
    appBar: AppBar(title: Text('Master $label')),
    body: _Load(
      revision: revision,
      get: () => widget.session.api.call('GET', '/api/$resource', token: widget.session.token),
      builder: (data) {
        final rows = _rows(data[resource]);
        return _Page(title: '${rows.length} $label', caption: widget.shift
          ? 'Shift yang sudah dipakai dikunci agar jadwal lama tidak berubah.'
          : 'Perubahan nama berlaku untuk seluruh anggota departemen.', children: [
          _UI.bigButton('Tambah $label', () => edit(), icon: Icons.add),
          for (final row in rows)
            Padding(padding: const EdgeInsets.only(top: 10), child: _UI.panel(
              Material(type: MaterialType.transparency, child: ListTile(
                contentPadding: EdgeInsets.zero,
                title: _UI.title(row['name'].toString(), size: 16),
                subtitle: widget.shift ? Text("${row['start_time']} – ${row['end_time']}") : null,
                trailing: const Icon(Icons.edit_outlined, color: _C.blue),
                onTap: () => edit(row),
              )), padding: const EdgeInsets.symmetric(horizontal: 16))),
        ]);
      },
    ),
  );
}

class _MasterEditor extends StatefulWidget {
  final LiveSession session;
  final String resource, label;
  final Map<String,dynamic>? item;
  const _MasterEditor(this.session, this.resource, this.label, this.item);
  @override
  State<_MasterEditor> createState() => _MasterEditorState();
}

class _MasterEditorState extends State<_MasterEditor> {
  late String name = widget.item?['name'] ?? '';
  late String start = widget.item?['start_time'] ?? '';
  late String end = widget.item?['end_time'] ?? '';
  String? error;
  bool saving = false;

  Future<void> save() async {
    if (saving) return;
    setState(() { saving = true; error = null; });
    try {
      final id = widget.item?['id'];
      final path = '/api/${widget.resource}';
      await widget.session.api.call(id == null ? 'POST' : 'PATCH', id == null ? path : '$path/$id',
        token: widget.session.token, body: {
          'name': name.trim(),
          if (widget.resource == 'shifts') ...{'start_time':start.trim(),'end_time':end.trim()},
        });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() { saving = false; error = e.toString(); });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text("${widget.item == null ? 'Tambah' : 'Ubah'} ${widget.label}"),
    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      TextFormField(initialValue: name, enabled: !saving, maxLength: 80,
        decoration: const InputDecoration(labelText:'Nama'), onChanged: (v) => name = v),
      if (widget.resource == 'shifts') ...[
        TextFormField(initialValue: start, enabled: !saving,
          decoration: const InputDecoration(labelText:'Mulai (HH:mm)',hintText:'07:00'), onChanged: (v) => start = v),
        TextFormField(initialValue: end, enabled: !saving,
          decoration: const InputDecoration(labelText:'Selesai (HH:mm)',hintText:'15:00'), onChanged: (v) => end = v),
      ],
      if (error != null) _UI.text(error!, color: _C.red),
    ])),
    actions: [
      TextButton(onPressed: saving ? null : () => Navigator.pop(context),child: const Text('Batal')),
      FilledButton(onPressed: saving ? null : save,child: Text(saving ? 'Menyimpan...' : 'Simpan')),
    ],
  );
}

class _DailyAttendance extends StatefulWidget {
  final LiveSession session;
  const _DailyAttendance(this.session);
  @override
  State<_DailyAttendance> createState() => _DailyAttendanceState();
}

class _DailyAttendanceState extends State<_DailyAttendance> {
  int revision = 0;
  String? date;
  Future<void> selectDate(String current) async {
    final chosen = await showDatePicker(context: context,
      initialDate: DateTime.parse(current), firstDate: DateTime(2020), lastDate: DateTime(2100));
    if (chosen != null && mounted) {
      setState(() { date = chosen.toIso8601String().split('T').first; revision++; });
    }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _C.canvas,
    appBar: AppBar(title: const Text('Rekap presensi'), actions: [
      IconButton(onPressed: () => setState(() => revision++), tooltip: 'Segarkan', icon: const Icon(Icons.refresh)),
    ]),
    body: _Load(revision: revision,
      get: () => widget.session.api.call('GET', '/api/hrd/attendance${date == null ? "" : "?date=$date"}',
        token: widget.session.token),
      builder: (data) {
        final rows = _rows(data['attendance']);
        final complete = rows.where((r) => r['check_out_at'] != null).length;
        final current = data['date'] as String;
        return _Page(title: '${rows.length} hadir', caption: '$complete sudah pulang · ${rows.length-complete} belum check-out', children: [
          _UI.bigButton(current, () => selectDate(current), icon: Icons.calendar_month),
          if (rows.isEmpty) const Padding(padding: EdgeInsets.only(top:20), child: Text('Belum ada presensi pada tanggal ini.')),
          for (final row in rows)
            Padding(padding: const EdgeInsets.only(top:10), child: _UI.panel(Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
                _UI.title("${row['name']} · ${row['employee_id']}", size: 15),
                const SizedBox(height: 6),
                if(_simulationNote(row).isNotEmpty)_UI.text(_simulationNote(row),color:_C.amber,weight:FontWeight.w700),
                _UI.text("Masuk ${_time(row['check_in_at'])}   ·   Pulang ${_time(row['check_out_at'])} WIB"),
              ]))),
        ]);
      }),
  );
}
