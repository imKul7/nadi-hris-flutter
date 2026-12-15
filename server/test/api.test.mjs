import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {start,assessGeofence,distanceMeters} from '../src/server.mjs';
import {resolveDbDriver,getMysqlConfig} from '../src/database.mjs';

let server,db,url,dir;
const firebaseEvents=[];
let nextInvalidTokens=[];
const fakeFirebase={
  async verifyIdToken(token){
    if(token==='D'.repeat(128))return {uid:'test-raka',email:'raka@nadi.test',email_verified:true};
    if(token==='E'.repeat(128))return {uid:'test-unknown',email:'unknown@example.test',email_verified:true};
    if(token==='F'.repeat(128))return {uid:'test-unverified',email:'raka@nadi.test',email_verified:false};
    if(token==='G'.repeat(128))return {uid:'test-other',email:'raka@nadi.test',email_verified:true};
    throw new Error('Invalid Firebase ID token');
  },
  async publish(event){
    firebaseEvents.push(event);
    const invalid=nextInvalidTokens;
    nextInvalidTokens=[];
    return {firestoreWritten:true,fcmSent:Math.max(0,(event.tokens?.length||0)-invalid.length),fcmFailed:invalid.length,invalidTokens:invalid};
  }
};
const pw=process.env.NADI_SEED_PASSWORD||'NadiDemo!2026';
const json=async(r)=>({...await r.json(),status:r.status});
async function request(method,path,token,body){return json(await fetch(url+path,{method,headers:{...(token?{Authorization:'Bearer '+token}:{}),...(body?{'Content-Type':'application/json'}:{})},body:body?JSON.stringify(body):undefined}));}
async function login(email){const r=await request('POST','/api/login',null,{email,password:pw});assert.equal(r.status,200,r.error);return r.token;}

test.before(async()=>{
  dir=mkdtempSync(join(tmpdir(),'nadi-test-'));
  const s=await start({port:0,dbFile:join(dir,'nadi.sqlite'),firebase:fakeFirebase});server=s.server;db=s.db;url='http://127.0.0.1:'+s.port;
});
test.after(async()=>{await new Promise(done=>server.close(done));await db.close();rmSync(dir,{recursive:true,force:true});});

