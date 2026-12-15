import { DatabaseSync } from 'node:sqlite';
import { randomBytes, scryptSync, timingSafeEqual, createHash } from 'node:crypto';
import { mkdirSync } from 'node:fs';
import { dirname, resolve } from 'node:path';

export const ROLES = ['karyawan', 'manajer', 'kepala_departemen', 'hrd'];
export const STATUSES = ['menunggu_manajer', 'menunggu_kepala', 'menunggu_hrd', 'disetujui', 'ditolak'];
export const now = () => new Date().toISOString();
export const hashToken = (value) => createHash('sha256').update(value).digest('hex');

export function hashPassword(value) {
  const salt = randomBytes(16).toString('hex');
  const hash = scryptSync(value, salt, 64).toString('hex');
  return `${salt}:${hash}`;
}

export function verifyPassword(value, encoded) {
  if (typeof value !== 'string' || typeof encoded !== 'string') return false;
  const [salt, saved] = encoded.split(':');
  if (!salt || !saved || saved.length !== 128) return false;
  const calc = scryptSync(value, salt, 64);
  return timingSafeEqual(Buffer.from(saved, 'hex'), calc);
}

export function resolveDbDriver(override) {
  const raw = (override || process.env.NADI_DB_DRIVER || (process.env.MYSQL_URL ? 'mysql' : 'sqlite'))
    .trim()
    .toLowerCase();
  if (raw !== 'sqlite' && raw !== 'mysql') {
    throw new Error(`NADI_DB_DRIVER tidak valid: "${raw}". Gunakan "sqlite" atau "mysql".`);
  }
  return raw;
}

