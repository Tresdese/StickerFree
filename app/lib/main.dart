import 'package:flutter/material.dart';

import 'bridge.dart';
import 'models.dart';
import 'screens/packs_screen.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const StickerFreeApp());
}

class StickerFreeApp extends StatelessWidget {
  const StickerFreeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'StickerFree',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: buildDarkTheme(),
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF6D28D9),
        useMaterial3: true,
      ),
      home: const _BootScreen(),
    );
  }
}

class _BootScreen extends StatefulWidget {
  const _BootScreen();

  @override
  State<_BootScreen> createState() => _BootScreenState();
}

class _BootScreenState extends State<_BootScreen> {
  late final Future<(List<PackData>, String?)> _boot;

  @override
  void initState() {
    super.initState();
    _boot = _start();
  }

  Future<(List<PackData>, String?)> _start() async {
    final dir = await PlatformBridge.getDataDir();
    return RustBridge.init(dir);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<(List<PackData>, String?)>(
      future: _boot,
      builder: (context, snap) {
        if (snap.hasError) {
          return Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'No se pudo iniciar StickerFree:\n${snap.error}',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          );
        }
        if (!snap.hasData) {
          return const Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppLogo(size: 84, withBadge: true),
                  SizedBox(height: 20),
                  CircularProgressIndicator(),
                ],
              ),
            ),
          );
        }
        final (packs, warning) = snap.data!;
        return PacksScreen(initialPacks: packs, initialWarning: warning);
      },
    );
  }
}
