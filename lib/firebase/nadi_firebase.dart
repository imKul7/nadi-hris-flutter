import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../live/api.dart';

class NadiAuthException implements Exception {
  final String message;
  const NadiAuthException(this.message);
  @override
  String toString() => message;
}

/// Optional Firebase provider. Offline demo and local REST password login work
/// without Firebase configuration. Run FlutterFire CLI before enabling.
class NadiFirebase {
  static const enabled = bool.fromEnvironment('NADI_FIREBASE_ENABLED');
  static const apiKey = String.fromEnvironment('NADI_FIREBASE_API_KEY');
  static const appId = String.fromEnvironment('NADI_FIREBASE_APP_ID');
  static const senderId = String.fromEnvironment('NADI_FIREBASE_SENDER_ID');
  static const projectId = String.fromEnvironment('NADI_FIREBASE_PROJECT_ID');
  static const authDomain = String.fromEnvironment('NADI_FIREBASE_AUTH_DOMAIN');
  static const googleWebClientId =
      String.fromEnvironment('NADI_GOOGLE_WEB_CLIENT_ID');

  static bool initialized = false;
  static bool _googleInitialized = false;
  static String? _registeredFcmToken;
  static StreamSubscription<String>? _tokenRefreshSub;

  static String? get registeredFcmToken => _registeredFcmToken;

  static Future<void> initialize() async {
    if (!enabled) return;
    if (apiKey.isEmpty || appId.isEmpty ||
        senderId.isEmpty || projectId.isEmpty) {
      throw StateError(
        'Firebase aktif tapi NADI_FIREBASE_API_KEY, APP_ID, SENDER_ID atau PROJECT_ID belum lengkap.',
      );
    }
    await Firebase.initializeApp(
      options: FirebaseOptions(
        apiKey: apiKey,
        appId: appId,
        messagingSenderId: senderId,
        projectId: projectId,
        authDomain: authDomain.isEmpty ? null : authDomain,
      ),
    );
    initialized = true;
  }

  static void requireReady() {
    if (!initialized) {
      throw StateError(
        'Firebase belum aktif. Aktifkan konfigurasi project Firebase pada aplikasi.',
      );
    }
  }

  static Future<LiveSession> _exchange(User? user) async {
    try {
      if (user == null) {
        throw const NadiAuthException('Login Firebase tidak menghasilkan pengguna.');
      }
      await user.reload();
      final refreshed = FirebaseAuth.instance.currentUser;
      if (refreshed == null) {
        throw const NadiAuthException('Sesi Firebase tidak tersedia setelah penyegaran.');
      }
      if (!refreshed.emailVerified) {
        throw const NadiAuthException('Verifikasi email lewat tautan Firebase terlebih dahulu.');
      }
      final idToken = await refreshed.getIdToken(true);
      if (idToken == null || idToken.isEmpty) {
        throw const NadiAuthException('Firebase ID token tidak tersedia.');
      }
      final data = await NadiApi().call(
        'POST',
        '/api/auth/firebase',
        body: {'id_token': idToken},
      );
      final session = LiveSession(
        api: NadiApi(),
        token: data['token'] as String,
        user: (data['user'] as Map).cast<String, dynamic>(),
      );
      unawaited(registerNotifications(session));
      return session;
    } catch (_) {
      await logout();
      rethrow;
    }
  }

  static String _friendlyAuthError(FirebaseAuthException e) => switch (e.code) {
        'invalid-email' => 'Format email tidak valid.',
        'user-disabled' => 'Akun Firebase ini sedang dinonaktifkan.',
        'user-not-found' ||
        'wrong-password' ||
        'invalid-credential' =>
          'Email atau kata sandi Firebase tidak sesuai.',
        'email-already-in-use' => 'Email tersebut sudah terdaftar di Firebase.',
        'weak-password' => 'Kata sandi terlalu lemah. Gunakan minimal 6 karakter.',
        'too-many-requests' => 'Terlalu banyak percobaan. Coba lagi beberapa saat.',
        'network-request-failed' => 'Koneksi internet bermasalah. Periksa jaringan perangkat.',
        _ => 'Autentikasi Firebase gagal (${e.code}). Silakan coba lagi.',
      };

  static Future<void> _ensureGoogleInitialized() async {
    if (_googleInitialized) return;
    if (googleWebClientId.isEmpty) {
      throw const NadiAuthException(
        'Konfigurasi Google Web Client ID belum tersedia pada aplikasi.',
      );
    }
    await GoogleSignIn.instance.initialize(
      serverClientId: googleWebClientId,
    );
    _googleInitialized = true;
  }

  static Future<LiveSession> loginEmail(String email, String password) async {
    requireReady();
    try {
      final credential = await FirebaseAuth.instance
          .signInWithEmailAndPassword(email: email, password: password);
      return await _exchange(credential.user);
    } on FirebaseAuthException catch (e) {
      throw NadiAuthException(_friendlyAuthError(e));
    }
  }

