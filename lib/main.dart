import 'dart:async';
import 'package:flutter/material.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
  };

  runZonedGuarded(() async {
    // در صورت نیاز، مقداردهی اولیه سرویس‌ها را اینجا با try/catch قرار دهید
    runApp(const CrashGuardApp());
  }, (error, stackTrace) {
    debugPrint('Async error: $error');
    debugPrint('$stackTrace');
  });
}

class CrashGuardApp extends StatelessWidget {
  const CrashGuardApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: const Color(0xFF063B3A),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: const [
                Icon(Icons.check_circle_outline, color: Color(0xFFE5B84B), size: 64),
                SizedBox(height: 16),
                Text(
                  'گلها | Golha',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                SizedBox(height: 8),
                Text(
                  'هسته اولیه برنامه با موفقیت بالا آمد.',
                  style: TextStyle(color: Colors.white70, fontSize: 15),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