test('service health and protected endpoints',async()=>{
 assert.equal((await request('GET','/health')).status,200);
 assert.equal((await request('GET','/api/me')).status,401);
 assert.equal((await request('POST','/api/login',null,{email:'wrong@nadi.test',password:'wrong'})).status,401);
});
test('authentication and four roles',async()=>{
 for(const [email,role] of [['raka@nadi.test','karyawan'],['maya@nadi.test','manajer'],['dimas@nadi.test','kepala_departemen'],['nadia@nadi.test','hrd']]){
   const token=await login(email);const me=await request('GET','/api/me',token);
   assert.equal(me.user.role,role);assert.equal(me.user.password_hash,undefined);
 }
});
test('Haversine and GPS bounds are conservative',async()=>{
 const loc={latitude:-6.198471,longitude:106.993363,radius_m:350};
 assert.equal(assessGeofence(loc.latitude,loc.longitude,10,loc).allowed,true);
 assert.equal(assessGeofence(loc.latitude,loc.longitude,120,loc).allowed,false);
 assert.equal(assessGeofence(-6.23,107,8,loc).allowed,false);
 assert.ok(distanceMeters(-6.198471,106.993363,-6.198471,106.993363)<0.01);
 assert.throws(()=>assessGeofence(999,0,2,loc));
});
test('employee: request approval two stages; cannot approve own or other scope',async()=>{
 const employee=await login('raka@nadi.test'), manager=await login('maya@nadi.test'), head=await login('dimas@nadi.test'),hrd=await login('nadia@nadi.test');
 const created=await request('POST','/api/requests',employee,{kind:'cuti',start_date:'2026-12-02',end_date:'2026-12-03',reason:'Keperluan keluarga'});
 assert.equal(created.status,201);assert.equal(created.request.status,'menunggu_manajer');
 const id=created.request.id;
 assert.equal((await request('POST',`/api/requests/${id}/approve`,employee,{})).status,403);
 assert.equal((await request('POST',`/api/requests/${id}/approve`,head,{})).status,403);
 assert.equal((await request('POST',`/api/requests/${id}/approve`,hrd,{})).status,403);
 assert.equal((await request('GET','/api/approvals',manager)).requests.length,1);
 assert.equal((await request('POST',`/api/requests/${id}/approve`,manager,{note:'Disetujui tahap 1'})).request.status,'menunggu_kepala');
 assert.equal((await request('POST',`/api/requests/${id}/approve`,manager,{})).status,403);
 assert.equal((await request('POST',`/api/requests/${id}/approve`,head,{})).request.status,'disetujui');
 assert.equal((await request('GET','/api/requests',employee)).requests[0].status,'disetujui');
});
test('attendance rejects inaccurate or out-of-area GPS, accepts legitimate coordinates',async()=>{
 const employee=await login('raka@nadi.test');
 assert.equal((await request('POST','/api/attendance/check-in',employee,{latitude:0,longitude:0,accuracy_m:5})).status,422);
 assert.equal((await request('POST','/api/attendance/check-in',employee,{latitude:-6.198471,longitude:106.993363,accuracy_m:140})).status,422);
 const r=await request('POST','/api/attendance/check-in',employee,{latitude:-6.198471,longitude:106.993363,accuracy_m:8});
 assert.equal(r.status,200,r.error);assert.equal(r.attendance.check_out_at,null);
 assert.equal((await request('POST','/api/attendance/check-in',employee,{latitude:-6.198471,longitude:106.993363,accuracy_m:8})).status,409);
 const out=await request('POST','/api/attendance/check-out',employee,{latitude:-6.198471,longitude:106.993363,accuracy_m:8});
 assert.equal(out.status,200);assert.ok(out.attendance.check_out_at);
});
test('HRD can assign schedules and create staff; employee cannot',async()=>{
 const hrd=await login('nadia@nadi.test'), employee=await login('raka@nadi.test');
 assert.equal((await request('GET','/api/staff',employee)).status,403);
 const created=await request('POST','/api/staff',hrd,{employee_id:'EMP-00999',name:'Salsa Demo',email:'salsa@nadi.test',password:'passwordSementara12',role:'karyawan',department_id:1});
 assert.equal(created.status,201,created.error);
 assert.equal((await request('POST','/api/schedules/assign',employee,{user_id:created.user.id,shift_id:1,work_date:'2026-12-01'})).status,403);
 assert.equal((await request('POST','/api/schedules/assign',hrd,{user_id:created.user.id,shift_id:1,work_date:'2026-12-01'})).status,200);
 assert.equal((await request('GET','/api/audit',hrd)).status,200);
});
test('logout invalidates token',async()=>{
 const token=await login('raka@nadi.test');
 assert.equal((await request('POST','/api/logout',token,{})).status,200);
 assert.equal((await request('GET','/api/me',token)).status,401);
});
test('department head requests require HRD, and invalid dates are rejected',async()=>{
 const head=await login('dimas@nadi.test'),hrd=await login('nadia@nadi.test');
 const invalid=await request('POST','/api/requests',head,{kind:'cuti',start_date:'2026-02-30',end_date:'2026-03-02',reason:'Keperluan pribadi'});
 assert.equal(invalid.status,422);
 const created=await request('POST','/api/requests',head,{kind:'izin',start_date:'2026-12-04',end_date:'2026-12-04',reason:'Kepentingan pribadi'});
 assert.equal(created.status,201);
 assert.equal(created.request.status,'menunggu_hrd');
 const approved=await request('POST',`/api/requests/${created.request.id}/approve`,hrd,{});
 assert.equal(approved.status,200);assert.equal(approved.request.status,'disetujui');
 assert.equal((await request('POST','/api/requests',hrd,{kind:'cuti',start_date:'2026-12-05',end_date:'2026-12-05',reason:'Keperluan pribadi'})).status,403);
});

