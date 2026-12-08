import 'package:flutter/material.dart';

import 'controller.dart';
import 'screens/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = JarvisController();
  await controller.init();
  runApp(JarvisApp(controller: controller));
}

const jarvisCyan = Color(0xFF00D4C0);

class JarvisApp extends StatelessWidget {
  final JarvisController controller;
  const JarvisApp({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Jarvis',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: jarvisCyan,
          brightness: Brightness.dark,
        ).copyWith(primary: jarvisCyan, secondary: const Color(0xFFFF6600)),
        scaffoldBackgroundColor: const Color(0xFF020C0C),
        appBarTheme: const AppBarTheme(backgroundColor: Color(0xFF031010)),
      ),
      home: HomeScreen(c: controller),
    );
  }
}
