import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  Object? initError;
  AudioHandler? audioHandler;

  try {
    audioHandler = await AudioService.init(
      builder: () => GolhaAudioHandler(),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.example.golha_music_app.channel.audio',
        androidNotificationChannelName: 'Golha Audio Playback',
        androidNotificationOngoing: false,
        androidStopForegroundOnPause: true,
      ),
    );
  } catch (e) {
    initError = e;
  }

  runApp(
    GolhaSafeAudioTestApp(
      audioHandler: audioHandler,
      initError: initError,
    ),
  );
}

class GolhaAudioHandler extends BaseAudioHandler {
  GolhaAudioHandler();
}

class GolhaSafeAudioTestApp extends StatelessWidget {
  final AudioHandler? audioHandler;
  final Object? initError;

  const GolhaSafeAudioTestApp({
    super.key,
    this.audioHandler,
    this.initError,
  });

  @override
  Widget build(BuildContext context) {
    final bool hasError = initError != null || audioHandler == null;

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
                      hasError ? Icons.warning_amber_rounded : Icons.music_note,
                      color: const Color(0xFFE5B84B),
                      size: 64,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      hasError
                          ? 'خطا در راه‌اندازی AudioService'
                          : 'سرویس صدا بدون کرش بالا آمد',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    if (initError != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        '$initError',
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
