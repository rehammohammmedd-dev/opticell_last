import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String kDefaultApiReportsEndpoint =
    'https://opticelllast-production.up.railway.app/api/reports';
const String kHelpChatEndpoint = 'https://opticell.vercel.app/api/chat-external';

final ValueNotifier<ThemeMode> themeModeNotifier = ValueNotifier(
  ThemeMode.light,
);
final ValueNotifier<bool> notificationsEnabledNotifier = ValueNotifier<bool>(
  true,
);
final ValueNotifier<bool> autoRefreshNotifier = ValueNotifier<bool>(false);
final ValueNotifier<int> refreshIntervalNotifier = ValueNotifier<int>(5);
final ValueNotifier<String> apiEndpointNotifier = ValueNotifier<String>(
  kDefaultApiReportsEndpoint,
);

class NotifItem {
  final String id;
  final String title;
  final String body;
  final DateTime time;
  final IconData icon;
  final Color color;
  final Color bg;
  bool read;

  NotifItem({
    required this.id,
    required this.title,
    required this.body,
    required this.time,
    required this.icon,
    required this.color,
    required this.bg,
    this.read = false,
  });
}

final ValueNotifier<List<NotifItem>> globalNotificationsNotifier = ValueNotifier<List<NotifItem>>([]);

Future<void> loadSavedSettings() async {
  final prefs = await SharedPreferences.getInstance();
  themeModeNotifier.value = prefs.getBool('darkMode') == true
      ? ThemeMode.dark
      : ThemeMode.light;
  notificationsEnabledNotifier.value = prefs.getBool('notifications') ?? true;
  autoRefreshNotifier.value = prefs.getBool('autoRefresh') ?? false;
  refreshIntervalNotifier.value = prefs.getInt('refreshInterval') ?? 5;
  apiEndpointNotifier.value =
      prefs.getString('apiEndpoint') ?? kDefaultApiReportsEndpoint;
}

Future<void> saveSetting(String key, dynamic value) async {
  final prefs = await SharedPreferences.getInstance();
  if (value is bool) await prefs.setBool(key, value);
  if (value is int) await prefs.setInt(key, value);
  if (value is String) await prefs.setString(key, value);
}
