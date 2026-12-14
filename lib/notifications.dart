import 'dart:convert';
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import 'l10n.dart';
import 'library.dart';
import 'my_list.dart';
import 'tmdb.dart';

/// Avisos de "tu pendiente ya está disponible".
///
/// Sin servidor: Android ejecuta [checkPendingAndNotify] en segundo plano unas dos
/// veces al día. Solo avisa cuando una pendiente PASA a estar disponible en tu país
/// en alguna de tus plataformas (o en cualquiera, si no has elegido plataformas).

const _taskName = 'checkPendingAvailable';
const _kEnabled = 'notif_enabled';
const _kAvailable = 'notif_available'; // pendientes que ya estaban disponibles
const _kAsked = 'notif_permission_asked';
const _kSpanish = 'ui_spanish'; // idioma, para los avisos en segundo plano
const _channelId = 'pending_available';

final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();

/// Pantalla a la que llevar al tocar un aviso (la pone main.dart).
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

/// Lo que hace la app al tocar un aviso: abrir la película. Lo define main.dart.
void Function(MediaItem item)? onOpenFromNotification;

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    DartPluginRegistrant.ensureInitialized();
    try {
      await checkPendingAndNotify();
    } catch (_) {}
    return true;
  });
}

class Notifier {
  Notifier._();
  static final Notifier instance = Notifier._();

  int _lastPendingCount = -1;

  /// Se llama al arrancar la app.
  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kSpanish, isSpanish);
      await _initPlugin();

      // ¿Se abrió la app tocando un aviso?
      final launch = await _plugin.getNotificationAppLaunchDetails();
      final payload = launch?.notificationResponse?.payload;
      if ((launch?.didNotificationLaunchApp ?? false) && payload != null) _open(payload);

      await Workmanager().initialize(callbackDispatcher);
      await Workmanager().registerPeriodicTask(
        _taskName,
        _taskName,
        frequency: const Duration(hours: 12),
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
      );
    } catch (_) {}

    // Pedimos permiso la primera vez que el usuario apunta una pendiente.
    final lib = Library.instance;
    _lastPendingCount = lib.pending.length;
    lib.addListener(() {
      final n = lib.pending.length;
      if (n > _lastPendingCount) _askPermissionOnce();
      _lastPendingCount = n;
    });
    if (lib.pending.isNotEmpty) _askPermissionOnce();
  }

  Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kEnabled) ?? true;
  }

  Future<void> setEnabled(bool on) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kEnabled, on);
    if (on) await _requestPermission();
  }

  Future<void> _askPermissionOnce() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_kAsked) ?? false) return;
    await prefs.setBool(_kAsked, true);
    await _requestPermission();
  }

  Future<void> _requestPermission() async {
    try {
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
    } catch (_) {}
  }
}

Future<void> _initPlugin() async {
  await _plugin.initialize(
    const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
    onDidReceiveNotificationResponse: (r) {
      final p = r.payload;
      if (p != null) _open(p);
    },
  );
}

void _open(String payload) {
  try {
    final item = SavedItem.fromJson(jsonDecode(payload) as Map<String, dynamic>).toMediaItem();
    onOpenFromNotification?.call(item);
  } catch (_) {}
}

/// Revisa las pendientes y avisa de las que acaban de quedar disponibles.
Future<void> checkPendingAndNotify() async {
  final prefs = await SharedPreferences.getInstance();
  if (!(prefs.getBool(_kEnabled) ?? true)) return;
  final es = prefs.getBool(_kSpanish) ?? isSpanish;
  String t(String a, String b) => es ? a : b;

  final lib = Library.instance;
  await lib.load();
  final region = prefs.getString('home') ?? deviceCountry ?? 'ES';
  final mine = lib.myProviders;
  final pending = lib.pending.take(40).toList();

  final available = <String>{};
  final fresh = <(SavedItem, List<String>)>[];
  final before = prefs.getStringList(_kAvailable);
  for (final it in pending) {
    try {
      final a = await Tmdb.instance.availability(it.toMediaItem());
      final inc = includedIn(a, region);
      final yours = mine.isEmpty ? inc : inc.where((p) => mine.contains(p.id)).toList();
      if (yours.isEmpty) continue;
      available.add(it.key);
      if (before != null && !before.contains(it.key)) fresh.add((it, yours.map((p) => p.name).toList()));
    } catch (_) {}
  }
  // La primera vez solo se toma nota (no avisamos de lo que ya estaba disponible).
  await prefs.setStringList(_kAvailable, available.toList());
  if (fresh.isEmpty) return;

  await _initPlugin();
  final details = NotificationDetails(
    android: AndroidNotificationDetails(
      _channelId,
      t('Pendientes disponibles', 'Watchlist available'),
      channelDescription: t('Avisa cuando una de tus pendientes llega a tus plataformas',
          'Lets you know when a watchlist title arrives on your platforms'),
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
    ),
  );

  if (fresh.length <= 3) {
    for (final (it, where) in fresh) {
      await _plugin.show(
        it.key.hashCode & 0x7fffffff,
        t('¡Ya puedes ver «${it.title}»!', 'You can now watch “${it.title}”!'),
        t('Ya está en ${where.join(', ')}.', 'It’s now on ${where.join(', ')}.'),
        details,
        payload: jsonEncode(it.toJson()),
      );
    }
  } else {
    final names = fresh.map((f) => f.$1.title).take(3).join(', ');
    await _plugin.show(
      1,
      t('${fresh.length} de tus pendientes ya están disponibles', '${fresh.length} titles on your watchlist are now available'),
      t('$names y más.', '$names and more.'),
      details,
    );
  }
}
