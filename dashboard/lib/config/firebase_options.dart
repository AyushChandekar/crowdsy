import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      return web;
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      default:
        throw UnsupportedError(
          'DefaultFirebaseOptions are not supported for this platform.',
        );
    }
  }

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: "AIzaSyBEZqcli7Rg3haxO5mpi0vnHCzR0Un7U4M",
    authDomain: "crowdsy-v1.firebaseapp.com",
    projectId: "crowdsy-v1",
    storageBucket: "crowdsy-v1.firebasestorage.app",
    messagingSenderId: "107129198382",
    appId: "1:107129198382:web:d20528b4506ed84d480cbf",
    measurementId: "G-7Q39X8FW4L",
  );

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyBf6Jd-foMNatDCCngEDGTwKlHsxBSa6DY',
    appId: '1:107129198382:android:ceb835ec47410395480cbf',
    messagingSenderId: '107129198382',
    projectId: 'crowdsy-v1',
    storageBucket: 'crowdsy-v1.firebasestorage.app',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'YOUR_IOS_API_KEY',
    appId: 'YOUR_IOS_APP_ID',
    messagingSenderId: 'YOUR_MESSAGING_SENDER_ID',
    projectId: 'YOUR_PROJECT_ID',
    storageBucket: 'YOUR_STORAGE_BUCKET',
    iosBundleId: 'YOUR_IOS_BUNDLE_ID',
  );
}