test('optional profile avatar: upload, read after login, reject invalid image, remove',async()=>{
  const employee=await login('fajar@nadi.test');
  const data='data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScL/nwAAAABJRU5ErkJggg==';
  const first=await request('PATCH','/api/me/avatar',employee,{avatar_data:data});
  assert.equal(first.status,200,first.error);
  assert.equal(first.user.avatar_data,data);
  const another=await login('fajar@nadi.test');
  assert.equal((await request('GET','/api/me',another)).user.avatar_data,data);
  assert.equal((await request('PATCH','/api/me/avatar',employee,{avatar_data:'data:image/svg+xml;base64,PHN2Zz4='})).status,422);
  assert.equal((await request('PATCH','/api/me/avatar',employee,{avatar_data:'data:image/png;base64,YWJjZA=='})).status,422);
  assert.equal((await request('PATCH','/api/me/avatar',employee,{avatar_data:'data:image/png;base64,'+'A'.repeat(200004)})).status,422);
  assert.equal((await request('PATCH','/api/me/avatar',null,{avatar_data:data})).status,401);
  const removed=await request('PATCH','/api/me/avatar',employee,{avatar_data:null});
  assert.equal(removed.status,200,removed.error);
  assert.equal(removed.user.avatar_data,null);
  assert.equal((await request('GET','/api/me',another)).user.avatar_data,null);
});

test('account password update requires old password, keeps current session',async()=>{
  const token=await login('fajar@nadi.test');
  assert.equal((await request('POST','/api/me/password',token,{current_password:'wrong',new_password:'NewSecurePass!2026'})).status,403);
  assert.equal((await request('POST','/api/me/password',token,{current_password:pw,new_password:'short'})).status,422);
  const updated=await request('POST','/api/me/password',token,{current_password:pw,new_password:'NewSecurePass!2026'});
  assert.equal(updated.status,200,updated.error);
  assert.equal((await request('GET','/api/me',token)).status,200);
  assert.equal((await request('POST','/api/login',null,{email:'fajar@nadi.test',password:pw})).status,401);
  assert.equal((await request('POST','/api/login',null,{email:'fajar@nadi.test',password:'NewSecurePass!2026'})).status,200);
});

test('Firebase login maps verified email to existing HRIS role',async()=>{
  const signed=await request('POST','/api/auth/firebase',null,{id_token:'D'.repeat(128)});
  assert.equal(signed.status,200,signed.error);
  assert.equal(signed.user.role,'karyawan');
  const me=await request('GET','/api/me',signed.token);
  assert.equal(me.user.employee_id,'EMP-00042');
});

test('Firebase login refuses missing, unverified, unknown and mismatched identities',async()=>{
  assert.equal((await request('POST','/api/auth/firebase',null,{id_token:'X'.repeat(128)})).status,401);
  assert.equal((await request('POST','/api/auth/firebase',null,{id_token:'E'.repeat(128)})).status,403);
  assert.equal((await request('POST','/api/auth/firebase',null,{id_token:'F'.repeat(128)})).status,403);
  assert.equal((await request('POST','/api/auth/firebase',null,{id_token:'G'.repeat(128)})).status,403);
});

test('Approval writes notification for Firebase-linked employee',async()=>{
  const employee=await request('POST','/api/auth/firebase',null,{id_token:'D'.repeat(128)});
  const manager=await login('maya@nadi.test');
  const head=await login('dimas@nadi.test');
  const created=await request('POST','/api/requests',employee.token,{kind:'izin',start_date:'2027-04-04',end_date:'2027-04-04',reason:'Keperluan keluarga'});
  assert.equal(created.status,201,created.error);
  const id=created.request.id;
  assert.equal((await request('POST',`/api/requests/${id}/approve`,manager,{})).status,200);
  assert.equal((await request('POST',`/api/requests/${id}/approve`,head,{})).status,200);
  assert.ok(firebaseEvents.some(e=>e.uid==='test-raka'&&e.title.includes('NADI')));
});

