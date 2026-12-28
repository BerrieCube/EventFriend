import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'background.dart';
import 'screens/common.dart' show tabBack;
import 'screens/dashboard.dart';
import 'screens/hours.dart';
import 'screens/job_detail.dart';
import 'screens/jobs.dart';
import 'screens/notes.dart';
import 'screens/quick.dart';
import 'screens/tools.dart';
import 'screens/login_gate.dart';
import 'screens/search.dart';
import 'screens/web_extras.dart';
import 'updates.dart';
import 'store.dart';
import 'device.dart';
import 'sync.dart';
import 'travel.dart';
import 'theme.dart';

Future<void> main() async {
  readWebStart();
  WidgetsFlutterBinding.ensureInitialized();
  applySystemBars();
  await takeOverData();
  await store.init();
  await sync.init();
  await applyStartChoice(webChoice);
  unawaited(device.init());
  runApp(const EventFriendApp());
  // Op de achtergrond: gegevens synchroniseren en agenda's verversen.
  startAutoSync();
  sync.auto(starting: true).whenComplete(() async {
    await store.cleanupExpiredDocs();
    await store.cleanupTrash();
    await store.syncAll();
    await refreshTravel();
  });
}

class EventFriendApp extends StatelessWidget {
  const EventFriendApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'EventFriend',
      debugShowCheckedModeBanner: false,
      locale: const Locale('nl'),
      supportedLocales: supportedLocales,
      localizationsDelegates: localizationsDelegates,
      theme: appTheme(),
      scrollBehavior: const AppScrollBehavior(),
      builder: withSystemBars,
      // Het adres regelen we zelf (zie web_extras.dart).
      onGenerateInitialRoutes: (_) => [
        MaterialPageRoute(
            settings: const RouteSettings(name: '/'),
            builder: (_) => const LoginGate(child: HomeShell()))
      ],
      onGenerateRoute: (_) => MaterialPageRoute(
          builder: (_) => const LoginGate(child: HomeShell())),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with QuickNotes {
  String? _tabId;

  /// (id, label, icoon) van alle tabs.
  static const _meta = <String, (String, IconData)>{
    'today': ('Vandaag', Icons.home_outlined),
    'jobs': ('Klussen', Icons.calendar_month_outlined),
    'hours': ('Uren', Icons.schedule),
    'notes': ('Notities', Icons.sticky_note_2_outlined),
    'tools': ('Tools', Icons.handyman_outlined),
  };

  @override
  void initState() {
    super.initState();
    device.openRequest.addListener(_open);
    store.addListener(_onStore);
    jobRequestActive = true;
    jobRequest.addListener(_showJob);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _openStart();
      _open();
      _askPermission();
    });
  }

  @override
  void dispose() {
    device.openRequest.removeListener(_open);
    store.removeListener(_onStore);
    jobRequestActive = false;
    jobRequest.removeListener(_showJob);
    super.dispose();
  }

  /// Tabs kunnen in de instellingen aan/uit worden gezet.
  void _onStore() {
    if (mounted) setState(() {});
  }

  /// Adres per tabblad op de website.
  static const _paths = {
    'today': '/vandaag',
    'jobs': '/klussen',
    'hours': '/uren',
    'notes': '/notities',
    'tools': '/tools',
  };

  void _select(String id) {
    setState(() => _tabId = id);
    setWebPath(_paths[id]!);
  }

  /// Website geopend of ververst op een bepaald adres.
  void _openStart() {
    final p = webStart;
    webStart = const [];
    if (p.isEmpty || !mounted) return;
    final tab = _paths.entries
        .where((e) => e.value == '/${p.first}')
        .map((e) => e.key)
        .firstOrNull;
    if (tab != null && store.enabledTabs.contains(tab)) _select(tab);
    if (p.length < 2) return;
    if (p.first == 'klus' && store.job(p[1]) != null) {
      if (store.enabledTabs.contains('jobs')) _select('jobs');
      openJob(context, p[1]);
    }
    if (p.first == 'notitie') {
      final n = store.notes.where((n) => n.id == p[1]).firstOrNull;
      if (n == null) return;
      if (store.enabledTabs.contains('notes')) _select('notes');
      editNote(context, note: n, job: store.job(n.jobKey));
    }
  }

  /// Groot scherm: naar het tabblad Klussen, daar opent de klus naast de lijst.
  void _showJob() {
    if (jobRequest.value == null || !mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    if (store.enabledTabs.contains('jobs')) {
      setState(() => _tabId = 'jobs');
    } else {
      final k = jobRequest.value!;
      jobRequest.value = null;
      Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => JobDetailScreen(jobKey: k)));
    }
  }

  /// Eén keer om toestemming vragen, zodra er een agenda is waarvan de
  /// wijzigingen de moeite waard zijn.
  Future<void> _askPermission() async {
    if (!device.supported ||
        !store.notifyChanges ||
        store.askedPermission ||
        store.calendars.isEmpty) {
      return;
    }
    await store.setAskedPermission();
    await device.requestPermission();
  }

  /// Aangetikte melding: open de notitie of klus.
  void _open() {
    final p = device.openRequest.value;
    if (p == null || !mounted) return;
    device.openRequest.value = null;
    Navigator.of(context).popUntil((r) => r.isFirst);
    if (p.startsWith('note:')) {
      final id = p.substring(5);
      final n = store.notes.where((n) => n.id == id).firstOrNull;
      if (n == null) return;
      if (store.enabledTabs.contains('notes')) setState(() => _tabId = 'notes');
      editNote(context, note: n, job: store.job(n.jobKey));
    } else if (p.startsWith('job:')) {
      openJob(context, p.substring(4));
    } else if (p == 'update') {
      final u = availableUpdate;
      if (u != null) launchUrl(u.page, mode: LaunchMode.externalApplication);
    } else if (p == 'changes') {
      // Vervallen klus: staat bovenaan Vandaag.
      if (store.enabledTabs.contains('today')) {
        setState(() => _tabId = 'today');
      }
    }
  }

  final _pages = <String, Widget>{};

  Widget _page(String id) => switch (id) {
        'today' => const DashboardScreen(),
        'jobs' => const JobsScreen(),
        'hours' => const HoursScreen(),
        'notes' => const NotesScreen(),
        _ => const ToolsScreen(),
      };

  /// Terug: eerst wat er in het tabblad open staat, dan naar het eerste
  /// tabblad, en pas dan de app uit.
  void _back(String id, List<String> tabs) {
    if (tabBack[id]?.call() == true) return;
    if (id != tabs.first) _select(tabs.first);
  }

  @override
  Widget build(BuildContext context) {
    final tabs = store.enabledTabs;
    final id = tabs.contains(_tabId) ? _tabId! : tabs.first;
    return PopScope(
      canPop: id == tabs.first && id == 'today',
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        // Eerste tabblad zonder iets om te sluiten: de app uit.
        if (id == tabs.first && tabBack[id]?.call() != true) {
          SystemNavigator.pop();
          return;
        }
        _back(id, tabs);
      },
      child: PlainShortcuts(
        keys: {
          LogicalKeyboardKey.slash: () => openSearch(context),
          // In Notities regelt dat scherm N en / zelf.
          LogicalKeyboardKey.keyN: () => editNote(context),
        },
        enabled: id != 'notes',
        child: _shell(context),
      ),
    );
  }

  Widget _shell(BuildContext context) {
    final tabs = store.enabledTabs;
    final id = tabs.contains(_tabId) ? _tabId! : tabs.first;
    final index = tabs.indexOf(id);
    // Alle tabbladen blijven bewaard (IndexedStack), maar alleen het
    // zichtbare tabblad krijgt het toetsenbord (viewInsets) door en mag
    // animeren. Anders rekent Flutter bij elk beeld van de toetsenbord-
    // animatie álle tabbladen opnieuw door, ook als de notitie-editor
    // erbovenop ligt: dat gaf het haperen in EventFriend.
    final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    final full = MediaQuery.of(context);
    final keyboardOpen = isCurrent && full.viewInsets.bottom > 0;
    final wideLayout = full.size.width >= 800;
    // Staat de tabbalk onderaan in beeld, dan neemt die de ruimte van de
    // Android-navigatiebalk al voor zijn rekening: het tabblad zelf hoeft
    // daar dan geen extra afstand voor te houden.
    final navShown = !wideLayout && tabs.length >= 2 && !keyboardOpen;
    final mq = navShown
        ? full.removePadding(removeBottom: true).removeViewPadding(removeBottom: true)
        : full;
    final calm = mq.removeViewInsets(removeBottom: true);
    final pages = [
      for (var i = 0; i < tabs.length; i++)
        TickerMode(
          key: ValueKey(tabs[i]),
          enabled: i == index && isCurrent,
          child: MediaQuery(
            data: i == index && isCurrent ? mq : calm,
            // Zelfde widget-object hergebruiken: dan bouwt Flutter het
            // tabblad niet opnieuw op als alleen het toetsenbord beweegt.
            child: _pages[tabs[i]] ??= _page(tabs[i]),
          ),
        ),
    ];
    final body = IndexedStack(index: index, children: pages);
    void select(int i) => _select(tabs[i]);

    final wide = MediaQuery.sizeOf(context).width >= 800;
    if (wide) {
      // Laptop/tablet: navigatie aan de zijkant.
      final extended = MediaQuery.sizeOf(context).width >= 1100;
      return Scaffold(
        // Het tabblad zelf houdt rekening met het toetsenbord.
        resizeToAvoidBottomInset: false,
        body: Row(children: [
          NavigationRail(
            selectedIndex: index,
            extended: extended,
            backgroundColor: const Color(0xFF141518),
            indicatorColor: amber.withValues(alpha: 0.18),
            selectedIconTheme: const IconThemeData(color: amber),
            selectedLabelTextStyle: const TextStyle(color: amber),
            unselectedLabelTextStyle: const TextStyle(color: Color(0xFF8A8984)),
            unselectedIconTheme: const IconThemeData(color: Color(0xFF8A8984)),
            labelType: extended
                ? NavigationRailLabelType.none
                : NavigationRailLabelType.all,
            leading: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: extended
                  ? const Text('EventFriend',
                      style: TextStyle(
                          color: amber,
                          fontSize: 18,
                          fontWeight: FontWeight.w600))
                  : const Icon(Icons.bolt, color: amber),
            ),
            onDestinationSelected: select,
            destinations: [
              for (final t in tabs)
                NavigationRailDestination(
                    icon: Icon(_meta[t]!.$2), label: Text(_meta[t]!.$1)),
            ],
          ),
          const VerticalDivider(width: 1, color: Color(0xFF232428)),
          Expanded(child: body),
        ]),
      );
    }
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: body,
      // Tijdens typen de tabbalk verbergen (zoals veel apps): het tabblad
      // loopt dan tot onderaan en het toetsenbord past er precies onder.
      bottomNavigationBar: !navShown
          ? null
          : NavigationBar(
              selectedIndex: index,
              onDestinationSelected: select,
              destinations: [
                for (final t in tabs)
                  NavigationDestination(
                      icon: Icon(_meta[t]!.$2), label: _meta[t]!.$1),
              ],
            ),
    );
  }
}
