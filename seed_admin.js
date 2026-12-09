/**
 * seed_admin.js
 * Run once to create the admin Firebase Auth account + Firestore document.
 *
 * Usage:
 *   node seed_admin.js
 *
 * Requires: npm install firebase-admin
 * Place your serviceAccountKey.json next to this file (already present at api/serviceAccountKey.json)
 */

const admin = require('firebase-admin');
const path  = require('path');

// ── Config ─────────────────────────────────────────────────────────────────
const SERVICE_ACCOUNT_PATH = path.join(__dirname, 'api', 'serviceAccountKey.json');

const ADMIN_EMAIL    = 'admin@crowdsy.com';
const ADMIN_PASSWORD = 'admin@1920';
const ADMIN_NAME     = 'Crowdsy Admin';
const ADMIN_CITY     = 'Pune';          // change if needed
// ───────────────────────────────────────────────────────────────────────────

admin.initializeApp({
  credential: admin.credential.cert(require(SERVICE_ACCOUNT_PATH)),
});

const auth = admin.auth();
const db   = admin.firestore();

async function seedAdmin() {
  console.log('🔧 Seeding admin account...\n');

  // 1. Create Firebase Auth user ──────────────────────────────────────────
  let uid;
  try {
    const existing = await auth.getUserByEmail(ADMIN_EMAIL);
    uid = existing.uid;
    console.log(`ℹ️  Auth user already exists: ${uid}`);

    // Update password in case it changed
    await auth.updateUser(uid, { password: ADMIN_PASSWORD, displayName: ADMIN_NAME });
    console.log('✅ Auth user password/name updated.');
  } catch (err) {
    if (err.code === 'auth/user-not-found') {
      const newUser = await auth.createUser({
        email:        ADMIN_EMAIL,
        password:     ADMIN_PASSWORD,
        displayName:  ADMIN_NAME,
        emailVerified: true,
      });
      uid = newUser.uid;
      console.log(`✅ Firebase Auth user created: ${uid}`);
    } else {
      throw err;
    }
  }

  // 2. Create / overwrite Firestore users document ────────────────────────
  const userRef = db.collection('users').doc(uid);
  await userRef.set({
    uid,
    name:      ADMIN_NAME,
    email:     ADMIN_EMAIL,
    role:      'admin',
    city:      ADMIN_CITY,
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  console.log(`✅ Firestore users/${uid} document written.`);

  console.log('\n🎉 Done!');
  console.log(`   Email    : ${ADMIN_EMAIL}`);
  console.log(`   Password : ${ADMIN_PASSWORD}`);
  console.log(`   Role     : admin`);
  console.log(`   UID      : ${uid}`);

  process.exit(0);
}

seedAdmin().catch((err) => {
  console.error('❌ Error:', err);
  process.exit(1);
});