test('FCM device registration requires authentication and verified Firebase link',async()=>{
  const device='nadi-fcm-device-'.repeat(20);
  assert.equal((await request('POST','/api/me/fcm-token',null,{token:device})).status,401);
  const signed=await request('POST','/api/auth/firebase',null,{id_token:'D'.repeat(128)});
  assert.equal((await request('POST','/api/me/fcm-token',signed.token,{token:'short'})).status,422);
  assert.equal((await request('POST','/api/me/fcm-token',signed.token,{token:device})).status,200);
  const saved=await db.get('SELECT COUNT(*) AS n FROM fcm_tokens WHERE user_id=?',[signed.user.id]);
  assert.equal(Number(saved.n),1);
});

test('departments endpoint, attendance history, and approval notes work dynamically',async()=>{
  const employee=await login('raka@nadi.test');
  const manager=await login('maya@nadi.test');
  assert.equal((await request('GET','/api/departments')).status,401);
  const deps=await request('GET','/api/departments',employee);
  assert.equal(deps.status,200);
  assert.ok(deps.departments.length>=4);
  const history=await request('GET','/api/attendance',employee);
  assert.equal(history.status,200);
  assert.ok(Array.isArray(history.attendance));
  assert.ok(history.attendance.length>=1);
  const created=await request('POST','/api/requests',employee,{kind:'sakit',start_date:'2027-05-01',end_date:'2027-05-01',reason:'Demam tinggi dan perlu istirahat'});
  assert.equal(created.status,201);
  const dashEmp=await request('GET','/api/dashboard',employee);
  assert.ok(dashEmp.stats.my_pending_requests>=1);
  const dashMgr=await request('GET','/api/dashboard',manager);
  assert.ok(dashMgr.stats.pending_approvals>=1);
  const rejected=await request('POST',`/api/requests/${created.request.id}/reject`,manager,{note:'Lampirkan surat dokter saat masuk'});
  assert.equal(rejected.status,200);
  assert.equal(rejected.request.status,'ditolak');
  assert.equal(rejected.request.latest_note,'Lampirkan surat dokter saat masuk');
});

test('database driver selector supports sqlite and mysql configuration safely',()=>{
  assert.equal(resolveDbDriver('sqlite'),'sqlite');
  assert.equal(resolveDbDriver('mysql'),'mysql');
  assert.throws(()=>resolveDbDriver('postgres'));
  const cfg=getMysqlConfig({url:'mysql://nadi_user:secret@127.0.0.1:3306/nadi_hris'});
  assert.equal(cfg.host,'127.0.0.1');
  assert.equal(cfg.port,3306);
  assert.equal(cfg.user,'nadi_user');
  assert.equal(cfg.database,'nadi_hris');
});

test('logout revokes only current device FCM token and keeps other devices',async()=>{
  const signed=await request('POST','/api/auth/firebase',null,{id_token:'D'.repeat(128)});
  const devA='device-alpha-token-'.repeat(4);
  const devB='device-bravo-token-'.repeat(4);
  assert.equal((await request('POST','/api/me/fcm-token',signed.token,{token:devA})).status,200);
  assert.equal((await request('POST','/api/me/fcm-token',signed.token,{token:devB})).status,200);
  assert.equal((await request('POST','/api/logout',signed.token,{fcm_token:devA})).status,200);
  const remaining=await db.all('SELECT token FROM fcm_tokens WHERE user_id=?',[signed.user.id]);
  assert.equal(remaining.some(r=>r.token===devA),false);
  assert.equal(remaining.some(r=>r.token===devB),true);
});

test('invalid FCM tokens returned by Firebase bridge are cleaned up without breaking approval',async()=>{
  const signed=await request('POST','/api/auth/firebase',null,{id_token:'D'.repeat(128)});
  const stale='stale-fcm-device-token-'.repeat(3);
  assert.equal((await request('POST','/api/me/fcm-token',signed.token,{token:stale})).status,200);
  const reqCreated=await request('POST','/api/requests',signed.token,{kind:'lembur',start_date:'2027-06-01',end_date:'2027-06-01',reason:'Penyelesaian audit kualitas akhir'});
  assert.equal(reqCreated.status,201);
  nextInvalidTokens=[stale];
  const manager=await login('maya@nadi.test');
  const approved=await request('POST',`/api/requests/${reqCreated.request.id}/approve`,manager,{note:'OK'});
  assert.equal(approved.status,200);
  assert.equal(approved.request.status,'menunggu_kepala');
  const staleLeft=await db.get('SELECT COUNT(*) AS n FROM fcm_tokens WHERE token=?',[stale]);
  assert.equal(Number(staleLeft.n),0);
});

