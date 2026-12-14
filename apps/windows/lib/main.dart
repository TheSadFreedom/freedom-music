import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

import 'data/app_paths.dart';
import 'data/database.dart';
import 'navigation/app_navigator.dart';
import 'screens/shell.dart';
import 'services/action_log.dart';
import 'services/audio_handler.dart';
import 'services/desktop_shell.dart';
import 'services/library_service.dart';
import 'services/mod_service.dart';
import 'services/player_service.dart';
import 'services/settings_service.dart';
import 'src/rust/frb_generated.dart';
import 'sync/sync_service.dart';
import 'theme/app_theme.dart';
import 'utils/ensure_temp.dart';
import 'widgets/app_player_layer.dart';
import 'widgets/startup_splash.dart';

bool get _isDesktop =>
    Platform.isWindows || Platform.isLinux || Platform.isMacOS;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // До MediaKit: иначе debug NativeReferenceHolder может зависнуть навсегда.
  final earlyPaths = await AppPaths.resolve();
  ensureWritableTemp(p.join(earlyPaths.dataDir, 'tmp'));
  await ActionLog.init(earlyPaths);
  await RustLib.init();
  MediaKit.ensureInitialized();

  // Keep decoded covers bounded (full-res Image.file can otherwise balloon RAM).
  final images = PaintingBinding.instance.imageCache;
  images.maximumSize = 200;
  images.maximumSizeBytes = 64 << 20; // 64 MB

  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Color(0xFF0A0A0A),
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  if (_isDesktop) {
    await windowManager.ensureInitialized();
    // Dark HWND so we never flash a white empty frame before Flutter paints.
    const options = WindowOptions(
      size: Size(1280, 720),
      minimumSize: Size(880, 560),
      center: true,
      backgroundColor: Color(0xFF0A0A0A),
      skipTaskbar: false,
      title: 'Freedom Music',
      titleBarStyle: TitleBarStyle.hidden,
      windowButtonVisibility: false,
    );
    // Prepare window but do NOT show yet — show after first Flutter frame.
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.setTitle('Freedom Music');
      await windowManager.setMaximumSize(const Size(100000, 100000));
      await windowManager.setMinimumSize(const Size(880, 560));
    });
  }

  runApp(const _BootApp());

  if (_isDesktop) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await windowManager.show();
      await windowManager.focus();
    });
  }
}

class _BootApp extends StatefulWidget {
  const _BootApp();

  @override
  State<_BootApp> createState() => _BootAppState();
}

class _Ready {
  const _Ready({
    required this.settings,
    required this.library,
    required this.player,
    required this.sync,
    required this.mods,
    this.desktopShell,
  });

  final SettingsService settings;
  final LibraryService library;
  final PlayerService player;
  final SyncService sync;
  final ModService mods;
  final DesktopShell? desktopShell;
}

class _BootAppState extends State<_BootApp> {
  _Ready? _ready;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    // Let the splash paint before SQLite, the scanner and Media Foundation.
    await Future<void>.delayed(Duration.zero);
    try {
      final settings = await SettingsService.create();
      final paths = await AppPaths.resolve();
      final db = await AppDatabase.open(paths);
      final sync = SyncService(
        db: db,
        settings: settings,
        authStorageDir: paths.dataDir,
      );
      final library = LibraryService(
        paths: paths,
        db: db,
        settings: settings,
        sync: sync,
      );
      library.attachSync(sync);
      sync.attachLibrary(library);
      final player = PlayerService(library, settings);
      library.unlockAudioForWrite = player.whileAudioUnlocked;
      await library.init();
      // Queue only — enough for Home; SMTC / tray / Drive continue in background.
      await player.restoreSession();

      final mods = ModService(
        paths: paths,
        library: library,
        player: player,
      );
      await mods.init();

      DesktopShell? desktopShell;
      if (_isDesktop) {
        desktopShell = DesktopShell(player);
      }
      if (!mounted) return;
      setState(() {
        _ready = _Ready(
          settings: settings,
          library: library,
          player: player,
          sync: sync,
          mods: mods,
          desktopShell: desktopShell,
        );
      });

      // Heavy work after first UI frame (init used warm: false).
      unawaited(() async {
        await library.warmSecondary();
        if (settings.scanOnStartup) {
          await library.scanLibrary();
        }
      }());
      unawaited(initAudioHandler(player));
      if (desktopShell != null) {
        unawaited(desktopShell.init());
      }
      unawaited(() async {
        await sync.loadLastSyncFromDb();
        await sync.tryRestoreSession();
        if (!sync.isSignedIn) return;
        await sync.syncNow(interactive: false);
        if (sync.libraryNeedsReload) {
          sync.clearLibraryNeedsReload();
          await library.reload();
          library.bumpPlayStats();
        }
      }());
      if (settings.playOnStartup) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          unawaited(player.startOnLaunch());
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = _ready;
    if (ready == null) {
      return MaterialApp(
        title: 'Freedom Music',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          scaffoldBackgroundColor: AppTheme.ink,
        ),
        home: StartupSplash(error: _error),
      );
    }
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: ready.settings),
        ChangeNotifierProvider.value(value: ready.library),
        ChangeNotifierProvider.value(value: ready.player),
        ChangeNotifierProvider.value(value: ready.sync),
        ChangeNotifierProvider.value(value: ready.mods),
        if (ready.desktopShell != null)
          ChangeNotifierProvider.value(value: ready.desktopShell),
      ],
      child: const FreedomMusicApp(),
    );
  }
}

class FreedomMusicApp extends StatelessWidget {
  const FreedomMusicApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: appNavigatorKey,
      title: 'Freedom Music',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      scrollBehavior: const AppScrollBehavior(),
      builder: (context, child) {
        return TooltipVisibility(
          visible: false,
          child: AppPlayerLayer(child: child ?? const SizedBox.shrink()),
        );
      },
      home: const AppShell(),
    );
  }
}
