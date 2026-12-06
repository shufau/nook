import 'dart:io';
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalMaterialLocalizations;
import 'package:material_ui/material_ui.dart';
import 'models/collection_item.dart';
import 'screens/home_shell.dart';
import 'services/nook_database.dart';
import 'services/feature_extractor.dart';
import 'services/settings_service.dart';
import 'services/vector_cache.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SettingsService.instance.load();

  // 啟動時自動永久清除移入垃圾桶超過 30 天的項目
  await NookDatabase.instance.purgeExpiredTrash();

  final rawItems = await NookDatabase.instance.getAllItems();
  final upgradedItems = <CollectionItem>[];

  for (final item in rawItems) {
    if (item.embedding.length != FeatureExtractorService.vectorDimension &&
        item.imagePath.isNotEmpty &&
        File(item.imagePath).existsSync()) {
      final newVec =
          await FeatureExtractorService.extractFromFile(item.imagePath);
      final updated = item.copyWith(embedding: newVec);
      await NookDatabase.instance.updateItem(updated);
      upgradedItems.add(updated);
    } else {
      upgradedItems.add(item);
    }
  }

  NookVectorCache.instance.rebuildCache(upgradedItems);

  runApp(const NookApp());
}

class NookApp extends StatelessWidget {
  const NookApp({super.key});

  @override
  Widget build(BuildContext context) {
    const seedColor = Color(0xFF4F9CF9);

    final lightTheme = ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: const Color(0xFFF4F6FA),
      colorScheme: ColorScheme.fromSeed(
        seedColor: seedColor,
        brightness: Brightness.light,
        surface: Colors.white,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFFF4F6FA),
        foregroundColor: Color(0xFF111827),
        elevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
    );

    final darkTheme = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: const Color(0xFF0D1016),
      colorScheme: ColorScheme.fromSeed(
        seedColor: seedColor,
        brightness: Brightness.dark,
        surface: const Color(0xFF131720),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFF0D1016),
        elevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: const Color(0xFF161B24),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
    );

    return ListenableBuilder(
      listenable: SettingsService.instance,
      builder: (context, _) {
        return MaterialApp(
          title: 'NOOK',
          debugShowCheckedModeBanner: false,
          locale: const Locale('zh', 'TW'),
          supportedLocales: const [
            Locale('zh', 'TW'),
            Locale('zh'),
            Locale('en'),
          ],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          themeMode: SettingsService.instance.themeMode,
          theme: lightTheme,
          darkTheme: darkTheme,
          home: const HomeShell(),
        );
      },
    );
  }
}