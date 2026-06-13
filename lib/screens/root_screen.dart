import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import '../app_state.dart';
import 'common.dart';
import 'dashboard_screen.dart';
import 'reports_screen.dart';
import 'settings_screen.dart';
import 'help_screen.dart';

import 'package:intl/intl.dart';

final FlutterLocalNotificationsPlugin _notificationsPlugin =
    FlutterLocalNotificationsPlugin();

Future<void> _showNotification(String title, String body, {bool isCritical = false}) async {
  final androidDetails = AndroidNotificationDetails(
    isCritical ? 'opticell_critical_v2' : 'opticell_warning_v2',
    isCritical ? 'Critical Alerts' : 'Warning Alerts',
    channelDescription: isCritical 
        ? 'Urgent system alerts requiring immediate attention' 
        : 'System warning alerts',
    importance: Importance.max,
    priority: Priority.max,
    icon: '@mipmap/ic_launcher',
    color: isCritical ? const Color(0xFFD32F2F) : const Color(0xFFF57C00),
    styleInformation: BigTextStyleInformation(
      body,
      htmlFormatBigText: true,
      contentTitle: isCritical ? '<b>🚨 $title</b>' : '<b>⚠️ $title</b>',
      htmlFormatContentTitle: true,
    ),
  );
  
  final details = NotificationDetails(
    android: androidDetails,
    iOS: const DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    ),
  );
  
  // Use a random ID so notifications can stack
  final notificationId = Random().nextInt(100000);
  await _notificationsPlugin.show(notificationId, title, body, details);
}

class RootScreen extends StatefulWidget {
  final UserModel user;
  const RootScreen({super.key, required this.user});

  @override
  State<RootScreen> createState() => _RootScreenState();
}

class _RootScreenState extends State<RootScreen> {
  int _selectedIndex = 0;
  List<BatchReport> _allReports = [];
  bool _loading = true;
  bool _sseConnected = false;
  Timer? _refreshTimer;
  Timer? _reconnectTimer;
  StreamSubscription<List<BatchReport>>? _sseSub;
  String? _currentSseEndpoint;

  @override
  void initState() {
    super.initState();
    _loadData();
    autoRefreshNotifier.addListener(_onAutoRefreshChanged);
    refreshIntervalNotifier.addListener(_onAutoRefreshChanged);
    apiEndpointNotifier.addListener(_loadData);
    apiEndpointNotifier.addListener(_startSse);
    if (autoRefreshNotifier.value) _startTimer();
    // attempt SSE immediately
    _startSse();
    // Start UI-only demo simulation
    _startSimulation();
  }

  void _onAutoRefreshChanged() {
    if (autoRefreshNotifier.value) {
      _startTimer();
    } else {
      _stopTimer();
    }
  }

  void _startTimer() {
    _stopTimer();
    final minutes = refreshIntervalNotifier.value;
    _refreshTimer = Timer.periodic(
      Duration(minutes: minutes),
      (_) => _loadData(),
    );
  }