  static Future<LiveSession> loginGoogle() async {
    requireReady();
    UserCredential credential;
    try {
      if (kIsWeb) {
        credential = await FirebaseAuth.instance.signInWithPopup(
          GoogleAuthProvider(),
        );
      } else {
        await _ensureGoogleInitialized();
        final googleUser = await GoogleSignIn.instance.authenticate();
        final googleToken = googleUser.authentication.idToken;
        if (googleToken == null || googleToken.isEmpty) {
          throw const NadiAuthException(
            'Token Google tidak diterima. Periksa konfigurasi OAuth dan SHA-1 aplikasi.',
          );
        }
        credential = await FirebaseAuth.instance.signInWithCredential(
          GoogleAuthProvider.credential(idToken: googleToken),
        );
      }
    } on GoogleSignInException catch (e) {
      final desc = (e.description ?? '').toLowerCase();
      if (e.code == GoogleSignInExceptionCode.canceled) {
        if (desc.contains('reauth') || desc.contains('[16]')) {
          throw const NadiAuthException(
            'Autentikasi Google ditolak oleh Google Play Services (reauth gagal). '
            'Pastikan akun Google aktif di perangkat dan konfigurasi Android OAuth / SHA-1 sudah sesuai.',
          );
        }
        throw const NadiAuthException('Masuk dengan Google dibatalkan.');
      }
      throw NadiAuthException(
        'Gagal masuk dengan Google (${e.code.name}). Periksa koneksi dan coba lagi.',
      );
    } on FirebaseAuthException catch (e) {
      throw NadiAuthException(_friendlyAuthError(e));
    }
    return _exchange(credential.user);
  }

  static Future<void> registerEmail(String email, String password) async {
    requireReady();
    try {
      final result = await FirebaseAuth.instance
          .createUserWithEmailAndPassword(email: email, password: password);
      await result.user?.sendEmailVerification();
      await FirebaseAuth.instance.signOut();
    } on FirebaseAuthException catch (e) {
      throw NadiAuthException(_friendlyAuthError(e));
    }
  }

  static Future<void> resetPassword(String email) async {
    requireReady();
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
    } on FirebaseAuthException catch (e) {
      throw NadiAuthException(_friendlyAuthError(e));
    }
  }

  static Future<void> registerNotifications(LiveSession session) async {
    if (!initialized || kIsWeb) return;
    try {
      final firebaseUser = FirebaseAuth.instance.currentUser;
      if (firebaseUser == null) return;
      final expectedUid = firebaseUser.uid;
      final settings = await FirebaseMessaging.instance.requestPermission();
      if (settings.authorizationStatus != AuthorizationStatus.authorized &&
          settings.authorizationStatus != AuthorizationStatus.provisional) {
        return;
      }
      final token = await FirebaseMessaging.instance.getToken();
      if (token != null &&
          FirebaseAuth.instance.currentUser?.uid == expectedUid) {
        await session.api.call('POST', '/api/me/fcm-token',
            token: session.token, body: {'token': token});
        _registeredFcmToken = token;
      }
      await _tokenRefreshSub?.cancel();
      _tokenRefreshSub = FirebaseMessaging.instance.onTokenRefresh.listen(
        (newToken) async {
          if (FirebaseAuth.instance.currentUser?.uid != expectedUid) return;
          try {
            await session.api.call('POST', '/api/me/fcm-token',
                token: session.token, body: {'token': newToken});
            _registeredFcmToken = newToken;
          } catch (e) {
            debugPrint('NADI FCM token refresh gagal: $e');
          }
        },
      );
    } catch (e) {
      debugPrint('NADI Firebase push belum aktif: $e');
    }
  }

  static StreamSubscription<RemoteMessage>? listenForegroundMessages(
    void Function(String title, String body) onMessage,
  ) {
    if (!initialized || kIsWeb) return null;
    return FirebaseMessaging.onMessage.listen((message) {
      final title = message.notification?.title ?? 'Notifikasi NADI HRIS';
      final body = message.notification?.body ?? '';
      onMessage(title, body);
    });
  }

  static Future<void> logout() async {
    await _tokenRefreshSub?.cancel();
    _tokenRefreshSub = null;
    _registeredFcmToken = null;
    if (!initialized) return;
    try {
      if (!kIsWeb && _googleInitialized) {
        await GoogleSignIn.instance.signOut();
      }
    } catch (e) {
      debugPrint('NADI Google signOut gagal: $e');
    }
    await FirebaseAuth.instance.signOut();
  }
}

/// Firestore output required by the course: the user sees their own notifications.
/// Firestore Security Rules restrict reads to request.auth.uid == document uid.
class FirebaseNotificationInbox extends StatelessWidget {
  const FirebaseNotificationInbox({super.key});

  @override
  Widget build(BuildContext context) {
    final uid = NadiFirebase.initialized
        ? FirebaseAuth.instance.currentUser?.uid : null;
    if (uid == null) {
      return const Center(
        child: Text('Masuk menggunakan Firebase untuk melihat notifikasi.'),
      );
    }
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('user_notifications')
          .doc(uid)
          .collection('items')
          .orderBy('created_at', descending: true)
          .limit(30)
          .snapshots(),
      builder: (context, snap) {
        if (snap.hasError) {
          return Center(child: Text('Gagal memuat notifikasi: ${snap.error}'));
        }
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final records = snap.data!.docs;
        if (records.isEmpty) {
          return const Center(child: Text('Belum ada notifikasi Firebase.'));
        }
        return ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: records.length,
          separatorBuilder: (context, index) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final item = records[index].data();
            final createdRaw = (item['created_at'] ?? '').toString();
            String formattedTime = '';
            if (createdRaw.isNotEmpty) {
              try {
                final dt = DateTime.parse(createdRaw).toLocal();
                formattedTime =
                    '${dt.day.toString().padLeft(2, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.year} '
                    '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
              } catch (_) {}
            }
            final unread = item['is_read'] != true;
            return Card(
              child: ListTile(
                leading: const Icon(Icons.notifications_outlined,
                    color: Color(0xFF245BE8)),
                title: Row(
                  children: [
                    Expanded(
                      child: Text(
                        (item['title'] ?? 'Notifikasi').toString(),
                        style: TextStyle(
                          fontWeight: unread ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ),
                    if (unread)
                      Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: Color(0xFF245BE8),
                          shape: BoxShape.circle,
                        ),
                      ),
                  ],
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text((item['body'] ?? '').toString()),
                    if (formattedTime.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        formattedTime,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF71849A),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
