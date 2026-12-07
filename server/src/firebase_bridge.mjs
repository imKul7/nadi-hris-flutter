// Firebase Admin is used ONLY on the trusted Node.js backend.
// This module deliberately does not load credentials or Firebase packages in SQLite-only tests.
let clients;
async function services() {
  if (!process.env.NADI_FIREBASE_PROJECT_ID) {
    const e = new Error('Firebase server belum dikonfigurasi');
    e.status = 503;
    throw e;
  }
  if (!clients) {
    clients = (async () => {
      const [{ getApps, initializeApp, applicationDefault },
        { getAuth }, { getMessaging }, { getFirestore }] = await Promise.all([
          import('firebase-admin/app'), import('firebase-admin/auth'),
          import('firebase-admin/messaging'), import('firebase-admin/firestore'),
        ]);
      const app = getApps().find(a => a.name === 'nadi-hris') ??
        initializeApp({
          credential: applicationDefault(),
          projectId: process.env.NADI_FIREBASE_PROJECT_ID,
        }, 'nadi-hris');
      return { auth: getAuth(app), messaging: getMessaging(app), firestore: getFirestore(app) };
    })();
  }
  return clients;
}

export const firebaseBridge = {
  async verifyIdToken(token) {
    const { auth } = await services();
    return auth.verifyIdToken(token, true);
  },
  async publish({ uid, title, body, tokens = [] }) {
    if (!uid || !process.env.NADI_FIREBASE_PROJECT_ID) return;
    const { firestore, messaging } = await services();
    const safeTitle = String(title).slice(0, 100);
    const safeBody = String(body).slice(0, 250);
    await firestore.collection('user_notifications').doc(uid).collection('items').add({
      title: safeTitle, body: safeBody,
      created_at: new Date().toISOString(), is_read: false,
    });
    if (tokens.length) {
      await messaging.sendEachForMulticast({
        tokens: tokens.slice(0, 500),
        notification: { title: safeTitle, body: safeBody },
      });
    }
  },
};
