import 'dart:math';
import 'dart:typed_data';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

late AudioHandler _audioHandler;
final GlobalKey<ScaffoldMessengerState> _messengerKey = GlobalKey<ScaffoldMessengerState>();

void _showMessage(String text) {
  _messengerKey.currentState?.showSnackBar(
    SnackBar(content: Text(text, textDirection: TextDirection.rtl)),
  );
}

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

class _MemoryAudioSource extends StreamAudioSource {
  final Uint8List _bytes;
  _MemoryAudioSource(this._bytes);

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final s = start ?? 0;
    final e = end ?? _bytes.length;
    return StreamAudioResponse(
      sourceLength: _bytes.length,
      contentLength: e - s,
      offset: s,
      stream: Stream.value(_bytes.sublist(s, e)),
      contentType: 'audio/wav',
    );
  }
}

Uint8List _buildToneWavBytes({int seconds = 2, double freq = 440.0}) {
  const sampleRate = 22050;
  final numSamples = sampleRate * seconds;
  final dataSize = numSamples * 2;
  final buffer = ByteData(44 + dataSize);

  void writeString(int offset, String value) {
    for (var i = 0; i < value.length; i++) {
      buffer.setUint8(offset + i, value.codeUnitAt(i));
    }
  }

  writeString(0, 'RIFF');
  buffer.setUint32(4, 36 + dataSize, Endian.little);
  writeString(8, 'WAVE');
  writeString(12, 'fmt ');
  buffer.setUint32(16, 16, Endian.little);
  buffer.setUint16(20, 1, Endian.little); // PCM
  buffer.setUint16(22, 1, Endian.little); // Mono
  buffer.setUint32(24, sampleRate, Endian.little);
  buffer.setUint32(28, sampleRate * 2, Endian.little);
  buffer.setUint16(32, 2, Endian.little);
  buffer.setUint16(34, 16, Endian.little);
  writeString(36, 'data');
  buffer.setUint32(40, dataSize, Endian.little);

  for (var i = 0; i < numSamples; i++) {
    final t = i / sampleRate;
    final sample = (sin(2 * pi * freq * t) * 14000).toInt().clamp(-32768, 32767);
    buffer.setInt16(44 + i * 2, sample, Endian.little);
  }
  return buffer.buffer.asUint8List();
}

class GolhaAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer _player = AudioPlayer();

  Future<void> playDemoTone(String title) async {
    try {
      mediaItem.add(MediaItem(id: 'demo_tone', title: title, album: 'گلها'));
      final wavBytes = _buildToneWavBytes(seconds: 2, freq: 440.0);
      await _player.setAudioSource(_MemoryAudioSource(wavBytes));
      await _player.play();
    } catch (e) {
      _showMessage('خطا در پخش دمو: $e');
    }
  }

  Future<void> playUrl(String url, String title) async {
    try {
      mediaItem.add(MediaItem(id: url, title: title, album: 'گلها'));
      await _player.setUrl(url);
      await _player.play();
    } catch (e) {
      _showMessage('خطا در پخش صوت: $e');
    }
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
      scaffoldMessengerKey: _messengerKey,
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
                title: const Text('دموی داخلی گلها', style: TextStyle(color: Colors.white)),
                subtitle: const Text('پخش تن صوتی داخلی بدون نیاز به فایل', style: TextStyle(color: Colors.white70, fontSize: 12)),
                trailing: const Icon(Icons.play_arrow, color: Color(0xFFE5B84B)),
                onTap: () => (_audioHandler as GolhaAudioHandler).playDemoTone('دموی داخلی گلها'),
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
