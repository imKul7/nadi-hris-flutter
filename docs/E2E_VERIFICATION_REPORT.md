# Laporan Verifikasi End-to-End (E2E) — NADI HRIS

**Tanggal Pengujian:** 8 Desember 2026  
**Perangkat Uji:** Android Emulator `Pixel_8` (Android 16 / API 36, `emulator-5554`)  
**Backend Uji:** Node.js v24.17.0 (`http://127.0.0.1:3000` / `http://10.0.2.2:3000`)  
**Branch:** `feat/p10-audit-and-dynamic-features`

---

## 1. Ringkasan Hasil Pengujian Terverifikasi (PASS)

| Kategori | Pengujian | Hasil | Bukti |
|---|---|---|---|
| **Static Analysis** | `flutter analyze` | **PASS (0 issues)** | Flutter 3.47.0 / Dart 3.13.0 |
| **Widget Tests** | `flutter test` | **PASS (5/5)** | `test/widget_test.dart` |
| **Backend Syntax & API** | `npm run check` & `npm test` | **PASS (16/16)** | `server/test/api.test.mjs` (SQLite + unit test config MySQL + mock Firebase Auth/FCM) |
| **Backend Live Health** | `GET /health` | **PASS (200)** | `{"status":"ok","service":"NADI HRIS API","storage":"sqlite"}` |
| **Android APK Runtime** | `adb install` + `am start` | **PASS** | `com.imkul7.nadihris/.MainActivity` berjalan di `Pixel_8` |
| **Login 4 Role (Live API)** | Karyawan, Manajer, Kepala Dept, HRD | **PASS (4/4)** | Token sesi + statistik dashboard sesuai role |
| **Presensi GPS & Geofencing** | GPS Fix `(-6.198471, 106.993363)` + Check-in | **PASS** | Jarak `0 m`, akurasi `5 m`, status `Lokasi dalam zona`, tersimpan di DB (`e2e_02_after_checkin.png`) |
| **Riwayat Presensi** | `GET /api/attendance` di UI Android | **PASS** | Menampilkan `2026-12-08`, Masuk `13:02`, Akurasi `±5 m` (`e2e_03_riwayat_presensi.png`) |
| **Pengajuan & Persetujuan 2 Tahap** | Karyawan → Manajer → Kepala Dept + catatan | **PASS** | Status berubah `menunggu_manajer` → `menunggu_kepala` → `disetujui`, catatan reviewer tampil di Android (`e2e_04_riwayat_pengajuan.png`) |
| **Shift & Departemen Dinamis** | `POST /api/schedules/assign` & `GET /api/departments` | **PASS** | Shift Sore `2026-12-15` muncul di layar Jadwal Android (`e2e_05_jadwal_shift.png`) |
| **Audit Log HRD** | `GET /api/audit` | **PASS** | 9+ catatan aktivitas terekam otomatis |

## 2. Bug yang Ditemukan & Diperbaiki Selama E2E

- **Timeout GPS pada Emulator / Indoor (`TimeoutException`):** Saat `Geolocator.getCurrentPosition` melebihi 20 detik, sebelumnya aplikasi menampilkan pesan mentah `TimeoutException after 0:00:20.000000: Future not completed`. Diperbaiki pada `lib/live/live_app.dart` dengan fallback `Geolocator.getLastKnownPosition()` dan pesan bahasa Indonesia yang jelas.

## 3. Bukti Screenshot Runtime Android (`docs/screenshots/`)

1. `e2e_01_karyawan_dashboard.png` — Dashboard Karyawan (`raka@nadi.test`) terhubung live ke API.
2. `e2e_02_after_checkin.png` — Presensi GPS dalam zona (`0 m`, akurasi `5 m`) & Check-in tersimpan di database.
3. `e2e_03_riwayat_presensi.png` — Riwayat Presensi dinamis dari database (`2026-12-08`, Masuk `13:02`).
4. `e2e_04_riwayat_pengajuan.png` — Riwayat Pengajuan Cuti berstatus `Disetujui` dengan `Catatan reviewer`.
5. `e2e_05_jadwal_shift.png` — Jadwal Kerja shift yang ditetapkan HRD secara dinamis.

## 4. Status Jujur: Belum Dapat Diklaim PASS (Menunggu Setup Live)

- **MySQL Live (Laragon):** Kode dual-driver `mysql2` sudah selesai di `server/src/database.mjs` dan lolos unit test konfigurasi, namun Laragon belum terpasang di laptop ini (hanya ditemukan `C:\xampp` dengan error tabel Aria pada data dir lama). Pengujian runtime `storage: "mysql"` perlu dilakukan setelah Laragon MySQL aktif di port `3306`.
- **Firebase Live (Auth Google/Email, Reset Password, Firestore, FCM):** Fondasi kode Flutter + Admin SDK + Firestore Rules + conditional Gradle plugin sudah siap dan teruji dengan mock test di backend, namun `android/app/google-services.json`, `firebase.local.json`, dan service account JSON dari Firebase Console belum dibuat.
