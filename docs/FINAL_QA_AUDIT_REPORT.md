# Final Comprehensive QA Audit Report — NADI HRIS

**Tanggal Audit:** 9 Desember 2026  
**Branch:** `feat/p10-audit-and-dynamic-features`  
**Repository:** `https://github.com/imKul7/nadi-hris-flutter`  
**Firebase Project:** `nadi-hris` (`com.imkul7.nadihris`)  
**Target Uji Fisik:** HP Samsung Android (Wi-Fi LAN `http://<IP_LAN_LAPTOP>:3000`)

---

## 1. Ringkasan Kondisi Awal Proyek

- **Git & Branch:** Branch aktif `feat/p10-audit-and-dynamic-features` dengan commit sebelumnya `857017c` terverifikasi lokal, working tree bersih, dan seluruh file rahasia (`firebase.local.json`, `android/app/google-services.json`, `server/data/nadi.sqlite`, service account di luar repo) terabaikan `.gitignore`.
- **Database Utama (`server/data/nadi.sqlite`):** 6 pengguna aktif (4 akun demo + Fajar + `<email-google-penguji>`), pengajuan Raka **ID #3** tetap utuh berstatus `menunggu_kepala` (`reason: "keperluan keluarga"`).
- **Perbaikan Sebelumnya (`857017c`):** `_ApprovalsState` (`_ApprovalDecisionDialog`) dan `_ProfileState` (`_PasswordChangeSheet`) sudah direfaktor dan diverifikasi 12/12 widget tests PASS sebelum audit final ini dimulai.

---

## 2. Daftar Bug yang Ditemukan & Diperbaiki (Audit Final)

| ID | Bug | Severity | Lokasi | Akar Penyebab | Status |
|---|---|---|---|---|---|
| **BUG-01** | Token FCM perangkat tidak dicabut saat logout (risiko salah penerima saat ganti akun di 1 HP) & belum ada listener `onTokenRefresh` | **P1** | `server/src/server.mjs`, `lib/firebase/nadi_firebase.dart`, `lib/live/live_app.dart` | `POST /api/logout` hanya menghapus `sessions`, tidak menghapus token perangkat ini di `fcm_tokens`; Flutter belum menyimak `onTokenRefresh` & belum memvalidasi UID sebelum/sesudah `getToken()`. | **FIXED** |
| **BUG-02** | `sendEachForMulticast` di backend tidak memeriksa hasil per perangkat & tidak membersihkan token FCM invalid/expired | **P1** | `server/src/firebase_bridge.mjs`, `server/src/server.mjs` | Return value `sendEachForMulticast` diabaikan sehingga token `not-registered` menumpuk; error Firestore & FCM tidak diisolasi per layanan. | **FIXED** |
| **BUG-03** | Kegagalan `_exchange()` ke backend meninggalkan sesi `FirebaseAuth` tetap login di perangkat | **P1** | `lib/firebase/nadi_firebase.dart` | `_exchange()` tidak memanggil `logout()` pada blok `catch` dan masih melempar `StateError` (`Bad state:`). | **FIXED** |
| **BUG-04** | Notifikasi FCM masuk saat mengisi formulir Pengajuan mereset seluruh isian formulir | **P1** | `lib/live/live_app.dart` (`_LiveAppState`) | `AnimatedSwitcher` memakai `ValueKey('$tab-$revision')`, sehingga `revision++` dari FCM menghancurkan & membangun ulang `_Apply`. | **FIXED** |
| **BUG-05** | Fallback `getLastKnownPosition()` menerima koordinat GPS lama tanpa batas usia timestamp | **P1** | `lib/live/live_app.dart` (`_AttendanceState.gps`) | Tidak memeriksa umur `p.timestamp`, berpotensi menerima posisi kantor kemarin saat timeout GPS. Kini dibatasi maksimal **2 menit**. | **FIXED** |
| **BUG-06** | Celah lifecycle Flutter (`mounted` setelah `await`, double-tap, closure `_Load`, `substring` nama kosong, `double.parse` mentah) | **P2** | `lib/live/live_app.dart` (`_LoadState`, `_OfficeAdminState`, `_ApplyState`, `_StaffState`, `_ShiftAdminState`, `_AttendanceState`) | Pengisian controller di `_OfficeAdminState.load()` & `setState` setelah `showDatePicker` tidak cek `mounted`; `_LoadState` memicu refetch saat inline closure berubah; `double.parse` melempar `FormatException` mentah; kurang guard `busy`/`_dialogOpen`. | **FIXED** |
| **BUG-07** | Layar merah `'_dependents.isEmpty': is not true` saat menyetujui pengajuan (terdeteksi & diperbaiki di commit `857017c`) | **P0** | `lib/live/live_app.dart` (`_ApprovalsState`, `_ProfileState`) | `TextEditingController.dispose()` dipanggil sinkron tepat setelah `await showDialog` / `showProfileSheet` sementara animasi exit masih berjalan. | **FIXED** |
| **BUG-08** | RenderFlex overflow pada viewport sempit `320×640` di bottom navigation bar (2 px) & `_UI.bigButton` (74 px) | **P2** | `lib/live/live_app.dart` (`_LiveAppState`, `_UI.bigButton`) | `Text` di `_UI.bigButton` tidak dibungkus `Flexible` & label bottom nav belum `maxLines: 1, overflow: ellipsis`. | **FIXED** |