  void _stopTimer() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
  }

  void _setSseConnected(bool connected) {
    if (!mounted) return;
    if (connected && !_sseConnected) {
      debugPrint('[SSE] ✅ Connected — live updates active');
      // SSE is now the source of truth; stop any periodic HTTP polling
      _stopTimer();
    } else if (!connected && _sseConnected) {
      debugPrint('[SSE] ❌ Disconnected — will auto-reconnect');
    }
    setState(() => _sseConnected = connected);
  }

  void _scheduleReconnect() {
    if (_reconnectTimer != null || !mounted) return;
    _reconnectTimer = Timer(const Duration(seconds: 3), () {
      _reconnectTimer = null;
      _startSse();
    });
  }

  void _startSse() {
    final endpoint = apiEndpointNotifier.value.trim();
    if (endpoint.isEmpty) return;
    if (_sseSub != null && _currentSseEndpoint == endpoint) return;

    _stopSse();
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _setSseConnected(false);
    _currentSseEndpoint = endpoint;

    try {
      _sseSub = ApiService.streamReports(endpoint).listen(
        (reports) {
          if (!mounted) return;
          debugPrint('[SSE] 📦 Event received: ${reports.length} report(s)');
          for (final r in reports) {
            debugPrint('[SSE]   → id=${r.id} title=${r.title} status=${r.status.name}');
          }
          // Lock SSE-updated batches out of simulation ONLY for live individual updates.
          // The initial snapshot (e.g. 100 reports) should not be locked.
          if (reports.length == 1) {
            for (final r in reports) {
              _sseLockedIds.add(r.id);
              _simulatedStatuses.remove(r.id);
            }
            _triggerAlertsIfNeeded(reports);
          }
          _setSseConnected(true);
          setState(() {
            _allReports = _mergeReports(_allReports, reports);
            _loading = false;
          });
          debugPrint('[SSE] 📊 Dashboard updated — total=${_allReports.length}');
          debugPrint('[SSE] 📋 Reports updated — total=${_allReports.length}');
        },
        onError: (e) {
          if (!mounted) return;
          _setSseConnected(false);
          _stopSse();
          _scheduleReconnect();
        },
        onDone: () {
          if (!mounted) return;
          _setSseConnected(false);
          _stopSse();
          _scheduleReconnect();
        },
        cancelOnError: true,
      );
    } catch (_) {
      _setSseConnected(false);
      _scheduleReconnect();
    }
  }

  void _stopSse() {
    _sseSub?.cancel();
    _sseSub = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
  }

  List<BatchReport> _mergeReports(
    List<BatchReport> existing,
    List<BatchReport> incoming,
  ) {
    final merged = [...existing];
    for (final report in incoming) {
      final index = merged.indexWhere((item) => item.id == report.id);
      if (index >= 0) {
        merged[index] = report;
      } else {
        merged.insert(0, report);
      }
    }
    return merged;
  }

  // ── UI-only demo simulation (presentation layer only) ─────────
  final Random _random = Random();
  Timer? _simulationTimer;
  final Map<String, BatchStatus> _simulatedStatuses = {};
  final Set<String> _sseLockedIds = {};

  void _startSimulation() {
    _scheduleNextSimulation();
  }

  void _stopSimulation() {
    _simulationTimer?.cancel();
    _simulationTimer = null;
  }

  void _scheduleNextSimulation() {
    _simulationTimer?.cancel();
    if (!mounted) return;
    // Random interval between 2000ms and 4000ms
    final delay = Duration(milliseconds: 2000 + _random.nextInt(2000));
    _simulationTimer = Timer(delay, () {
      _simulateStatusChange();
      _scheduleNextSimulation();
    });
  }

  /// Weighted random status: 50% warning, 30% normal, 20% critical.
  BatchStatus _weightedRandomStatus() {
    final roll = _random.nextInt(100);
    if (roll < 30) return BatchStatus.normal;    // 0–29  → 30%
    if (roll < 80) return BatchStatus.warning;   // 30–79 → 50%
    return BatchStatus.critical;                  // 80–99 → 20%
  }

  // ── Alerts Throttling ─────────
  DateTime _lastNotificationTime = DateTime.fromMillisecondsSinceEpoch(0);

  void _triggerAlertsIfNeeded(Iterable<BatchReport> newlyChangedReports) {
    if (!mounted) return;
    final now = DateTime.now();
    // Throttle notifications to at most one every 5 seconds to prevent spam
    if (now.difference(_lastNotificationTime).inSeconds < 5) return;

    final criticals = newlyChangedReports.where((r) => r.status == BatchStatus.critical).toList();
    final warnings = newlyChangedReports.where((r) => r.status == BatchStatus.warning).toList();

    final timeStr = DateFormat('hh:mm:ss a').format(now);

    if (criticals.isNotEmpty) {
      _showNotification(
        'Critical Alert',
        '${criticals.length} batch(es) reached CRITICAL status at $timeStr.<br><i>Immediate action required.</i>',
        isCritical: true,
      );
      
      final newNotifs = List<NotifItem>.from(globalNotificationsNotifier.value);
      newNotifs.insert(0, NotifItem(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        title: 'Critical Alert',
        body: '${criticals.length} batch(es) reached CRITICAL status at $timeStr. Immediate action required.',
        time: now,
        icon: Icons.error_outline,
        color: const Color(0xFFC10007),
        bg: const Color(0xFFFFE2E2),
      ));
      globalNotificationsNotifier.value = newNotifs;
      hasUnreadNotifier.value = true;
      
      _lastNotificationTime = now;
    } else if (warnings.isNotEmpty) {
      _showNotification(
        'Warning Alert',
        '${warnings.length} batch(es) showing WARNING signs at $timeStr.',
        isCritical: false,
      );
      
      final newNotifs = List<NotifItem>.from(globalNotificationsNotifier.value);
      newNotifs.insert(0, NotifItem(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        title: 'Warning Alert',
        body: '${warnings.length} batch(es) showing WARNING signs at $timeStr.',
        time: now,
        icon: Icons.warning_amber_outlined,
        color: const Color(0xFFA65F00),
        bg: const Color(0xFFFEF9C2),
      ));
      globalNotificationsNotifier.value = newNotifs;
      hasUnreadNotifier.value = true;
      
      _lastNotificationTime = now;
    }
  }

  void _simulateStatusChange() {
    if (!mounted || _allReports.isEmpty) return;

    final eligible = _allReports
        .where((r) => !_sseLockedIds.contains(r.id))
        .toList();
    if (eligible.isEmpty) return;

    // Pick 10–20% of eligible batches each tick
    final minCount = (eligible.length * 0.10).ceil();
    final maxCount = (eligible.length * 0.20).ceil();
    final count = minCount + _random.nextInt(maxCount - minCount + 1);

    // Shuffle eligible list so we pick distinct batches
    eligible.shuffle(_random);

    final List<BatchReport> changedThisTick = [];
    for (int i = 0; i < count && i < eligible.length; i++) {
      final batch = eligible[i];
      final newStatus = _weightedRandomStatus();
      _simulatedStatuses[batch.id] = newStatus;
      changedThisTick.add(batch.copyWith(status: newStatus));
    }

    _triggerAlertsIfNeeded(changedThisTick);

    setState(() {});
  }

  /// Builds the display list by overlaying simulated statuses on real data.
  /// Real data (_allReports) is never mutated.
  List<BatchReport> get _displayReports {
    if (_simulatedStatuses.isEmpty) return _allReports;
    return _allReports.map((r) {
      final simStatus = _simulatedStatuses[r.id];
      if (simStatus != null) return r.copyWith(status: simStatus);
      return r;
    }).toList();
  }

  @override
  void dispose() {
    _stopTimer();
    _stopSimulation();
    autoRefreshNotifier.removeListener(_onAutoRefreshChanged);
    refreshIntervalNotifier.removeListener(_onAutoRefreshChanged);
    apiEndpointNotifier.removeListener(_loadData);
    apiEndpointNotifier.removeListener(_startSse);
    _stopSse();
    super.dispose();
  }

  Future<void> _handleSignOut() async {
    await FirebaseAuth.instance.signOut();
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil('/login', (_) => false);
  }

  Future<void> _loadData() async {
    // If SSE is already connected and streaming, skip HTTP fetch —
    // SSE provides both initial snapshot and live updates.
    if (_sseConnected && _allReports.isNotEmpty) {
      debugPrint('[HTTP] Skipped — SSE is already live with ${_allReports.length} reports');
      return;
    }
    debugPrint('[HTTP] Fetching initial reports...');
    setState(() => _loading = true);
    try {
      final reports = await ApiService.fetchReports();
      setState(() {
        // Merge rather than replace so we don't clobber SSE data that
        // may have arrived between the HTTP request start and finish.
        if (_sseConnected) {
          _allReports = _mergeReports(_allReports, reports);
        } else {
          _allReports = reports;
        }
        _loading = false;
      });
      debugPrint('[HTTP] Loaded ${reports.length} reports');
      if (notificationsEnabledNotifier.value) {
        final criticals = reports
            .where((r) => r.status == BatchStatus.critical)
            .toList();
        if (criticals.isNotEmpty) {
          await _showNotification(
            'Critical Alert',
            '${criticals.length} batch(es) need immediate attention',
          );
        }
      }
    } catch (_) {
      setState(() {
        if (_allReports.isEmpty) {
          _allReports = dummyReports;
        }
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final display = _displayReports;
    final screens = [
      DashboardScreen(
        reports: display,
        loading: _loading,
        user: widget.user,
        onSignOut: _handleSignOut,
      ),
      ReportsScreen(
        reports: display,
        loading: _loading,
        onRefresh: _loadData,
        user: widget.user,
        onSignOut: _handleSignOut,
      ),
      SettingsScreen(user: widget.user, reports: display, onSignOut: _handleSignOut),
      HelpScreen(user: widget.user, reports: display, onSignOut: _handleSignOut),
    ];

    return Scaffold(
      body: Column(
        children: [
          Container(
            width: double.infinity,
            color: _sseConnected ? const Color(0xFFE6F5EA) : const Color(0xFFFEE9EA),
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: _sseConnected ? const Color(0xFF0F9D58) : const Color(0xFFC10007),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _sseConnected ? 'Live' : 'Disconnected',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: _sseConnected ? const Color(0xFF0F9D58) : const Color(0xFFC10007),
                      ),
                    ),
                  ],
                ),
                Text(
                  _sseConnected ? 'Receiving updates' : 'Reconnecting...',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: IndexedStack(index: _selectedIndex, children: screens)),
        ],
      ),
      bottomNavigationBar: AppBottomNav(
        selectedIndex: _selectedIndex,
        onTap: (i) => setState(() => _selectedIndex = i),
      ),
    );
  }
}

