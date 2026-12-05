import 'dart:convert';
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
  buffer.setUint16(20, 1, Endian.little);
  buffer.setUint16(22, 1, Endian.little);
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

class GolhaTrack {
  final String id;
  final String title;
  final String description;
  final String? url;
  final bool isDemoTone;

  const GolhaTrack({
    required this.id,
    required this.title,
    required this.description,
    this.url,
    this.isDemoTone = false,
  });
}

// آدرس‌های زیر را با لینک مستقیم فایل‌های صوتی واقعی خود جایگزین کنید
const List<GolhaTrack> _golhaTracks = [
  GolhaTrack(
    id: 'golha_01',
    title: 'برنامه گل‌ها — شماره ۱',
    description: 'دستگاه شور • آواز و ساز سنتی (لینک واقعی را در url بگذارید)',
    url: 'https://example.com/golha/program-01.mp3',
  ),
  GolhaTrack(
    id: 'golha_02',
    title: 'برنامه گل‌ها — شماره ۲',
    description: 'آواز همایون • بداهه‌نوازی و شعر کلاسیک (لینک واقعی را در url بگذارید)',
    url: 'https://example.com/golha/program-02.mp3',
  ),
  GolhaTrack(
    id: 'golha_03',
    title: 'برنامه گل‌ها — شماره ۳',
    description: 'دستگاه ماهور • ارکستر و تکنوازی (لینک واقعی را در url بگذارید)',
    url: 'https://example.com/golha/program-03.mp3',
  ),
  GolhaTrack(
    id: 'demo_tone',
    title: 'تست داخلی پخش (بدون لینک)',
    description: 'تن آزمایشی داخلی برای بررسی پخش، مکث و توقف',
    isDemoTone: true,
  ),
];

class GolhaAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer _player = AudioPlayer();
  String? currentTrackId;

  GolhaAudioHandler() {
    _player.playbackEventStream.map(_transformEvent).pipe(playbackState);
  }

  PlaybackState _transformEvent(PlaybackEvent event) {
    final playing = _player.playing;
    return PlaybackState(
      controls: [
        if (playing) MediaControl.pause else MediaControl.play,
        MediaControl.stop,
      ],
      systemActions: const {
        MediaAction.seek,
      },
      androidCompactActionIndices: const [0, 1],
      processingState: const {
        ProcessingState.idle: AudioProcessingState.idle,
        ProcessingState.loading: AudioProcessingState.loading,
        ProcessingState.buffering: AudioProcessingState.buffering,
        ProcessingState.ready: AudioProcessingState.ready,
        ProcessingState.completed: AudioProcessingState.completed,
      }[_player.processingState]!,
      playing: playing,
      updatePosition: _player.position,
      bufferedPosition: _player.bufferedPosition,
      speed: _player.speed,
    );
  }

  Future<void> playTrack(GolhaTrack track) async {
    try {
      currentTrackId = track.id;
      mediaItem.add(
        MediaItem(
          id: track.id,
          title: track.title,
          artist: track.description,
          album: 'گلها',
        ),
      );

      if (track.isDemoTone) {
        final wavBytes = _buildToneWavBytes(seconds: 2, freq: 440.0);
        final base64Wav = base64Encode(wavBytes);
        final uri = Uri.parse('data:audio/wav;base64,$base64Wav');
        await _player.setAudioSource(AudioSource.uri(uri));
      } else {
        final audioUrl = track.url?.trim() ?? '';
        if (audioUrl.isEmpty || audioUrl.contains('example.com')) {
          _showMessage('لینک صوتی واقعی برای «${track.title}» هنوز وارد نشده است.');
          currentTrackId = null;
          return;
        }
        await _player.setUrl(audioUrl);
      }

      await _player.play();
    } catch (e) {
      _showMessage('خطا در پخش «${track.title}»: $e');
    }
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() async {
    await _player.stop();
    currentTrackId = null;
    await super.stop();
  }
}

class GolhaApp extends StatelessWidget {
  const GolhaApp({super.key});

  Widget _buildTrackCard(GolhaTrack track) {
    final handler = _audioHandler as GolhaAudioHandler;
    return StreamBuilder<PlaybackState>(
      stream: handler.playbackState,
      builder: (context, snapshot) {
        final state = snapshot.data;
        final isPlaying = state?.playing ?? false;
        final isCurrentTrack = handler.currentTrackId == track.id;
        final showPause = isCurrentTrack && isPlaying;
        final showStop =
            isCurrentTrack && (isPlaying || state?.processingState == AudioProcessingState.ready);

        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: const Color(0xFF0A4F4E),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isCurrentTrack ? const Color(0xFFE5B84B) : Colors.transparent,
              width: 1.2,
            ),
          ),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            leading: Icon(
              track.isDemoTone ? Icons.audiotrack : Icons.music_note,
              color: const Color(0xFFE5B84B),
            ),
            title: Text(
              track.title,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                track.description,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: Icon(
                    showPause ? Icons.pause : Icons.play_arrow,
                    color: const Color(0xFFE5B84B),
                  ),
                  onPressed: () {
                    if (showPause) {
                      handler.pause();
                    } else if (isCurrentTrack &&
                        state?.processingState == AudioProcessingState.ready) {
                      handler.play();
                    } else {
                      handler.playTrack(track);
                    }
                  },
                ),
                if (showStop)
                  IconButton(
                    icon: const Icon(Icons.stop, color: Color(0xFFE5B84B)),
                    onPressed: () => handler.stop(),
                  ),
              ],
            ),
            onTap: () {
              if (showPause) {
                handler.pause();
              } else if (isCurrentTrack &&
                  state?.processingState == AudioProcessingState.ready) {
                handler.play();
              } else {
                handler.playTrack(track);
              }
            },
          ),
        );
      },
    );
  }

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
              ..._golhaTracks.map(_buildTrackCard),
            ],
          ),
        ),
      ),
    );
  }
}
