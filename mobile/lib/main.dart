import 'package:flutter/material.dart';

import 'chat_screen.dart';

void main() {
  runApp(const LabadainApp());
}

class LabadainApp extends StatelessWidget {
  const LabadainApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Labadain LIX-R361',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF020617),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF020617),
          foregroundColor: Colors.white,
        ),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF20B8CD),
          surface: Color(0xFF020617),
        ),
        useMaterial3: true,
      ),
      home: const ChatScreen(),
    );
  }
}
