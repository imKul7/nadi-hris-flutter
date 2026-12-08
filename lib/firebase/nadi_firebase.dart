import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../live/api.dart';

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
    if (user == null) {
      throw StateError('Login Firebase tidak menghasilkan pengguna.');
    }
    await user.reload();
    final refreshed = FirebaseAuth.instance.currentUser;
    if (refreshed == null) {
      throw StateError('Sesi Firebase tidak tersedia setelah penyegaran.');
    }
    if (!refreshed.emailVerified) {
      throw StateError('Verifikasi email lewat tautan Firebase terlebih dahulu.');
    }
    final idToken = await refreshed.getIdToken(true);
    if (idToken == null || idToken.isEmpty) {
      throw StateError('Firebase ID token tidak tersedia.');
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
  }

  static Future<LiveSession> loginEmail(String email, String password) async {
    requireReady();
    final credential = await FirebaseAuth.instance
        .signInWithEmailAndPassword(email: email, password: password);
    return _exchange(credential.user);
  }

  static Future<LiveSession> loginGoogle() async {
    requireReady();
    UserCredential credential;
    if (kIsWeb) {
      credential = await FirebaseAuth.instance.signInWithPopup(
        GoogleAuthProvider(),
      );
    } else {
      if (!_googleInitialized) {
        await GoogleSignIn.instance.initialize(
          serverClientId: googleWebClientId.isEmpty ? null : googleWebClientId,
        );
        _googleInitialized = true;
      }
      final googleUser = await GoogleSignIn.instance.authenticate();
      final googleToken = googleUser.authentication.idToken;
      if (googleToken == null) {
        throw StateError('Google ID token kosong. Periksa konfigurasi SHA-1 dan OAuth.');
      }
      credential = await FirebaseAuth.instance.signInWithCredential(
        GoogleAuthProvider.credential(idToken: googleToken),
      );
    }
    return _exchange(credential.user);
  }

  static Future<void> registerEmail(String email, String password) async {
    requireReady();
    final result = await FirebaseAuth.instance
        .createUserWithEmailAndPassword(email: email, password: password);
    await result.user?.sendEmailVerification();
    await FirebaseAuth.instance.signOut();
  }

  static Future<void> resetPassword(String email) async {
    requireReady();
    await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
  }

  static Future<void> registerNotifications(LiveSession session) async {
    if (!initialized || kIsWeb) return;
    try {
      final firebaseUser = FirebaseAuth.instance.currentUser;
      if (firebaseUser == null) return;
      final settings = await FirebaseMessaging.instance.requestPermission();
      if (settings.authorizationStatus != AuthorizationStatus.authorized &&
          settings.authorizationStatus != AuthorizationStatus.provisional) {
        return;
      }
      final token = await FirebaseMessaging.instance.getToken();
      if (token != null) {
        await session.api.call('POST', '/api/me/fcm-token',
            token: session.token, body: {'token': token});
      }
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
    if (initialized) await FirebaseAuth.instance.signOut();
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
