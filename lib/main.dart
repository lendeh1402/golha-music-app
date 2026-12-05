import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

late AudioHandler _audioHandler;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _audioHandler = await AudioService.init(
    builder: () => GolhaAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.example.golha_music_app.channel.audio',
      androidNotificationChannelName: 'پخش صوتی گلها',
    ),
  );
  runApp(const GolhaApp());
}

class GolhaAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer _player = AudioPlayer();

  Future<void> playAsset(String assetPath, String title) async {
    mediaItem.add(MediaItem(id: assetPath, title: title, album: 'گلها'));
    await _player.setAsset(assetPath);
    await _player.play();
  }

  Future<void> playUrl(String url, String title) async {
    mediaItem.add(MediaItem(id: url, title: title, album: 'گلها'));
    await _player.setUrl(url);
    await _player.play();
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() => _player.stop();
}

class GolhaApp extends StatelessWidget {
  const GolhaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: const Color(0xFF063B3A),
          appBar: AppBar(
            backgroundColor: const Color(0xFF042928),
            title: const Text(
              'برنامه موسیقی گلها',
              style: TextStyle(color: Color(0xFFE5B84B)),
            ),
            centerTitle: true,
          ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: const Color(0xFF0A4F4E),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFE5B84B), width: 1.2),
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.asset(
                        'assets/app_icon.png',
                        width: 64,
                        height: 64,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(width: 14),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'گلها — Golha',
                            style: TextStyle(
                              color: Color(0xFFE5B84B),
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'موسیقی سنتی ایرانی و برنامه‌های گل‌ها',
                            style: TextStyle(color: Colors.white70, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              ListTile(
                tileColor: const Color(0xFF0A4F4E),
                leading: const Icon(Icons.audiotrack, color: Color(0xFFE5B84B)),
                title: const Text('دموی داخلی گلها (آفلاین)', style: TextStyle(color: Colors.white)),
                subtitle: const Text('golha_demo.wav', style: TextStyle(color: Colors.white70, fontSize: 12)),
                trailing: const Icon(Icons.play_arrow, color: Color(0xFFE5B84B)),
                onTap: () => (_audioHandler as GolhaAudioHandler).playAsset(
                  'assets/audio/golha_demo.wav',
                  'دموی داخلی گلها',
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                tileColor: const Color(0xFF0A4F4E),
                leading: const Icon(Icons.music_note, color: Color(0xFFE5B84B)),
                title: const Text('نمونه اول پخش صوتی', style: TextStyle(color: Colors.white)),
                trailing: const Icon(Icons.play_arrow, color: Color(0xFFE5B84B)),
                onTap: () => (_audioHandler as GolhaAudioHandler).playUrl(
                  'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-1.mp3',
                  'نمونه اول پخش صوتی',
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                tileColor: const Color(0xFF0A4F4E),
                leading: const Icon(Icons.music_note, color: Color(0xFFE5B84B)),
                title: const Text('نمونه دوم پخش صوتی', style: TextStyle(color: Colors.white)),
                trailing: const Icon(Icons.play_arrow, color: Color(0xFFE5B84B)),
                onTap: () => (_audioHandler as GolhaAudioHandler).playUrl(
                  'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-2.mp3',
                  'نمونه دوم پخش صوتی',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
