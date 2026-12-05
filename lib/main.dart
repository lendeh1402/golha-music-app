import 'dart:async';
import 'package:flutter/material.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  Object? startupError;
  StackTrace? startupStack;

  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
  };

  runZonedGuarded(() {
    runApp(
      GolhaDebugApp(
        error: startupError,
        stackTrace: startupStack,
      ),
    );
  }, (error, stack) {
    startupError = error;
    startupStack = stack;
  });
}

class GolhaDebugApp extends StatelessWidget {
  final Object? error;
  final StackTrace? stackTrace;

  const GolhaDebugApp({super.key, this.error, this.stackTrace});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: const Color(0xFF063B3A),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Center(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      error == null ? Icons.check_circle : Icons.error_outline,
                      color: const Color(0xFFE5B84B),
                      size: 60,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      error == null
                          ? 'برنامه Golha بدون کرش بالا آمد'
                          : 'خطا در زمان اجرا رخ داد',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        '$error',
                        style: const TextStyle(
                          color: Colors.amberAccent,
                          fontSize: 13,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
