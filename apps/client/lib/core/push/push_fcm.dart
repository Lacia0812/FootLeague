// getToken/deleteToken/onTokenRefresh are deprecated in favour of Firebase installation ids, but the server API stores and sends to registration tokens (HTTP v1 "token" target).
// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'push_platform.dart';

PushPlatform createPushPlatform() => defaultTargetPlatform == TargetPlatform.android ? FcmPushPlatform() : const UnsupportedPushPlatform();

/// Android push through Firebase Cloud Messaging. A build without android/app/google-services.json has no Firebase config: initialisation fails and the platform reports "unsupported".
class FcmPushPlatform implements PushPlatform {
  static const _askedKey = 'push_permission_asked', _tokenKey = 'push_token_issued';
  Future<bool>? _ready;
  Future<bool> _init() => _ready ??= () async {
    try { await Firebase.initializeApp(); return true; } catch (_) { return false; }
  }();

  @override
  Future<PushStatus> status() async {
    if (!await _init()) return PushStatus.unsupported;
    final s = (await FirebaseMessaging.instance.getNotificationSettings()).authorizationStatus;
    if (s == AuthorizationStatus.authorized || s == AuthorizationStatus.provisional) return PushStatus.granted;
    // Android reports "denied" before the first request too; only call it a refusal once the user has really been asked.
    final asked = (await SharedPreferences.getInstance()).getBool(_askedKey) ?? false;
    return asked ? PushStatus.denied : PushStatus.undetermined;
  }

  @override
  Future<PushStatus> enable() async {
    if (!await _init()) return PushStatus.unsupported;
    await FirebaseMessaging.instance.requestPermission();
    await (await SharedPreferences.getInstance()).setBool(_askedKey, true);
    return status();
  }

  @override
  Future<String?> token() async {
    if (!await _init()) return null;
    final token = await FirebaseMessaging.instance.getToken();
    if (token != null) await (await SharedPreferences.getInstance()).setBool(_tokenKey, true);
    return token;
  }

  @override
  Future<void> forget() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_tokenKey) != true || !await _init()) return;
    await FirebaseMessaging.instance.deleteToken();
    await prefs.remove(_tokenKey);
  }

  Stream<T> _whenReady<T>(Stream<T> Function() source) async* { if (await _init()) yield* source(); }
  @override
  Stream<String> get tokenChanges => _whenReady(() => FirebaseMessaging.instance.onTokenRefresh);
  @override
  Stream<PushNote> get foreground => _whenReady(() => FirebaseMessaging.onMessage.map(_note));
  @override
  Stream<PushNote> get opened => _whenReady(() async* {
    final first = await FirebaseMessaging.instance.getInitialMessage();
    if (first != null) yield _note(first);
    yield* FirebaseMessaging.onMessageOpenedApp.map(_note);
  });

  static PushNote _note(RemoteMessage m) => (title: m.notification?.title ?? '', body: m.notification?.body ?? '', data: {for (final e in m.data.entries) e.key: '${e.value}'});
}
