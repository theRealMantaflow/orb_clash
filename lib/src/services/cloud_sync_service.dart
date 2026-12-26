import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'storage_service.dart';

/// Optional Google Account sign-in and Cloud Firestore save service.
///
/// Uses the `google_sign_in` v7 singleton API (`GoogleSignIn.instance`) and
/// fails safely offline or when Firebase is unconfigured so the game remains
/// 100% playable as a guest.
class CloudSyncService extends ChangeNotifier {
  CloudSyncService({required this.storage});

  final StorageService storage;

  FirebaseAuth? _auth;
  FirebaseFirestore? _firestore;
  StreamSubscription<User?>? _authSub;
  Timer? _debounceTimer;

  bool _googleInitialized = false;
  bool _isAvailable = false;
  bool _isSyncing = false;
  bool _hasSynced = false;
  bool _syncQueued = false;
  bool _disposed = false;
  String? _lastSyncError;

  static const Duration _syncDebounce = Duration(milliseconds: 1200);

  // --- Public Reactive State ---
  bool get isAvailable => _isAvailable;
  bool get isSignedIn => _isAvailable && _auth?.currentUser != null;
  bool get isSyncing => _isSyncing;
  bool get hasSynced => _hasSynced;
  String? get userEmail => _auth?.currentUser?.email;
  String? get userDisplayName => _auth?.currentUser?.displayName;
  String? get lastSyncError => _lastSyncError;

  /// Initializes Google Sign-In once and binds Firebase Auth/Firestore.
  /// Never throws if Firebase is unconfigured or the device is offline.
  Future<void> init({required bool firebaseReady}) async {
    if (!firebaseReady) {
      _isAvailable = false;
      _notify();
      return;
    }

    try {
      if (Firebase.apps.isEmpty) {
        _isAvailable = false;
        _notify();
        return;
      }

      if (!_googleInitialized) {
        await GoogleSignIn.instance.initialize();
        _googleInitialized = true;
      }

      _auth = FirebaseAuth.instance;
      _firestore = FirebaseFirestore.instance;
      _isAvailable = true;

      _authSub?.cancel();
      _authSub = _auth!.authStateChanges().listen((_) {
        _notify();
      });

      _notify();

      if (_auth!.currentUser != null) {
        unawaited(_syncNowInternal());
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('CloudSyncService.init fallback (offline/unconfigured): $e');
      }
      _isAvailable = false;
      _lastSyncError = null;
      _notify();
    }
  }