---

## 3. Daftar File yang Diperbaiki

1. `server/src/firebase_bridge.mjs` — Isolasi `try/catch` Firestore vs FCM, inspeksi `sendEachForMulticast` (`fcmSent`, `fcmFailed`, `invalidTokens`).
2. `server/src/server.mjs` — Pencabutan token FCM perangkat saat `POST /api/logout` (hanya perangkat terkait, perangkat lain aman), endpoint `POST /api/me/fcm-token/revoke`, pembersihan otomatis `invalidTokens` di `notifyUser`.
3. `lib/firebase/nadi_firebase.dart` — Cleanup sesi Firebase saat `_exchange()` gagal, `NadiAuthException` bersih, tracking `_registeredFcmToken`, guard UID saat registrasi FCM, listener `onTokenRefresh`, dan pembatalan subscription saat `logout()`.
4. `lib/live/live_app.dart` — Kirim `fcm_token` saat logout, ubah `AnimatedSwitcher` key menjadi `ValueKey(tab)` + teruskan `revision` ke `_Dashboard` & `_HrdHome`, `_LoadState` hanya refetch saat `revision` berubah, validasi usia GPS `<= 2 menit`, guard `mounted`/`busy`/`_dialogOpen`, validasi angka `double.tryParse` di `_OfficeAdminState`, dan inisial avatar aman di `_StaffState`.
5. `server/test/api.test.mjs` — Tambahan 3 test suite baru (FCM logout per-perangkat, pembersihan token FCM invalid tanpa merusak approval, isolasi manajer lintas departemen + check-out sebelum check-in + concurrent double-approval).
6. `test/approvals_regression_test.dart` — Tambahan test responsive layout 4 ukuran layar (`320x640`, `360x800`, `390x844`, `412x915`) di samping 7 test dialog persetujuan & ubah kata sandi.

---

## 4. Ringkasan Hasil Pengujian (Quality Gate)

| Area Pengujian | Status | Bukti Aktual |
|---|---|---|
| **Frontend Static Analysis (`flutter analyze`)** | **PASS** | `No issues found!` |
| **Frontend Widget & Regression Tests (`flutter test`)** | **PASS** | **13/13 tests passed** (`test/widget_test.dart` + `test/approvals_regression_test.dart`, termasuk 4 viewport responsif & 7 skenario dialog/sheet) |
| **Backend Syntax Check (`npm run check`)** | **PASS** | `server.mjs`, `database.mjs`, `firebase_bridge.mjs` bebas error sintaks |
| **Backend Integration & Security Tests (`npm test`)** | **PASS** | **19/19 tests passed** pada SQLite terisolasi (RBAC 4 role, lintas departemen, geofence, avatar, ganti password, Firebase Auth, FCM revocation & cleanup, concurrent double-approval) |
| **Database SQLite Utama (`server/data/nadi.sqlite`)** | **PASS** | Utuh, tidak direset, pengajuan Raka ID #3 tetap `menunggu_kepala` |
| **Database MySQL Live (Laragon)** | **NOT TESTED** | Dual-driver `mysql2` lulus unit test konfigurasi, tetapi Laragon MySQL belum terpasang/aktif di laptop ini |
| **Backend Live LAN (`http://<IP_LAN_LAPTOP>:3000/health`)** | **PASS** | `200 OK` (`storage: "sqlite"`, `NADI_HOST=0.0.0.0`, Firebase Admin SDK aktif) |
| **Firebase Auth (4 Role Demo + Google Sign-In)** | **PASS** | 4 akun demo (`raka`, `maya`, `dimas`, `nadia`) terverifikasi live via Admin SDK + `/api/auth/firebase`; akun Google penguji (`<email-google-penguji>`) terhubung via `google.com` |
| **Cloud Firestore (Rules & Live Write/Read)** | **PASS** | `firestore.rules` dirilis ke `nadi-hris`; 3 dokumen notifikasi nyata tercatat pada UID Raka (`<firebase_uid_terverifikasi>`) |
| **FCM Push Notification pada HP Samsung Fisik** | **MANUAL TEST REQUIRED** | Kode registrasi, refresh, pencabutan logout, & cleanup invalid token sudah diuji otomatis; penerimaan push foreground/background/terminated di HP Samsung wajib diuji langsung pada perangkat |
| **Keamanan & Git Hygiene** | **PASS** | Tidak ada private key, `google-services.json`, `firebase.local.json`, atau `.sqlite` yang ter-track Git; firewall Windows tetap aktif |