test('security: cross-department manager isolation, check-out before check-in, and concurrent approval safety',async()=>{
  const hrd=await login('nadia@nadi.test');
  const employee=await login('raka@nadi.test');
  const managerDept1=await login('maya@nadi.test');
  // Create manager in department 2 (Production)
  const mgr2Res=await request('POST','/api/staff',hrd,{employee_id:'MGR-00002',name:'Budi Produksi',email:'budi.mgr@nadi.test',password:'SecurePass!2026',role:'manajer',department_id:2});
  assert.equal(mgr2Res.status,201);
  const mgr2Token=(await request('POST','/api/login',null,{email:'budi.mgr@nadi.test',password:'SecurePass!2026'})).token;
  // Check-out before check-in must return 409
  assert.equal((await request('POST','/api/attendance/check-out',mgr2Token,{latitude:-6.198471,longitude:106.993363,accuracy_m:8})).status,409);
  // Employee in dept 1 creates request
  const reqDept1=await request('POST','/api/requests',employee,{kind:'izin',start_date:'2027-07-01',end_date:'2027-07-01',reason:'Urusan administrasi keluarga'});
  assert.equal(reqDept1.status,201);
  // Manager from dept 2 cannot see or approve dept 1 request
  const mgr2Queue=await request('GET','/api/approvals',mgr2Token);
  assert.equal(mgr2Queue.requests.some(r=>r.id===reqDept1.request.id),false);
  assert.equal((await request('POST',`/api/requests/${reqDept1.request.id}/approve`,mgr2Token,{})).status,403);
  // Concurrent double-approval by dept 1 manager: only ONE succeeds
  const [r1,r2]=await Promise.all([
    request('POST',`/api/requests/${reqDept1.request.id}/approve`,managerDept1,{note:'A'}),
    request('POST',`/api/requests/${reqDept1.request.id}/approve`,managerDept1,{note:'B'}),
  ]);
  const statuses=[r1.status,r2.status].sort((a,b)=>a-b);
  assert.equal(statuses[0],200);
  assert.ok([403,409].includes(statuses[1]));
});

test('HRD manages departments, rejects duplicates and records the actor', async () => {
  const hr = await login('nadia@nadi.test');
  const user = await login('raka@nadi.test');
  const path = '/api/departments';
  const body = {name:'Operasional'};
  assert.equal((await request('POST',path,user,body)).status,403);
  const created = await request('POST',path,hr,body);
  assert.equal(created.status,201);
  assert.equal((await request('POST',path,hr,{name:' operasional '})).status,409);
  const edit = path+'/'+created.item.id;
  assert.equal((await request('PATCH',edit,user,body)).status,403);
  assert.equal((await request('PATCH',edit,hr,{name:'Logistik'})).status,200);
  assert.ok((await request('GET',path,user)).departments.some(d=>d.name==='Logistik'));
  assert.ok((await request('GET','/api/audit',hr)).logs.some(l=>l.action==='update_department' && l.actor_name));
});