class AppBottomNav extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onTap;

  const AppBottomNav({
    super.key,
    required this.selectedIndex,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(
          top: BorderSide(
            color: Theme.of(context).brightness == Brightness.dark
                ? const Color(0xFF374151)
                : Theme.of(context).colorScheme.outlineVariant,
            width: 0.65,
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              NavItem(
                icon: Icons.dashboard_outlined,
                activeIcon: Icons.dashboard,
                label: 'Dashboard',
                isActive: selectedIndex == 0,
                onTap: () => onTap(0),
              ),
              NavItem(
                icon: Icons.bar_chart_outlined,
                activeIcon: Icons.bar_chart,
                label: 'Reports',
                isActive: selectedIndex == 1,
                onTap: () => onTap(1),
              ),
              NavItem(
                icon: Icons.settings_outlined,
                activeIcon: Icons.settings,
                label: 'Settings',
                isActive: selectedIndex == 2,
                onTap: () => onTap(2),
              ),
              NavItem(
                icon: Icons.help_outline,
                activeIcon: Icons.help,
                label: 'Help',
                isActive: selectedIndex == 3,
                onTap: () => onTap(3),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class NavItem extends StatelessWidget {
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool isActive;
  final VoidCallback onTap;

  const NavItem({
    super.key,
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = isActive
        ? const Color(0xFF155DFC)
        : Theme.of(context).colorScheme.onSurfaceVariant;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: isActive
            ? BoxDecoration(
                color: const Color(0xFF155DFC).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              )
            : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(isActive ? activeIcon : icon, size: 24, color: color),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: color,
                fontWeight: isActive ? FontWeight.w500 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