---

## 5. Status Build APK Final

| Item | Keterangan |
|---|---|
| **Status Build dari Terminal Agen** | **BLOCKED** oleh proxy sesi agen (`CERTIFICATE_VERIFY_FAILED` ke `storage.googleapis.com` — verifikasi SSL **tidak** dinonaktifkan). |
| **APK Lama di Disk** | `build\app\outputs\flutter-apk\app-debug.apk` (`179,02 MB`, `12/9/2026 12:37:55 PM`) — **BUKAN APK final** (belum memuat commit `857017c` dan perbaikan audit final ini). |
| **Perintah Build APK Final (PowerShell Windows Biasa)** | Jalankan dari folder `nadi_hris`:<br>`flutter build apk --debug --dart-define-from-file=firebase.local.json` |
| **Verifikasi Setelah Build** | `Get-Item "build\app\outputs\flutter-apk\app-debug.apk" \| Select FullName,Length,LastWriteTime`<br>`Get-FileHash "build\app\outputs\flutter-apk\app-debug.apk" -Algorithm SHA256` |

---

## 6. Checklist Testing Manual HP Samsung Fisik (`MANUAL TEST REQUIRED`)

1. **Koneksi LAN:** Buka `http://<IP_LAN_LAPTOP>:3000/health` di browser HP Samsung → tampil `{"status":"ok","service":"NADI HRIS API","storage":"sqlite"}`.
2. **Google Sign-In & Logout:** Login dengan `<email-google-penguji>` → masuk Dashboard Karyawan → Logout → Login ulang dengan akun lain (pastikan dialog pilih akun tampil bersih dan tidak ada notifikasi salah penerima).
3. **Persetujuan Berjenjang (Lanjutkan Pengajuan Raka ID #3):**
   - Login **`dimas@nadi.test` / `<password-demo-lokal>`** (Kepala Departemen) → **Pusat persetujuan** → setujui pengajuan cuti Raka #3 dengan catatan → pastikan **tidak ada layar merah**, daftar refresh ke `00 pengajuan`.
4. **Verifikasi Notifikasi Firestore & FCM:**
   - Login **`raka@nadi.test` / `<password-demo-lokal>`** → cek tab **Riwayat** (cuti #3 berstatus `Disetujui` + catatan Dimas) → cek **Profil → Notifikasi Firebase** → notifikasi baru tampil real-time.
5. **Presensi GPS, Jadwal, HRD, & Ubah Kata Sandi:**
   - Uji GPS check-in/out & Riwayat Presensi, menu HRD (`nadia@nadi.test`), serta bottom sheet **Profil → Keamanan akun** (pastikan tutup sheet tanpa error).

---

## 7. Checklist Bukti Screenshot untuk Laporan Pertemuan 10

- [ ] Layar Login NADI HRIS (mode Server API + tombol Masuk dengan Google).
- [ ] Berhasil login Google Sign-In (`<email-google-penguji>`) masuk Dashboard Karyawan.
- [ ] Dashboard 4 Role (`Karyawan`, `Manajer Bagian`, `Kepala Departemen`, `HRD`).
- [ ] Presensi GPS dalam zona + Check-in/Check-out + Riwayat Presensi.
- [ ] Alur Pengajuan Cuti → Persetujuan Manajer → Persetujuan Kepala Departemen + Catatan Reviewer.
- [ ] Layar **Profil → Notifikasi Firebase** menampilkan dokumen Cloud Firestore nyata.
- [ ] Push notification FCM (jika tampil di notification tray HP Samsung).
- [ ] Firebase Console: **Authentication → Users** (menampilkan `<email-google-penguji>` + 4 akun demo).
- [ ] Firebase Console: **Firestore Database → `user_notifications/{uid}/items`**.
- [ ] Bukti terminal pengujian: `flutter analyze` (0 issues), `flutter test` (13/13 PASS), `npm test` (19/19 PASS), dan `GET /health`.