export function getMysqlConfig(overrides = {}) {
  if (overrides.url || process.env.MYSQL_URL) {
    const parsed = new URL(overrides.url || process.env.MYSQL_URL);
    return {
      host: parsed.hostname || '127.0.0.1',
      port: Number(parsed.port || 3306),
      user: decodeURIComponent(parsed.username || 'root'),
      password: decodeURIComponent(parsed.password || ''),
      database: (parsed.pathname || '/nadi_hris').replace(/^\//, '') || 'nadi_hris',
    };
  }
  return {
    host: overrides.host || process.env.MYSQL_HOST || '127.0.0.1',
    port: Number(overrides.port || process.env.MYSQL_PORT || 3306),
    user: overrides.user || process.env.MYSQL_USER || 'root',
    password: overrides.password ?? process.env.MYSQL_PASSWORD ?? '',
    database: overrides.database || process.env.MYSQL_DATABASE || 'nadi_hris',
  };
}

function createSqliteAdapter(file) {
  mkdirSync(dirname(file), { recursive: true });
  const raw = new DatabaseSync(file);
  raw.exec('PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON; PRAGMA busy_timeout=5000;');
  raw.exec(`
    CREATE TABLE IF NOT EXISTS departments (id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE);
    CREATE TABLE IF NOT EXISTS users (
      id INTEGER PRIMARY KEY, employee_id TEXT NOT NULL UNIQUE, name TEXT NOT NULL,
      email TEXT NOT NULL UNIQUE COLLATE NOCASE, password_hash TEXT NOT NULL,
      role TEXT NOT NULL CHECK(role IN ('karyawan','manajer','kepala_departemen','hrd')),
      department_id INTEGER REFERENCES departments(id), active INTEGER NOT NULL DEFAULT 1,
      created_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS sessions (
      token_hash TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      expires_at TEXT NOT NULL, created_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS office_locations (
      id INTEGER PRIMARY KEY, name TEXT NOT NULL, latitude REAL NOT NULL, longitude REAL NOT NULL,
      radius_m REAL NOT NULL CHECK(radius_m BETWEEN 30 AND 5000), updated_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS shifts (
      id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, start_time TEXT NOT NULL, end_time TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS schedules (
      id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id),
      shift_id INTEGER NOT NULL REFERENCES shifts(id), work_date TEXT NOT NULL,
      UNIQUE(user_id, work_date)
    );
    CREATE TABLE IF NOT EXISTS attendance (
      id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id), work_date TEXT NOT NULL,
      check_in_at TEXT NOT NULL, check_in_lat REAL NOT NULL, check_in_lon REAL NOT NULL,
      check_in_accuracy REAL NOT NULL, check_out_at TEXT, check_out_lat REAL,
      check_out_lon REAL, check_out_accuracy REAL, UNIQUE(user_id, work_date)
    );
    CREATE TABLE IF NOT EXISTS requests (
      id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id),
      kind TEXT NOT NULL CHECK(kind IN ('cuti','izin','sakit','lembur')),
      start_date TEXT NOT NULL, end_date TEXT NOT NULL, reason TEXT NOT NULL,
      status TEXT NOT NULL CHECK(status IN ('menunggu_manajer','menunggu_kepala','menunggu_hrd','disetujui','ditolak')),
      created_at TEXT NOT NULL, updated_at TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS request_approvals (
      id INTEGER PRIMARY KEY, request_id INTEGER NOT NULL REFERENCES requests(id),
      reviewer_id INTEGER NOT NULL REFERENCES users(id), stage TEXT NOT NULL,
      decision TEXT NOT NULL CHECK(decision IN ('setujui','tolak')),
      note TEXT, created_at TEXT NOT NULL,
      UNIQUE(request_id, stage)
    );
    CREATE TABLE IF NOT EXISTS audit_logs (
      id INTEGER PRIMARY KEY, actor_id INTEGER REFERENCES users(id), action TEXT NOT NULL,
      entity TEXT NOT NULL, entity_id INTEGER, details TEXT, created_at TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS ix_requests_user ON requests(user_id, created_at);
    CREATE INDEX IF NOT EXISTS ix_requests_status ON requests(status);
    CREATE INDEX IF NOT EXISTS ix_schedule_date ON schedules(work_date);
    CREATE INDEX IF NOT EXISTS ix_attendance_date ON attendance(work_date);
  `);

  // Safe additive migrations for databases created before optional profile photos / Firebase.
  const cols = raw.prepare('PRAGMA table_info(users)').all().map((c) => c.name);
  if (!cols.includes('avatar_data')) raw.exec('ALTER TABLE users ADD COLUMN avatar_data TEXT');
  if (!cols.includes('firebase_uid')) raw.exec('ALTER TABLE users ADD COLUMN firebase_uid TEXT');
  raw.exec(`
    CREATE UNIQUE INDEX IF NOT EXISTS ux_users_firebase_uid ON users(firebase_uid);
    CREATE TABLE IF NOT EXISTS fcm_tokens (
      token_hash TEXT PRIMARY KEY,
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      token TEXT NOT NULL,
      updated_at TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS ix_fcm_tokens_user ON fcm_tokens(user_id);
  `);

  const adapter = {
    driver: 'sqlite',
    raw,
    async get(sql, params = []) {
      return raw.prepare(sql).get(...params);
    },
    async all(sql, params = []) {
      return raw.prepare(sql).all(...params);
    },
    async run(sql, params = []) {
      const r = raw.prepare(sql).run(...params);
      return {
        changes: Number(r.changes ?? 0),
        lastInsertRowid: r.lastInsertRowid !== undefined ? Number(r.lastInsertRowid) : null,
      };
    },
    async transaction(fn) {
      raw.exec('BEGIN IMMEDIATE');
      try {
        const result = await fn(adapter);
        raw.exec('COMMIT');
        return result;
      } catch (e) {
        try { raw.exec('ROLLBACK'); } catch (_) {}
        throw e;
      }
    },
    async upsertFcmToken(tokenHash, userId, token, updatedAt) {
      return adapter.run(
        `INSERT INTO fcm_tokens(token_hash,user_id,token,updated_at) VALUES(?,?,?,?)
         ON CONFLICT(token_hash) DO UPDATE SET user_id=excluded.user_id,token=excluded.token,updated_at=excluded.updated_at`,
        [tokenHash, userId, token, updatedAt],
      );
    },
    async upsertSchedule(userId, shiftId, workDate) {
      return adapter.run(
        `INSERT INTO schedules(user_id,shift_id,work_date) VALUES(?,?,?)
         ON CONFLICT(user_id,work_date) DO UPDATE SET shift_id=excluded.shift_id`,
        [userId, shiftId, workDate],
      );
    },
    isUniqueError(e) {
      return Boolean(e && typeof e.message === 'string' && e.message.includes('UNIQUE'));
    },
    async close() {
      raw.close();
    },
  };
  return adapter;
}

const MYSQL_SCHEMA_STATEMENTS = [
  `CREATE TABLE IF NOT EXISTS departments (
    id INT AUTO_INCREMENT PRIMARY KEY,
    name VARCHAR(120) NOT NULL UNIQUE
  ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci`,
  `CREATE TABLE IF NOT EXISTS users (
    id INT AUTO_INCREMENT PRIMARY KEY,
    employee_id VARCHAR(40) NOT NULL UNIQUE,
    name VARCHAR(160) NOT NULL,
    email VARCHAR(190) NOT NULL UNIQUE,
    password_hash VARCHAR(255) NOT NULL,
    role ENUM('karyawan','manajer','kepala_departemen','hrd') NOT NULL,
    department_id INT NULL,
    active TINYINT(1) NOT NULL DEFAULT 1,
    avatar_data MEDIUMTEXT NULL,
    firebase_uid VARCHAR(128) NULL UNIQUE,
    created_at VARCHAR(40) NOT NULL,
    CONSTRAINT fk_users_dept FOREIGN KEY (department_id) REFERENCES departments(id)
  ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci`,
  `CREATE TABLE IF NOT EXISTS sessions (
    token_hash CHAR(64) PRIMARY KEY,
    user_id INT NOT NULL,
    expires_at VARCHAR(40) NOT NULL,
    created_at VARCHAR(40) NOT NULL,
    CONSTRAINT fk_sessions_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
  ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci`,
  `CREATE TABLE IF NOT EXISTS fcm_tokens (
    token_hash CHAR(64) PRIMARY KEY,
    user_id INT NOT NULL,
    token TEXT NOT NULL,
    updated_at VARCHAR(40) NOT NULL,
    INDEX ix_fcm_tokens_user (user_id),
    CONSTRAINT fk_fcm_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
  ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci`,
  `CREATE TABLE IF NOT EXISTS office_locations (
    id INT AUTO_INCREMENT PRIMARY KEY,
    name VARCHAR(160) NOT NULL,
    latitude DOUBLE NOT NULL,
    longitude DOUBLE NOT NULL,
    radius_m DOUBLE NOT NULL,
    updated_at VARCHAR(40) NOT NULL
  ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci`,
  `CREATE TABLE IF NOT EXISTS shifts (
    id INT AUTO_INCREMENT PRIMARY KEY,
    name VARCHAR(120) NOT NULL UNIQUE,
    start_time VARCHAR(10) NOT NULL,
    end_time VARCHAR(10) NOT NULL
  ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci`,
  `CREATE TABLE IF NOT EXISTS schedules (
    id INT AUTO_INCREMENT PRIMARY KEY,
    user_id INT NOT NULL,
    shift_id INT NOT NULL,
    work_date VARCHAR(16) NOT NULL,
    UNIQUE KEY ux_schedules_user_date (user_id, work_date),
    INDEX ix_schedule_date (work_date),
    CONSTRAINT fk_schedules_user FOREIGN KEY (user_id) REFERENCES users(id),
    CONSTRAINT fk_schedules_shift FOREIGN KEY (shift_id) REFERENCES shifts(id)
  ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci`,
  `CREATE TABLE IF NOT EXISTS attendance (
    id INT AUTO_INCREMENT PRIMARY KEY,
    user_id INT NOT NULL,
    work_date VARCHAR(16) NOT NULL,
    check_in_at VARCHAR(40) NOT NULL,
    check_in_lat DOUBLE NOT NULL,
    check_in_lon DOUBLE NOT NULL,
    check_in_accuracy DOUBLE NOT NULL,
    check_out_at VARCHAR(40) NULL,
    check_out_lat DOUBLE NULL,
    check_out_lon DOUBLE NULL,
    check_out_accuracy DOUBLE NULL,
    UNIQUE KEY ux_attendance_user_date (user_id, work_date),
    INDEX ix_attendance_date (work_date),
    CONSTRAINT fk_attendance_user FOREIGN KEY (user_id) REFERENCES users(id)
  ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci`,
  `CREATE TABLE IF NOT EXISTS requests (
    id INT AUTO_INCREMENT PRIMARY KEY,
    user_id INT NOT NULL,
    kind ENUM('cuti','izin','sakit','lembur') NOT NULL,
    start_date VARCHAR(16) NOT NULL,
    end_date VARCHAR(16) NOT NULL,
    reason TEXT NOT NULL,
    status ENUM('menunggu_manajer','menunggu_kepala','menunggu_hrd','disetujui','ditolak') NOT NULL,
    created_at VARCHAR(40) NOT NULL,
    updated_at VARCHAR(40) NOT NULL,
    INDEX ix_requests_user (user_id, created_at),
    INDEX ix_requests_status (status),
    CONSTRAINT fk_requests_user FOREIGN KEY (user_id) REFERENCES users(id)
  ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci`,
  `CREATE TABLE IF NOT EXISTS request_approvals (
    id INT AUTO_INCREMENT PRIMARY KEY,
    request_id INT NOT NULL,
    reviewer_id INT NOT NULL,
    stage VARCHAR(40) NOT NULL,
    decision ENUM('setujui','tolak') NOT NULL,
    note TEXT NULL,
    created_at VARCHAR(40) NOT NULL,
    UNIQUE KEY ux_approvals_request_stage (request_id, stage),
    CONSTRAINT fk_approvals_request FOREIGN KEY (request_id) REFERENCES requests(id),
    CONSTRAINT fk_approvals_reviewer FOREIGN KEY (reviewer_id) REFERENCES users(id)
  ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci`,
  `CREATE TABLE IF NOT EXISTS audit_logs (
    id INT AUTO_INCREMENT PRIMARY KEY,
    actor_id INT NULL,
    action VARCHAR(80) NOT NULL,
    entity VARCHAR(80) NOT NULL,
    entity_id INT NULL,
    details TEXT NULL,
    created_at VARCHAR(40) NOT NULL,
    CONSTRAINT fk_audit_actor FOREIGN KEY (actor_id) REFERENCES users(id)
  ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci`,
];

async function createMysqlAdapter(mysqlOptions = {}) {
  const mysql = await import('mysql2/promise');
  const cfg = getMysqlConfig(mysqlOptions);
  if (!/^[A-Za-z0-9_]+$/.test(cfg.database)) {
    throw new Error(`Nama database MySQL tidak valid: "${cfg.database}"`);
  }

  if (process.env.MYSQL_AUTO_CREATE_DB !== '0') {
    const bootstrap = await mysql.createConnection({
      host: cfg.host,
      port: cfg.port,
      user: cfg.user,
      password: cfg.password,
    });
    try {
      await bootstrap.query(
        `CREATE DATABASE IF NOT EXISTS \`${cfg.database}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci`,
      );
    } finally {
      await bootstrap.end();
    }
  }

  const pool = mysql.createPool({
    host: cfg.host,
    port: cfg.port,
    user: cfg.user,
    password: cfg.password,
    database: cfg.database,
    waitForConnections: true,
    connectionLimit: 10,
    namedPlaceholders: false,
  });

  for (const stmt of MYSQL_SCHEMA_STATEMENTS) {
    await pool.query(stmt);
  }

  // Safe additive migration for existing Pertemuan 9 MySQL databases.
  const [cols] = await pool.query(
    `SELECT COLUMN_NAME FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_SCHEMA = ? AND TABLE_NAME = 'users'`,
    [cfg.database],
  );
  const colNames = cols.map((c) => c.COLUMN_NAME);
  if (!colNames.includes('avatar_data')) {
    await pool.query('ALTER TABLE users ADD COLUMN avatar_data MEDIUMTEXT NULL');
  }
  if (!colNames.includes('firebase_uid')) {
    await pool.query('ALTER TABLE users ADD COLUMN firebase_uid VARCHAR(128) NULL UNIQUE');
  }

  const wrapExecutor = (exec) => ({
    driver: 'mysql',
    async get(sql, params = []) {
      const [rows] = await exec.execute(sql, params);
      return rows[0];
    },
    async all(sql, params = []) {
      const [rows] = await exec.execute(sql, params);
      return rows;
    },
    async run(sql, params = []) {
      const [res] = await exec.execute(sql, params);
      return {
        changes: Number(res.affectedRows ?? 0),
        lastInsertRowid: res.insertId !== undefined ? Number(res.insertId) : null,
      };
    },
  });

  const base = wrapExecutor(pool);
  return {
    ...base,
    pool,
    async transaction(fn) {
      const conn = await pool.getConnection();
      await conn.beginTransaction();
      try {
        const result = await fn(wrapExecutor(conn));
        await conn.commit();
        return result;
      } catch (e) {
        try { await conn.rollback(); } catch (_) {}
        throw e;
      } finally {
        conn.release();
      }
    },
    async upsertFcmToken(tokenHash, userId, token, updatedAt) {
      return base.run(
        `INSERT INTO fcm_tokens(token_hash,user_id,token,updated_at) VALUES(?,?,?,?)
         ON DUPLICATE KEY UPDATE user_id=VALUES(user_id),token=VALUES(token),updated_at=VALUES(updated_at)`,
        [tokenHash, userId, token, updatedAt],
      );
    },
    async upsertSchedule(userId, shiftId, workDate) {
      return base.run(
        `INSERT INTO schedules(user_id,shift_id,work_date) VALUES(?,?,?)
         ON DUPLICATE KEY UPDATE shift_id=VALUES(shift_id)`,
        [userId, shiftId, workDate],
      );
    },
    isUniqueError(e) {
      return Boolean(e && (e.code === 'ER_DUP_ENTRY' || e.errno === 1062));
    },
    async close() {
      await pool.end();
    },
  };
}

export async function createDb(options = {}) {
  const normalized = typeof options === 'string' ? { file: options } : options;
  const driver = resolveDbDriver(normalized.driver);
  if (driver === 'mysql') {
    return createMysqlAdapter(normalized.mysql || {});
  }
  const file = normalized.file || process.env.NADI_DB_PATH || resolve('data/nadi.sqlite');
  return createSqliteAdapter(file);
}

export async function seedDemo(db) {
  const existing = await db.get('SELECT COUNT(*) AS c FROM users');
  if (Number(existing?.c ?? 0) > 0) return;
  const password = process.env.NADI_SEED_PASSWORD || 'NadiDemo!2026';
  const digest = hashPassword(password);
  const t = now();
  await db.transaction(async (tx) => {
    for (const d of ['Quality Control', 'Production', 'Finance', 'Human Resources']) {
      await tx.run('INSERT INTO departments(name) VALUES(?)', [d]);
    }
    const usersSql =
      'INSERT INTO users(employee_id,name,email,password_hash,role,department_id,created_at) VALUES(?,?,?,?,?,?,?)';
    await tx.run(usersSql, ['EMP-00042', 'Raka Pratama', 'raka@nadi.test', digest, 'karyawan', 1, t]);
    await tx.run(usersSql, ['MGR-00001', 'Maya Putri', 'maya@nadi.test', digest, 'manajer', 1, t]);
    await tx.run(usersSql, ['HOD-00001', 'Dimas Arga', 'dimas@nadi.test', digest, 'kepala_departemen', 1, t]);
    await tx.run(usersSql, ['HRD-00001', 'Nadia Safira', 'nadia@nadi.test', digest, 'hrd', 4, t]);
    await tx.run(usersSql, ['EMP-00043', 'Fajar Pratama', 'fajar@nadi.test', digest, 'karyawan', 1, t]);
    await tx.run(
      'INSERT INTO office_locations(name,latitude,longitude,radius_m,updated_at) VALUES(?,?,?,?,?)',
      ['Kantor Utama — lokasi contoh', -6.198471, 106.993363, 350, t],
    );
    for (const [name, start, end] of [
      ['Shift Pagi', '07:00', '15:00'],
      ['Shift Sore', '15:00', '23:00'],
      ['Shift Malam', '23:00', '07:00'],
    ]) {
      await tx.run('INSERT INTO shifts(name,start_time,end_time) VALUES(?,?,?)', [name, start, end]);
    }
    const today = new Intl.DateTimeFormat('en-CA', {
      timeZone: 'Asia/Jakarta',
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
    }).format(new Date());
    for (const uid of [1, 2, 3, 4, 5]) {
      await tx.run('INSERT INTO schedules(user_id,shift_id,work_date) VALUES(?,?,?)', [uid, 1, today]);
    }
  });
}

export async function audit(db, actorId, action, entity, entityId = null, details = null) {
  await db.run(
    'INSERT INTO audit_logs(actor_id,action,entity,entity_id,details,created_at) VALUES(?,?,?,?,?,?)',
    [actorId, action, entity, entityId, details ? JSON.stringify(details) : null, now()],
  );
}