test('night shift reaches employee schedule and cannot be rewritten after assignment', async () => {
  const hr = await login('nadia@nadi.test');
  const user = await login('raka@nadi.test');
  const body = {name:'Malam tambahan',start_time:'21:00',end_time:'05:00'};
  const path='/api/shifts';
  assert.equal((await request('POST',path,user,body)).status,403);
  for(const end_time of ['24:00','21:00','06:61']){
    assert.equal((await request('POST',path,hr,{...body,end_time})).status,422);
  }
  const created=await request('POST',path,hr,body);
  assert.equal(created.status,201);
  const edit=path+'/'+created.item.id;
  assert.equal((await request('PATCH',edit,hr,{...body,start_time:'20:30'})).status,200);
  const user_id=(await request('GET','/api/me',user)).user.id;
  const work_date='2030-02-03';
  assert.equal((await request('POST','/api/schedules/assign',hr,{user_id,work_date,shift_id:created.item.id})).status,200);
  assert.equal((await request('PATCH',edit,hr,body)).status,409);
  const rows=(await request('GET','/api/schedules?from='+work_date+'&to='+work_date,user)).schedules;
  assert.equal(rows.length,1);
  assert.equal(rows[0].start_time,'20:30');
});

test('HRD reads a saved check-in by date without exposing coordinates', async () => {
  const hr=await login('nadia@nadi.test');
  const user=await login('nadia@nadi.test');
  const office=(await request('GET','/api/office',hr)).office;
  const record=await request('POST','/api/attendance/check-in',user,{latitude:office.latitude,longitude:office.longitude,accuracy_m:5});
  assert.equal(record.status,200);
  const path='/api/hrd/attendance';
  assert.equal((await request('GET',path,await login('maya@nadi.test'))).status,403);
  assert.equal((await request('GET',path+'?date=bad',hr)).status,422);
  const rows=(await request('GET',path+'?date='+record.attendance.work_date,hr)).attendance;
  assert.ok(rows.some(r=>r.check_in_at===record.attendance.check_in_at));
  assert.ok(rows.every(r=>!('check_in_lat' in r)));
});

test('regular server refuses simulation, including mixed payloads', async () => {
  const token = await login('raka@nadi.test');
  const body = {scenario:'inside',latitude:0,longitude:0,accuracy_m:1};
  assert.equal((await request('POST','/api/attendance/simulation',token,body)).status,404);
  assert.equal((await request('POST','/api/attendance/check-in',token,body)).status,403);
});

test('laptop scenarios use current radius, reject invalid fixes and mark both events', async () => {
  const previous = url;
  const demo = await start({dbFile:':memory:',driver:'sqlite',laptopDemo:true,port:0});
  url='http://127.0.0.1:'+demo.port;
  try {
    const k=await login('raka@nadi.test'), hr=await login('nadia@nadi.test');
    const preview=(scenario)=>request('POST','/api/attendance/simulation',k,{scenario});
    const submit=(p,type='check-in')=>request('POST','/api/attendance/'+type,k,{
      scenario:p.scenario,office_version:p.office.updated_at,
    });
    assert.equal((await preview('unknown')).status,422);
    const old=await preview('inside');
    for(const radius_m of [30,350,5000]){
      assert.equal((await request('PATCH','/api/office',hr,{name:'Demo',latitude:-6,longitude:107,radius_m})).status,200);
      const outside=await preview('outside'), inaccurate=await preview('inaccurate');
      assert.equal(outside.distance_m,radius_m+100);
      assert.equal(inaccurate.accuracy_m,150);
      for (const p of [outside,inaccurate]){
        assert.equal(p.allowed,false);
        assert.equal((await submit(p)).status,422);
      }
    }
    assert.equal((await submit(old)).status,409);
    const valid=await preview('inside');
    assert.equal(valid.allowed,true);
    assert.equal(valid.distance_m,10);
    assert.equal((await request('GET','/api/attendance',k)).attendance.length,0);
    assert.equal((await submit(valid)).attendance.check_in_demo,1);
    assert.equal((await submit(valid)).status,409);
    assert.equal((await submit(valid,'check-out')).attendance.check_out_demo,1);
    for(const [path,token] of [['/api/attendance',k],['/api/hrd/attendance',hr]]){
      const row=(await request('GET',path,token)).attendance[0];
      assert.equal(row.check_in_demo,1);
      assert.equal(row.check_out_demo,1);
    }
    assert.equal((await request('GET','/api/audit',hr)).logs.filter(l=>l.action.endsWith('_simulasi')).length,2);
  }finally{
    url=previous;
    await new Promise(done=>demo.server.close(done));
    await demo.db.close();
  }
});
