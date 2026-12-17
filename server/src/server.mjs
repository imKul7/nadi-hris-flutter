import http from 'node:http';
import { randomBytes } from 'node:crypto';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  createDb,
  seedDemo,
  hashToken,
  verifyPassword,
  hashPassword,
  now,
  ROLES,
  audit,
} from './database.mjs';
import { firebaseBridge } from './firebase_bridge.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const isProd = process.env.NODE_ENV === 'production';

export const jakartaDate = (d = new Date()) =>
  new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Jakarta',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(d);

const datePattern = /^\d{4}-\d{2}-\d{2}$/;
const emailPattern = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const safeUser = (u) =>
  u && {
    id: u.id,
    employee_id: u.employee_id,
    name: u.name,
    email: u.email,
    role: u.role,
    department_id: u.department_id,
    department_name: u.department_name || null,
    avatar_data: u.avatar_data || null,
  };
const err = (status, message) => Object.assign(new Error(message), { status });

const validDate = (v) => {
  if (typeof v !== 'string' || !datePattern.test(v)) return false;
  const d = new Date(`${v}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().startsWith(v);
};

const validateStr = (v, min = 1, max = 500) =>
  typeof v === 'string' && v.trim().length >= min && v.trim().length <= max;

const rad = (n) => (n * Math.PI) / 180;

export function distanceMeters(a, b, c, d) {
  const dlat = rad(c - a);
  const dlon = rad(d - b);
  const h =
    Math.sin(dlat / 2) ** 2 +
    Math.cos(rad(a)) * Math.cos(rad(c)) * Math.sin(dlon / 2) ** 2;
  return 6371000 * 2 * Math.asin(Math.min(1, Math.sqrt(h)));
}

export function assessGeofence(lat, lon, accuracy, office) {
  if (
    ![lat, lon, accuracy].every((n) => typeof n === 'number' && Number.isFinite(n)) ||
    Math.abs(lat) > 90 ||
    Math.abs(lon) > 180 ||
    accuracy < 0
  ) {
    throw err(422, 'Koordinat atau akurasi GPS tidak valid');
  }
  const distance = distanceMeters(lat, lon, office.latitude, office.longitude);
  if (accuracy > 100) {
    return {
      allowed: false,
      reason: 'Akurasi GPS terlalu rendah (maksimal 100 m)',
      distance_m: Math.round(distance),
    };
  }
  if (distance + accuracy > office.radius_m) {
    return {
      allowed: false,
      reason: 'Lokasi belum terbukti berada sepenuhnya di area kantor',
      distance_m: Math.round(distance),
    };
  }
  return { allowed: true, distance_m: Math.round(distance) };
}

function reply(res, status, body, origin) {
  const headers = {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff',
    'Referrer-Policy': 'no-referrer',
  };
  if (origin) {
    headers['Access-Control-Allow-Origin'] = origin;
    headers.Vary = 'Origin';
    headers['Access-Control-Allow-Headers'] = 'Authorization, Content-Type';
    headers['Access-Control-Allow-Methods'] = 'GET,POST,PATCH,OPTIONS';
  }
  res.writeHead(status, headers);
  res.end(JSON.stringify(body));
}

async function bodyJson(req) {
  let buff = '';
  for await (const chunk of req) {
    buff += chunk;
    if (buff.length > 1_000_000) throw err(413, 'Payload terlalu besar');
  }
  if (!buff) return {};
  try {
    const parsed = JSON.parse(buff);
    if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) throw Error();
    return parsed;
  } catch {
    throw err(400, 'JSON tidak valid');
  }
}

async function withUser(db, req) {
  const auth = req.headers.authorization || '';
  if (!auth.startsWith('Bearer ')) throw err(401, 'Sesi belum aktif');
  const token = auth.slice(7);
  if (token.length < 20) throw err(401, 'Token tidak valid');
  const user = await db.get(
    `SELECT u.*, d.name AS department_name FROM sessions s JOIN users u ON s.user_id=u.id
     LEFT JOIN departments d ON d.id=u.department_id WHERE s.token_hash=? AND s.expires_at>? AND u.active=1`,
    [hashToken(token), now()],
  );
  if (!user) throw err(401, 'Sesi habis atau tidak valid');
  return user;
}

function requireRole(u, roles) {
  if (!roles.includes(u.role)) throw err(403, 'Role tidak memiliki izin untuk aksi ini');
}

async function office(db) {
  return db.get('SELECT * FROM office_locations ORDER BY id LIMIT 1');
}

async function joinRequests(db, where = '', params = []) {
  return db.all(
    `SELECT r.id,r.user_id,r.kind,r.start_date,r.end_date,r.reason,r.status,r.created_at,r.updated_at,
     u.name AS employee_name,u.employee_id,u.department_id,u.role AS employee_role,
     (SELECT ra.note FROM request_approvals ra WHERE ra.request_id=r.id ORDER BY ra.id DESC LIMIT 1) AS latest_note
     FROM requests r
     JOIN users u ON u.id=r.user_id ${where} ORDER BY r.created_at DESC, r.id DESC`,
    params,
  );
}

const requestStages = {
  menunggu_manajer: 'manajer',
  menunggu_kepala: 'kepala_departemen',
  menunggu_hrd: 'hrd',
};

function canReview(u, request) {
  if (u.id === request.user_id) return false;
  if (u.role !== 'hrd' && u.department_id !== request.department_id) return false;
  return requestStages[request.status] === u.role;
}

function originAllowed(origin) {
  if (!origin) return null;
  const allow = (process.env.CORS_ORIGINS || '')
    .split(',')
    .map((x) => x.trim())
    .filter(Boolean);
  if (allow.includes(origin)) return origin;
  if (!isProd && /^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(origin)) return origin;
  return null;
}

const queryUser = (db) => async (id) =>
  db.get(
    `SELECT u.id,u.employee_id,u.name,u.email,u.role,u.department_id,u.avatar_data,d.name AS department_name
     FROM users u LEFT JOIN departments d ON d.id=u.department_id WHERE u.id=?`,
    [id],
  );

// Generate a point along a meridian toward the equator, even near a pole.
function demoFix(scenario, loc) {
  if (!['inside', 'outside', 'inaccurate'].includes(scenario)) throw err(422, 'Skenario tidak dikenal');
  const meters = scenario === 'outside' ? loc.radius_m + 100 : 10;
  const offset = meters / 6371000 * 180 / Math.PI;
  return {
    latitude: loc.latitude + (loc.latitude > 0 ? -offset : offset),
    longitude: loc.longitude,
    accuracy_m: scenario === 'inaccurate' ? 150 : 5,
  };
}

export function makeHandler(db, { firebase = firebaseBridge, laptopDemo = false } = {}) {
  const getUser = queryUser(db);

  async function notifyUser(userId, title, body) {
    const recipient = await db.get('SELECT firebase_uid FROM users WHERE id=?', [userId]);
    if (!recipient?.firebase_uid) return;
    const rows = await db.all(
      'SELECT token FROM fcm_tokens WHERE user_id=? ORDER BY updated_at DESC LIMIT 20',
      [userId],
    );
    const tokens = rows.map((r) => r.token);
    try {
      const result = await firebase.publish({ uid: recipient.firebase_uid, title, body, tokens });
      if (Array.isArray(result?.invalidTokens) && result.invalidTokens.length > 0) {
        for (const badToken of result.invalidTokens) {
          await db.run('DELETE FROM fcm_tokens WHERE token_hash=?', [hashToken(badToken)]);
        }
      }
    } catch (e) {
      console.warn('Firebase notification unavailable:', e.message);
    }
  }

  const attempts = new Map();

  return async (req, res) => {
    const origin = originAllowed(req.headers.origin);
    if (req.method === 'OPTIONS') {
      if (req.headers.origin && !origin) return reply(res, 403, { error: 'Origin not allowed' }, null);
      return reply(res, 204, {}, origin);
    }
    const urlObj = new URL(req.url, 'http://localhost');
    const path = urlObj.pathname.replace(/\/$/, '') || '/';
    try {
      if (req.method === 'GET' && path === '/health') {
        return reply(res, 200, { status: 'ok', service: 'NADI HRIS API', storage: db.driver }, origin);
      }

      if (req.method === 'POST' && path === '/api/login') {
        if (process.env.NADI_FIREBASE_PROJECT_ID && process.env.NADI_ALLOW_LEGACY_LOGIN !== '1') {
          throw err(403, 'Gunakan Firebase Authentication untuk masuk');
        }
        const ip = req.socket.remoteAddress || 'unknown';
        const throttle = attempts.get(ip) || { n: 0, at: Date.now() };
        if (Date.now() - throttle.at > 15 * 60_000) {
          throttle.n = 0;
          throttle.at = Date.now();
        }
        if (throttle.n >= 12) throw err(429, 'Terlalu banyak percobaan. Ulangi dalam 15 menit');
        const b = await bodyJson(req);
        if (!validateStr(b.email, 3, 120) || !validateStr(b.password, 1, 200)) {
          throw err(422, 'Email dan kata sandi diperlukan');
        }
        const u = await db.get('SELECT * FROM users WHERE email=? AND active=1', [
          b.email.trim().toLowerCase(),
        ]);
        if (!u || !verifyPassword(b.password, u.password_hash)) {
          attempts.set(ip, { n: throttle.n + 1, at: throttle.at });
          throw err(401, 'Email atau kata sandi salah');
        }
        attempts.delete(ip);
        const token = randomBytes(32).toString('hex');
        const expires = new Date(Date.now() + 12 * 3600_000).toISOString();
        await db.run('INSERT INTO sessions(token_hash,user_id,expires_at,created_at) VALUES(?,?,?,?)', [
          hashToken(token),
          u.id,
          expires,
          now(),
        ]);
        await audit(db, u.id, 'login', 'session');
        return reply(res, 200, { token, expires_at: expires, user: safeUser(await getUser(u.id)) }, origin);
      }

      if (path === '/api/auth/firebase' && req.method === 'POST') {
        const b = await bodyJson(req);
        if (!validateStr(b.id_token, 100, 10000)) throw err(422, 'Firebase ID token diperlukan');
        let verified;
        try {
          verified = await firebase.verifyIdToken(b.id_token);
        } catch (e) {
          if (e.status === 503) throw e;
          throw err(401, 'Firebase ID token ditolak atau kedaluwarsa');
        }
        if (!verified?.uid || !verified?.email || verified.email_verified !== true) {
          throw err(403, 'Email Firebase harus diverifikasi');
        }
        const email = verified.email.trim().toLowerCase();
        const account = await db.get('SELECT * FROM users WHERE email=? AND active=1', [email]);
        if (!account) throw err(403, 'Email belum terdaftar di HRIS. Hubungi HRD untuk aktivasi akun');
        if (account.firebase_uid && account.firebase_uid !== verified.uid) {
          throw err(403, 'Akun HRIS sudah ditautkan ke identitas Firebase lain');
        }
        const claimed = await db.get('SELECT id FROM users WHERE firebase_uid=?', [verified.uid]);
        if (claimed && claimed.id !== account.id) throw err(403, 'Identitas Firebase sudah digunakan');
        if (!account.firebase_uid) {
          await db.run('UPDATE users SET firebase_uid=? WHERE id=?', [verified.uid, account.id]);
        }
        const token = randomBytes(32).toString('hex');
        const expires = new Date(Date.now() + 12 * 3600_000).toISOString();
        await db.run('INSERT INTO sessions(token_hash,user_id,expires_at,created_at) VALUES(?,?,?,?)', [
          hashToken(token),
          account.id,
          expires,
          now(),
        ]);
        await audit(db, account.id, 'login_firebase', 'session');
        return reply(
          res,
          200,
          { token, expires_at: expires, user: safeUser(await getUser(account.id)) },
          origin,
        );
      }

      if (!path.startsWith('/api/')) throw err(404, 'Endpoint tidak ditemukan');
      const u = await withUser(db, req);
      const method = req.method;

      if (path === '/api/logout' && method === 'POST') {
        const b = await bodyJson(req);
        await db.run('DELETE FROM sessions WHERE token_hash=?', [
          hashToken(req.headers.authorization.slice(7)),
        ]);
        if (validateStr(b.fcm_token, 32, 4096)) {
          await db.run('DELETE FROM fcm_tokens WHERE token_hash=? AND user_id=?', [
            hashToken(b.fcm_token),
            u.id,
          ]);
        }
        return reply(res, 200, { ok: true }, origin);
      }

      if (path === '/api/me' && method === 'GET') {
        return reply(res, 200, { user: safeUser(await getUser(u.id)) }, origin);
      }

      if (path === '/api/me/fcm-token' && method === 'POST') {
        if (!u.firebase_uid) throw err(403, 'Login Firebase diperlukan untuk notifikasi push');
        const b = await bodyJson(req);
        if (!validateStr(b.token, 32, 4096)) throw err(422, 'FCM token tidak valid');
        const hashed = hashToken(b.token);
        await db.upsertFcmToken(hashed, u.id, b.token, now());
        return reply(res, 200, { ok: true }, origin);
      }

      if (path === '/api/me/fcm-token/revoke' && method === 'POST') {
        const b = await bodyJson(req);
        if (!validateStr(b.token, 32, 4096)) throw err(422, 'FCM token tidak valid');
        await db.run('DELETE FROM fcm_tokens WHERE token_hash=? AND user_id=?', [
          hashToken(b.token),
          u.id,
        ]);
        return reply(res, 200, { ok: true }, origin);
      }

      if (path === '/api/me/avatar' && method === 'PATCH') {
        const b = await bodyJson(req);
        if (!Object.hasOwn(b, 'avatar_data')) {
          throw err(422, 'Foto profil wajib diberikan atau dihapus dengan null');
        }
        let data = null;
        if (b.avatar_data !== null) {
          if (typeof b.avatar_data !== 'string' || b.avatar_data.length > 210_000) {
            throw err(422, 'Ukuran foto profil terlalu besar');
          }
          const m = /^data:image\/(png|jpeg);base64,([A-Za-z0-9+/]+={0,2})$/.exec(b.avatar_data);
          if (!m || m[2].length % 4 !== 0) throw err(422, 'Foto profil harus PNG atau JPEG');
          const bytes = Buffer.from(m[2], 'base64');
          if (bytes.length === 0 || bytes.length > 150_000 || bytes.toString('base64') !== m[2]) {
            throw err(422, 'Foto profil maksimal 150 KB');
          }
          const validPng =
            bytes.length >= 8 && bytes.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]));
          const validJpg = bytes.length >= 3 && bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255;
          if ((m[1] === 'png' && !validPng) || (m[1] === 'jpeg' && !validJpg)) {
            throw err(422, 'Isi file foto tidak sesuai format');
          }
          data = b.avatar_data;
        }
        await db.run('UPDATE users SET avatar_data=? WHERE id=?', [data, u.id]);
        await audit(db, u.id, data ? 'update_avatar' : 'delete_avatar', 'user', u.id);
        return reply(res, 200, { user: safeUser(await getUser(u.id)) }, origin);
      }

      if (path === '/api/me/password' && method === 'POST') {
        const b = await bodyJson(req);
        if (!validateStr(b.current_password, 1, 200) || !validateStr(b.new_password, 10, 120)) {
          throw err(422, 'Kata sandi lama dan kata sandi baru minimal 10 karakter wajib diisi');
        }
        const current = await db.get('SELECT password_hash FROM users WHERE id=?', [u.id]);
        if (!verifyPassword(b.current_password, current.password_hash)) {
          throw err(403, 'Kata sandi lama tidak sesuai');
        }
        if (b.current_password === b.new_password) throw err(422, 'Kata sandi baru harus berbeda');
        await db.run('UPDATE users SET password_hash=? WHERE id=?', [hashPassword(b.new_password), u.id]);
        await db.run('DELETE FROM sessions WHERE user_id=? AND token_hash<>?', [
          u.id,
          hashToken(req.headers.authorization.slice(7)),
        ]);
        await audit(db, u.id, 'change_password', 'user', u.id);
        return reply(res, 200, { ok: true }, origin);
      }

      if (path === '/api/office' && method === 'GET') {
        return reply(res, 200, { office: await office(db) }, origin);
      }

      if (path === '/api/office' && method === 'PATCH') {
        requireRole(u, ['hrd']);
        const b = await bodyJson(req);
        if (
          !validateStr(b.name, 3, 120) ||
          !Number.isFinite(b.latitude) ||
          Math.abs(b.latitude) > 90 ||
          !Number.isFinite(b.longitude) ||
          Math.abs(b.longitude) > 180 ||
          !Number.isFinite(b.radius_m) ||
          b.radius_m < 30 ||
          b.radius_m > 5000
        ) {
          throw err(422, 'Parameter zona tidak valid');
        }
        const currentOffice = await office(db);
        await db.run(
          'UPDATE office_locations SET name=?,latitude=?,longitude=?,radius_m=?,updated_at=? WHERE id=?',
          [b.name.trim(), b.latitude, b.longitude, b.radius_m, now(), currentOffice.id],
        );
        await audit(db, u.id, 'update_office', 'office', currentOffice.id);
        return reply(res, 200, { office: await office(db) }, origin);
      }

      if (path === '/api/attendance/today' && method === 'GET') {
        const row = await db.get('SELECT * FROM attendance WHERE user_id=? AND work_date=?', [
          u.id,
          jakartaDate(),
        ]);
        return reply(res, 200, { attendance: row || null }, origin);
      }

      if (path === '/api/attendance' && method === 'GET') {
        const rows = await db.all('SELECT * FROM attendance WHERE user_id=? ORDER BY work_date DESC LIMIT 60', [
          u.id,
        ]);
        return reply(res, 200, { attendance: rows }, origin);
      }

      if (laptopDemo && path === '/api/attendance/simulation' && method === 'POST') {
        const { scenario } = await bodyJson(req);
        const loc = await office(db);
        const fix = demoFix(scenario, loc);
        const result = assessGeofence(fix.latitude, fix.longitude, fix.accuracy_m, loc);
        return reply(res, 200, { scenario, office: loc, accuracy_m: fix.accuracy_m, ...result }, origin);
      }

      if ((path === '/api/attendance/check-in' || path === '/api/attendance/check-out') && method === 'POST') {
        const payload = await bodyJson(req);
        const simulated = Object.hasOwn(payload, 'scenario');
        if (simulated && !laptopDemo) throw err(403, 'Simulasi hanya tersedia di demo laptop');
        const loc = await office(db);
        if (simulated && payload.office_version !== loc.updated_at) {
          throw err(409, 'Zona kantor berubah. Jalankan simulasi kembali.');
        }
        const b = simulated ? demoFix(payload.scenario, loc) : payload;
        const result = assessGeofence(b.latitude, b.longitude, b.accuracy_m, loc);
        if (simulated) result.scenario = payload.scenario;
        if (!result.allowed) throw err(422, result.reason + ` (perkiraan jarak ${result.distance_m} m)`);
        const today = jakartaDate();
        const current = await db.get('SELECT * FROM attendance WHERE user_id=? AND work_date=?', [
          u.id,
          today,
        ]);
        if (path.endsWith('check-in')) {
          if (current) throw err(409, 'Sudah check-in hari ini');
          const r = await db.run(
            `INSERT INTO attendance(user_id,work_date,check_in_at,check_in_lat,check_in_lon,check_in_accuracy${simulated ? ',check_in_demo' : ''})
             VALUES(?,?,?,?,?,?${simulated ? ',1' : ''})`,
            [u.id, today, now(), b.latitude, b.longitude, b.accuracy_m],
          );
          await audit(db, u.id, simulated ? 'check_in_simulasi' : 'check_in', 'attendance', r.lastInsertRowid, result);
        } else {
          if (!current) throw err(409, 'Belum melakukan check-in hari ini');
          if (current.check_out_at) throw err(409, 'Sudah check-out hari ini');
          await db.run(
            `UPDATE attendance SET check_out_at=?,check_out_lat=?,check_out_lon=?,check_out_accuracy=?${simulated ? ',check_out_demo=1' : ''} WHERE id=?`,
            [now(), b.latitude, b.longitude, b.accuracy_m, current.id],
          );
          await audit(db, u.id, simulated ? 'check_out_simulasi' : 'check_out', 'attendance', current.id, result);
        }
        const saved = await db.get('SELECT * FROM attendance WHERE user_id=? AND work_date=?', [u.id, today]);
        return reply(res, 200, { attendance: saved, geofence: result }, origin);
      }

      if (path === '/api/requests' && method === 'GET') {
        return reply(res, 200, { requests: await joinRequests(db, 'WHERE r.user_id=?', [u.id]) }, origin);
      }

      if (path === '/api/requests' && method === 'POST') {
        const b = await bodyJson(req);
        if (
          !['cuti', 'izin', 'sakit', 'lembur'].includes(b.kind) ||
          !validDate(b.start_date) ||
          !validDate(b.end_date) ||
          b.start_date > b.end_date ||
          !validateStr(b.reason, 8, 1000)
        ) {
          throw err(422, 'Jenis, tanggal, atau alasan pengajuan belum valid');
        }
        if (b.start_date < '2020-01-01' || b.end_date > '2100-01-01') {
          throw err(422, 'Tanggal di luar rentang');
        }
        if (u.role === 'hrd') {
          throw err(403, 'Pengajuan HRD memerlukan alur atasan HRD tersendiri yang belum ditetapkan');
        }
        const status =
          u.role === 'manajer'
            ? 'menunggu_kepala'
            : u.role === 'kepala_departemen'
              ? 'menunggu_hrd'
              : 'menunggu_manajer';
        const t = now();
        const r = await db.run(
          'INSERT INTO requests(user_id,kind,start_date,end_date,reason,status,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?)',
          [u.id, b.kind, b.start_date, b.end_date, b.reason.trim(), status, t, t],
        );
        await audit(db, u.id, 'create_request', 'request', r.lastInsertRowid);
        const created = (await joinRequests(db, 'WHERE r.id=?', [r.lastInsertRowid]))[0];
        return reply(res, 201, { request: created }, origin);
      }

      if (path === '/api/approvals' && method === 'GET') {
        requireRole(u, ['manajer', 'kepala_departemen', 'hrd']);
        const rows =
          u.role === 'hrd'
            ? await joinRequests(db, 'WHERE r.status=? AND r.user_id<>?', ['menunggu_hrd', u.id])
            : await joinRequests(db, 'WHERE r.status=? AND u.department_id=? AND r.user_id<>?', [
                u.role === 'manajer' ? 'menunggu_manajer' : 'menunggu_kepala',
                u.department_id,
                u.id,
              ]);
        return reply(res, 200, { requests: rows }, origin);
      }

      const approval = path.match(/^\/api\/requests\/(\d+)\/(approve|reject)$/);
      if (approval && method === 'POST') {
        requireRole(u, ['manajer', 'kepala_departemen', 'hrd']);
        const rid = Number(approval[1]);
        const b = await bodyJson(req);
        const row = (await joinRequests(db, 'WHERE r.id=?', [rid]))[0];
        if (!row) throw err(404, 'Pengajuan tidak ditemukan');
        if (!canReview(u, row)) throw err(403, 'Tidak berwenang memutuskan permohonan ini');
        if (b.note !== undefined && !validateStr(b.note, 0, 500)) {
          throw err(422, 'Catatan maksimal 500 karakter');
        }
        const status =
          approval[2] === 'reject' ? 'ditolak' : u.role === 'manajer' ? 'menunggu_kepala' : 'disetujui';

        await db.transaction(async (tx) => {
          const r = await tx.run('UPDATE requests SET status=?,updated_at=? WHERE id=? AND status=?', [
            status,
            now(),
            rid,
            row.status,
          ]);
          if (r.changes !== 1) throw err(409, 'Status permohonan sudah berubah, segarkan daftar');
          await tx.run(
            'INSERT INTO request_approvals(request_id,reviewer_id,stage,decision,note,created_at) VALUES(?,?,?,?,?,?)',
            [rid, u.id, u.role, approval[2] === 'reject' ? 'tolak' : 'setujui', b.note || '', now()],
          );
          await audit(tx, u.id, approval[2], 'request', rid, { new_status: status });
        });

        await notifyUser(
          row.user_id,
          'Status pengajuan NADI HRIS',
          approval[2] === 'reject'
            ? 'Pengajuan Anda ditolak'
            : status === 'disetujui'
              ? 'Pengajuan Anda disetujui'
              : 'Pengajuan Anda diteruskan ke tahap persetujuan berikutnya',
        );
        return reply(res, 200, { request: (await joinRequests(db, 'WHERE r.id=?', [rid]))[0] }, origin);
      }

      if (path === '/api/schedules' && method === 'GET') {
        const fromParam = urlObj.searchParams.get('from');
        const toParam = urlObj.searchParams.get('to');
        const rows = await db.all(
          `SELECT sc.id,sc.user_id,sc.work_date,s.name AS shift_name,s.start_time,s.end_time
           FROM schedules sc JOIN shifts s ON sc.shift_id=s.id WHERE sc.user_id=? AND sc.work_date>=? AND sc.work_date<=? ORDER BY work_date`,
          [
            u.id,
            validDate(fromParam) ? fromParam : '2000-01-01',
            validDate(toParam) ? toParam : '2100-01-01',
          ],
        );
        return reply(res, 200, { schedules: rows }, origin);
      }

      // Only these two reference tables are editable. Never rewrite assigned shifts.
      const master = path.match(/^\/api\/(departments|shifts)(?:\/(\d+))?$/);
      if (master && ((!master[2] && method === 'POST') || (master[2] && method === 'PATCH'))) {
        requireRole(u, ['hrd']);
        const shift = master[1] === 'shifts';
        const table = shift ? 'shifts' : 'departments';
        const id = master[2] ? Number(master[2]) : null;
        const b = await bodyJson(req);
        if (!validateStr(b.name, 2, 80)) throw err(422, 'Nama harus 2–80 karakter');
        const name = b.name.trim().replace(/\s+/g, ' ');
        const clock = v => typeof v === 'string' && /^([01]\d|2[0-3]):[0-5]\d$/.test(v);
        if (shift && (!clock(b.start_time) || !clock(b.end_time) || b.start_time === b.end_time)) {
          throw err(422, 'Jam mulai dan selesai harus berbeda, gunakan HH:mm');
        }
        try {
          const item = await db.transaction(async tx => {
            if (id !== null) {
              if (!await tx.get(`SELECT id FROM ${table} WHERE id=?`, [id])) throw err(404, 'Data tidak ditemukan');
              if (shift && await tx.get('SELECT id FROM schedules WHERE shift_id=? LIMIT 1', [id])) {
                throw err(409, 'Shift sudah dipakai dalam jadwal. Tambahkan shift baru agar riwayat tetap utuh.');
              }
            }
            const duplicate = await tx.get(`SELECT id FROM ${table} WHERE LOWER(name)=LOWER(?)`, [name]);
            if (duplicate && duplicate.id !== id) throw err(409, 'Nama sudah digunakan');
            const values = shift ? [name, b.start_time, b.end_time] : [name];
            let key = id;
            if (id === null) {
              const row = await tx.run(shift ? 'INSERT INTO shifts(name,start_time,end_time) VALUES(?,?,?)'
                : 'INSERT INTO departments(name) VALUES(?)', values);
              key = row.lastInsertRowid;
            } else {
              await tx.run(shift ? 'UPDATE shifts SET name=?, start_time=?, end_time=? WHERE id=?'
                : 'UPDATE departments SET name=? WHERE id=?', [...values, id]);
            }
            const entity = shift ? 'shift' : 'department';
            await audit(tx, u.id, (id === null ? 'create_' : 'update_') + entity, entity, key);
            return tx.get(`SELECT * FROM ${table} WHERE id=?`, [key]);
          });
          return reply(res, id === null ? 201 : 200, { item }, origin);
        } catch (e) {
          if (db.isUniqueError(e)) throw err(409, 'Nama sudah digunakan');
          throw e;
        }
      }

      if (path === '/api/hrd/attendance' && method === 'GET') {
        requireRole(u, ['hrd']);
        const date = urlObj.searchParams.get('date') ?? jakartaDate();
        if (!validDate(date)) throw err(422, 'Tanggal tidak valid');
        const attendance = await db.all(
          `SELECT u.name,u.employee_id,a.work_date,a.check_in_at,a.check_out_at,a.check_in_accuracy
           ${laptopDemo ? ',a.check_in_demo,a.check_out_demo' : ''}
           FROM attendance a JOIN users u ON u.id=a.user_id
           WHERE a.work_date=? ORDER BY a.check_in_at DESC`, [date]);
        return reply(res, 200, { date, attendance }, origin);
      }

      if (path === '/api/departments' && method === 'GET') {
        const departments = await db.all('SELECT id,name FROM departments ORDER BY id');
        return reply(res, 200, { departments }, origin);
      }

      if (path === '/api/shifts' && method === 'GET') {
        return reply(res, 200, { shifts: await db.all('SELECT * FROM shifts ORDER BY id') }, origin);
      }

      if (path === '/api/schedules/assign' && method === 'POST') {
        requireRole(u, ['hrd']);
        const b = await bodyJson(req);
        if (!Number.isInteger(b.user_id) || !Number.isInteger(b.shift_id) || !validDate(b.work_date)) {
          throw err(422, 'User, shift, dan tanggal wajib valid');
        }
        const targetUser = await db.get('SELECT id FROM users WHERE id=? AND active=1', [b.user_id]);
        const targetShift = await db.get('SELECT id FROM shifts WHERE id=?', [b.shift_id]);
        if (!targetUser || !targetShift) throw err(404, 'User atau shift tidak ditemukan');
        await db.upsertSchedule(b.user_id, b.shift_id, b.work_date);
        await audit(db, u.id, 'assign_shift', 'schedule', b.user_id, {
          date: b.work_date,
          shift_id: b.shift_id,
        });
        return reply(res, 200, { ok: true }, origin);
      }

      if (path === '/api/staff' && method === 'GET') {
        requireRole(u, ['hrd', 'manajer', 'kepala_departemen']);
        const all = await db.all(
          `SELECT u.id,u.name,u.employee_id,u.email,u.role,u.department_id,u.active,d.name AS department_name
           FROM users u LEFT JOIN departments d ON d.id=u.department_id WHERE (? = 1 OR u.department_id=?) ORDER BY u.name`,
          [u.role === 'hrd' ? 1 : 0, u.department_id],
        );
        return reply(res, 200, { staff: all }, origin);
      }

      if (path === '/api/staff' && method === 'POST') {
        requireRole(u, ['hrd']);
        const b = await bodyJson(req);
        if (
          !validateStr(b.employee_id, 3, 30) ||
          !validateStr(b.name, 3, 120) ||
          !emailPattern.test(b.email || '') ||
          !ROLES.includes(b.role) ||
          !Number.isInteger(b.department_id) ||
          !validateStr(b.password, 10, 120)
        ) {
          throw err(422, 'Data karyawan tidak valid (password minimal 10 karakter)');
        }
        if (!(await db.get('SELECT id FROM departments WHERE id=?', [b.department_id]))) {
          throw err(422, 'Departemen tidak tersedia');
        }
        try {
          const r = await db.run(
            'INSERT INTO users(employee_id,name,email,password_hash,role,department_id,created_at) VALUES(?,?,?,?,?,?,?)',
            [
              b.employee_id.trim(),
              b.name.trim(),
              b.email.trim().toLowerCase(),
              hashPassword(b.password),
              b.role,
              b.department_id,
              now(),
            ],
          );
          await audit(db, u.id, 'create_staff', 'user', r.lastInsertRowid);
          return reply(res, 201, { user: safeUser(await getUser(r.lastInsertRowid)) }, origin);
        } catch (e) {
          if (db.isUniqueError(e)) throw err(409, 'ID atau email sudah dipakai');
          throw e;
        }
      }

      if (path === '/api/dashboard' && method === 'GET') {
        const count = Number((await db.get('SELECT COUNT(*) AS n FROM users WHERE active=1')).n);
        const pending = Number(
          (
            await db.get('SELECT COUNT(*) AS n FROM requests WHERE status IN (?,?,?)', [
              'menunggu_manajer',
              'menunggu_kepala',
              'menunggu_hrd',
            ])
          ).n,
        );
        const myPending = Number(
          (
            await db.get('SELECT COUNT(*) AS n FROM requests WHERE user_id=? AND status IN (?,?,?)', [
              u.id,
              'menunggu_manajer',
              'menunggu_kepala',
              'menunggu_hrd',
            ])
          ).n,
        );
        let pendingApprovals = 0;
        if (u.role === 'hrd') {
          pendingApprovals = Number(
            (await db.get('SELECT COUNT(*) AS n FROM requests WHERE status=? AND user_id<>?', ['menunggu_hrd', u.id]))
              .n,
          );
        } else if (u.role === 'manajer' || u.role === 'kepala_departemen') {
          pendingApprovals = Number(
            (
              await db.get(
                'SELECT COUNT(*) AS n FROM requests r JOIN users ru ON ru.id=r.user_id WHERE r.status=? AND ru.department_id=? AND r.user_id<>?',
                [u.role === 'manajer' ? 'menunggu_manajer' : 'menunggu_kepala', u.department_id, u.id],
              )
            ).n,
          );
        }
        const attendance = Number(
          (await db.get('SELECT COUNT(*) AS n FROM attendance WHERE work_date=?', [jakartaDate()])).n,
        );
        const deps = Number((await db.get('SELECT COUNT(*) AS n FROM departments')).n);
        return reply(
          res,
          200,
          {
            stats: {
              active_staff: u.role === 'hrd' ? count : null,
              departments: u.role === 'hrd' ? deps : null,
              pending_requests: pending,
              my_pending_requests: myPending,
              pending_approvals: pendingApprovals,
              attendance_today: attendance,
            },
            today: jakartaDate(),
          },
          origin,
        );
      }

      if (path === '/api/audit' && method === 'GET') {
        requireRole(u, ['hrd']);
        const logs = await db.all(
          'SELECT a.id,a.actor_id,u.name AS actor_name,a.action,a.entity,a.entity_id,a.created_at FROM audit_logs a LEFT JOIN users u ON u.id=a.actor_id ORDER BY a.id DESC LIMIT 200',
        );
        return reply(res, 200, { logs }, origin);
      }

      throw err(404, 'Endpoint tidak ditemukan');
    } catch (e) {
      const status = e.status || 500;
      if (status >= 500) console.error('API internal error:', e);
      reply(res, status, { error: status >= 500 ? 'Kesalahan server internal' : e.message }, origin);
    }
  };
}

export async function start({
  port = Number(process.env.NADI_PORT || 3000),
  dbFile = process.env.NADI_DB_PATH || resolve(ROOT, 'data/nadi.sqlite'),
  driver = undefined,
  mysql = undefined,
  firebase = firebaseBridge,
  laptopDemo = false,
} = {}) {
  if (isProd && process.env.NADI_DEMO_SEED === '1') {
    throw new Error('Demo seeding dilarang pada production');
  }
  const host = process.env.NADI_HOST || '127.0.0.1';
  if (laptopDemo && (isProd || host !== '127.0.0.1' || driver !== 'sqlite')) {
    throw new Error('Demo laptop memerlukan SQLite lokal dalam mode pengembangan');
  }
  const db = await createDb({ driver, file: dbFile, mysql });
  if (laptopDemo) {
    const columns = await db.all('PRAGMA table_info(attendance)');
    for (const column of ['check_in_demo', 'check_out_demo']) {
      if (!columns.some(c => c.name === column)) {
        await db.run(`ALTER TABLE attendance ADD COLUMN ${column} INTEGER NOT NULL DEFAULT 0`);
      }
    }
  }
  if (!isProd && process.env.NADI_DEMO_SEED !== '0') await seedDemo(db);
  const server = http.createServer(makeHandler(db, { firebase, laptopDemo }));
  return new Promise((resolveStart) =>
    server.listen(port, host, () =>
      resolveStart({ server, db, host, port: server.address().port, driver: db.driver }),
    ),
  );
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  start()
    .then(({ port, host, driver }) =>
      console.log(
        `NADI API listening at http://${host}:${port} (NODE_ENV=${process.env.NODE_ENV || 'development'}, storage=${driver})`,
      ),
    )
    .catch((e) => {
      console.error(e);
      process.exit(1);
    });
}
