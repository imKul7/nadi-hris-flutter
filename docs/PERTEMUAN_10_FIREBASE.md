# NADI HRIS — Panduan Tugas Pemrograman Mobile Pertemuan 10

## Status yang boleh diklaim

Kode integrasi Firebase untuk autentikasi, notifikasi dan kotak masuk Firestore sudah disiapkan pada branch Pertemuan 10. **Belum dianggap tersambung secara nyata** sampai project Firebase milik kelompok dibuat, API dan aplikasi dijalankan, serta screenshot Android + Firebase diambil. Backend lama tetap menggunakan SQLite; source MySQL milik Pertemuan 9 belum tersedia dalam repo saat implementasi ini dimulai.

## Arsitektur

Flutter Android → Firebase Authentication (Google atau email/password) → Firebase ID token → Node.js REST API `POST /api/auth/firebase` → akun NADI HRIS yang sudah didaftarkan HRD → sesi NADI (role karyawan/manajer/kepala departemen/HRD) → endpoint presensi/pengajuan/jadwal.

Setelah persetujuan pengajuan, Node.js Firebase Admin SDK mengirim pesan FCM dan menulis notifikasi ke `user_notifications/{firebaseUid}/items` di Cloud Firestore. Flutter menampilkan koleksi tersebut pada menu **Profil → Notifikasi Firebase**. Firestore Rules mengizinkan baca untuk pemilik UID saja; penulisan hanya via Admin SDK backend tepercaya.

**Penting:** Login Google tidak otomatis membuat akun HRD; email yang diverifikasi Firebase harus sudah terdaftar dan aktif di database NADI. Daftar akun Firebase baru meminta aktivasi HRD terlebih dahulu. Token Firebase diverifikasi server, bukan dipercaya dari klaim role di Flutter.

## Langkah konfigurasi Firebase (di laptop pemilik project)

1. Buka <https://console.firebase.google.com/> → buat project milik kelompok. Tambahkan aplikasi Android dengan package `com.imkul7.nadihris`. Aktifkan **Authentication → Google** dan **Email/Password**. Daftarkan SHA-1 dan SHA-256 sertifikat Android debug atau release yang sesuai. Untuk web, tambahkan web app dan authorized domain untuk asal aplikasi.
2. Jalankan Firebase CLI dan FlutterFire CLI sesuai dokumentasi resmi: `npm install -g firebase-tools`, `firebase login`, `dart pub global activate flutterfire_cli`, lalu `flutterfire configure --project <FIREBASE_PROJECT_ID> --platforms=android,web`. Ikuti penambahan plugin Android otomatis oleh CLI; **jangan masukkan private key ke repo**.
3. Pada Firebase Console aktifkan **Cloud Firestore**. Dari root proyek, `firebase deploy --only firestore:rules --project <FIREBASE_PROJECT_ID>` untuk aturan dalam `firebase/firestore.rules`. Aturan mengizinkan pengguna hanya membaca notifikasinya sendiri.
4. Buat file lokal bernama `firebase.local.json` (diabaikan Git) dan isi **konfigurasi publik Firebase app** dari Firebase Console. Contoh format:

```json
{
  "NADI_FIREBASE_ENABLED": "true",
  "NADI_FIREBASE_PROJECT_ID": "PROJECT_ID",
  "NADI_FIREBASE_API_KEY": "FIREBASE_WEB_API_KEY",
  "NADI_FIREBASE_APP_ID": "FIREBASE_APP_ID_ANDROID_ATAU_WEB",
  "NADI_FIREBASE_SENDER_ID": "PROJECT_SENDER_ID",
  "NADI_FIREBASE_AUTH_DOMAIN": "PROJECT_ID.firebaseapp.com",
  "NADI_GOOGLE_WEB_CLIENT_ID": "GOOGLE_WEB_OAUTH_CLIENT_ID"
}
```

5. Pada backend, gunakan kredensial **Application Default Credentials** hanya secara lokal/di server tepercaya. Contoh PowerShell:
   `$env:GOOGLE_APPLICATION_CREDENTIALS="C:\\private\\firebase-admin-service-account.json"`
   `$env:NADI_FIREBASE_PROJECT_ID="PROJECT_ID"`
   `$env:NADI_ALLOW_LEGACY_LOGIN="0"`
   Jangan bagikan service-account JSON dan jangan taruh di aplikasi Flutter atau GitHub.
6. Jalankan `cd server; npm install; npm start`. Kemudian pada terminal kedua di root proyek: `flutter pub get; flutter run -d emulator-5554 --dart-define-from-file=firebase.local.json`. Untuk aplikasi Android emulator, API default `http://10.0.2.2:3000`; server harus dapat diakses dari emulator. Untuk Android HP fisik gunakan IP LAN melalui `NADI_API_URL` di file define lokal.

**Catatan penting konfigurasi:** Firebase app Android dan Web memiliki `appId` berbeda. Gunakan file dart-define berbeda untuk masing-masing target. File `google-services.json` yang dihasilkan FlutterFire CLI perlu tersedia di komputer lokal untuk beberapa proses Google Sign-in/FCM Android, tetapi tidak perlu diunggah ke repository.

## Skenario demo wajib sebelum PDF final

1. Login email/Google menggunakan email karyawan yang **sudah ada** pada database NADI (misalnya `raka@nadi.test` **hanya jika** email tersebut memang terdaftar sebagai user Firebase dan diverifikasi). Gunakan email nyata milik akun penguji terdaftar HRD; jangan menjadikan email publik demo sebagai akun Google.
2. Perlihatkan Firebase Authentication → Users, lalu dashboard Android untuk role yang benar.
3. Uji email verification dan **Lupa Password**. Firebase Auth mengirim email resmi pemulihan ke pemilik akun; ini **bukan** sistem email otomatis untuk seluruh tindakan HRIS.
4. Beri izin notifikasi Android 13+. Buka profil, lihat menu **Notifikasi Firebase**.
5. Ajukan cuti dari akun karyawan lalu lakukan persetujuan oleh manajer/kepala departemen. Pastikan data HRIS tersimpan di backend dan notifikasi tampil sebagai dokumen di Firestore serta diterima melalui FCM.
6. Uji presensi GPS pada lokasi simulasi dengan izin lokasi, rekam data check-in/out di database, dan tunjukkan 4 role (hasil nyata, bukan tampilan dummy).
7. Simpan screenshot runtime Android, Firebase Console Authentication, Firestore, dan log uji backend. Cantumkan persentase progress berdasarkan checklist fitur yang benar-benar berjalan, jangan mengklaim 100% jika masih ada fungsi atau backend yang belum teruji.

## Keamanan dan keterbatasan

- Firebase Admin ID token terverifikasi + email verified adalah gerbang login; role hanya berasal dari database HRIS.
- Firestore client tidak mendapat izin menulis ke kotak masuk; backend Admin SDK mengirim konten yang dipilih.
- FCM tidak menjamin pesan diterima saat perangkat offline/izin ditolak. Kotak masuk Firestore menjadi bukti data yang dapat dilihat.
- Proteksi GPS belum anti-spoofing; API HTTP lokal jangan digunakan pada jaringan publik/produksi. Gunakan HTTPS saat deployment.
- **Belum ada server produksi atau project Firebase yang dibuat otomatis oleh kode ini.** Akun Firebase, konfigurasi app, otorisasi Google dan pengiriman FCM nyata harus dites oleh pemilik project.
- Kompatibilitas MySQL memerlukan migrasi terpisah; database lokal yang sudah diuji adalah SQLite. Jangan mencantumkan MySQL terintegrasi sebagai fakta sebelum source dan pengujian benar-benar tersedia.