  /// Launches the Google account picker, signs in to Firebase Auth, and runs
  /// a non-destructive cloud merge. Returns `true` on success.
  Future<bool> signInWithGoogle() async {
    if (!_isAvailable) {
      _lastSyncError = 'Cloud save unavailable.';
      _notify();
      return false;
    }
    if (_isSyncing) return false;

    _isSyncing = true;
    _lastSyncError = null;
    _notify();

    try {
      final GoogleSignInAccount account =
          await GoogleSignIn.instance.authenticate();
      final String? idToken = account.authentication.idToken;
      if (idToken == null || idToken.isEmpty) {
        _lastSyncError = 'Google sign-in token missing.';
        return false;
      }

      final OAuthCredential credential =
          GoogleAuthProvider.credential(idToken: idToken);
      await _auth!.signInWithCredential(credential);

      await _performSync();
      return true;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        // User dismissed the account picker — stay silent.
        _lastSyncError = null;
        return false;
      }
      _lastSyncError = 'Sign-in cancelled or failed.';
      if (kDebugMode) {
        debugPrint('GoogleSignInException: ${e.code} ${e.description}');
      }
      return false;
    } on FirebaseAuthException catch (e) {
      _lastSyncError = _friendlyAuthError(e.code);
      if (kDebugMode) {
        debugPrint('FirebaseAuthException: ${e.code} ${e.message}');
      }
      return false;
    } catch (e) {
      _lastSyncError = 'Sign-in unavailable offline.';
      if (kDebugMode) {
        debugPrint('CloudSyncService.signInWithGoogle error: $e');
      }
      return false;
    } finally {
      _isSyncing = false;
      _notify();
      if (_syncQueued && isSignedIn) {
        _syncQueued = false;
        unawaited(_syncNowInternal());
      }
    }
  }

  /// Signs out from both Firebase Auth and Google Sign-In while keeping all
  /// local device progress intact.
  Future<void> signOut() async {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _syncQueued = false;

    if (_isAvailable) {
      try {
        await _auth?.signOut();
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Firebase signOut error: $e');
        }
      }
      try {
        if (_googleInitialized) {
          await GoogleSignIn.instance.signOut();
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('GoogleSignIn signOut error: $e');
        }
      }
    }

    _hasSynced = false;
    _lastSyncError = null;
    _notify();
  }

  /// Debounced, fire-and-forget cloud sync. Safe to call after match end,
  /// purchases, or supporter unlocks — never throws or blocks gameplay.
  Future<void> syncNow({bool immediate = false}) async {
    if (!_isAvailable || !isSignedIn) return;

    if (immediate) {
      _debounceTimer?.cancel();
      _debounceTimer = null;
      await _syncNowInternal();
      return;
    }

    _debounceTimer?.cancel();
    _debounceTimer = Timer(_syncDebounce, () {
      _debounceTimer = null;
      unawaited(_syncNowInternal());
    });
  }

  Future<void> _syncNowInternal() async {
    if (!_isAvailable || !isSignedIn) return;
    if (_isSyncing) {
      _syncQueued = true;
      return;
    }

    _isSyncing = true;
    _notify();

    try {
      await _performSync();
    } on FirebaseException catch (e) {
      _lastSyncError = _friendlyFirestoreError(e.code);
      if (kDebugMode) {
        debugPrint('Cloud sync FirebaseException: ${e.code} ${e.message}');
      }
    } catch (e) {
      _lastSyncError = 'Sync failed — check connection.';
      if (kDebugMode) {
        debugPrint('Cloud sync error: $e');
      }
    } finally {
      _isSyncing = false;
      _notify();
      if (_syncQueued && isSignedIn) {
        _syncQueued = false;
        unawaited(_syncNowInternal());
      }
    }
  }

  Future<void> _performSync() async {
    final user = _auth?.currentUser;
    final firestore = _firestore;
    if (user == null || firestore == null) return;

    final docRef = firestore.collection('users').doc(user.uid);
    final snapshot = await docRef.get();
    final remoteData = snapshot.data();
    if (snapshot.exists && remoteData != null) {
      await storage.mergeCloudSnapshot(remoteData);
    }

    final merged = storage.exportCloudSnapshot();
    await docRef.set(merged, SetOptions(merge: true));

    _hasSynced = true;
    _lastSyncError = null;
  }

  /// Google Play Account Deletion compliance: deletes `users/{uid}` from
  /// Firestore and deletes the Firebase Auth account, leaving local device
  /// progress untouched.
  Future<bool> deleteCloudAccount() async {
    if (!_isAvailable || !isSignedIn) return false;
    final user = _auth?.currentUser;
    final firestore = _firestore;
    if (user == null || firestore == null) return false;

    _debounceTimer?.cancel();
    _debounceTimer = null;
    _syncQueued = false;

    _isSyncing = true;
    _lastSyncError = null;
    _notify();

    try {
      await firestore.collection('users').doc(user.uid).delete();
      await user.delete();

      try {
        if (_googleInitialized) {
          await GoogleSignIn.instance.signOut();
        }
      } catch (_) {}

      _hasSynced = false;
      _lastSyncError = null;
      return true;
    } on FirebaseAuthException catch (e) {
      if (e.code == 'requires-recent-login') {
        _lastSyncError = 'Sign out & back in, then retry delete.';
      } else {
        _lastSyncError = _friendlyAuthError(e.code);
      }
      if (kDebugMode) {
        debugPrint('deleteCloudAccount auth error: ${e.code} ${e.message}');
      }
      return false;
    } on FirebaseException catch (e) {
      _lastSyncError = _friendlyFirestoreError(e.code);
      if (kDebugMode) {
        debugPrint('deleteCloudAccount firestore error: ${e.code} ${e.message}');
      }
      return false;
    } catch (e) {
      _lastSyncError = 'Delete failed — check connection.';
      if (kDebugMode) {
        debugPrint('deleteCloudAccount error: $e');
      }
      return false;
    } finally {
      _isSyncing = false;
      _notify();
    }
  }

  static String _friendlyAuthError(String code) {
    switch (code) {
      case 'network-request-failed':
        return 'No internet connection.';
      case 'user-disabled':
        return 'Account is disabled.';
      case 'account-exists-with-different-credential':
        return 'Account uses a different login.';
      case 'invalid-credential':
        return 'Sign-in expired. Try again.';
      case 'requires-recent-login':
        return 'Sign out & back in to retry.';
      default:
        return 'Sign-in failed. Try again.';
    }
  }

  static String _friendlyFirestoreError(String code) {
    switch (code) {
      case 'unavailable':
      case 'deadline-exceeded':
        return 'Offline — will sync later.';
      case 'permission-denied':
        return 'Cloud access denied.';
      case 'unauthenticated':
        return 'Please sign in again.';
      default:
        return 'Sync failed — try again.';
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _authSub?.cancel();
    _authSub = null;
    super.dispose();
  }
}
