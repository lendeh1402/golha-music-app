import 'dart:async';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

late AudioHandler _audioHandler;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  String? initError;
  try {
    _audioHandler = await AudioService.init(
      builder: () => GolhaAudioHandler(),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.example.golha_music_app.channel.audio',
        androidNotificationChannelName: 'پخش صوتی گلها',
        androidNotificationOngoing: false,
        androidStopForegroundOnPause: true,
      ),
    );
  } catch (e) {
    initError = e.toString();
  }

  runApp(GolhaApp(initError: initError));
}

class GolhaAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer _player = AudioPlayer();

  GolhaAudioHandler() {
    _player.playbackEventStream.map(_transformEvent).pipe(playbackState);
  }

  Future<void> playFromUrl(String url, String title, String artist) async {
    mediaItem.add(
      MediaItem(
        id: url,
        album: 'برنامه گلها',
        title: title,
        artist: artist,
      ),
    );
    await _player.setUrl(url);
    await _player.play();
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  PlaybackState _transformEvent(PlaybackEvent event) {
    return PlaybackState(
      controls: [
        if (_player.playing) MediaControl.pause else MediaControl.play,
        MediaControl.stop,
      ],
      systemActions: const {
        MediaAction.seek,
      },
      processingState: const {
        ProcessingState.idle: AudioProcessingState.idle,
        ProcessingState.loading: AudioProcessingState.loading,
        ProcessingState.buffering: AudioProcessingState.buffering,
        ProcessingState.ready: AudioProcessingState.ready,
        ProcessingState.completed: AudioProcessingState.completed,
      }[_player.processingState]!,
      playing: _player.playing,
      updatePosition: _player.position,
      bufferedPosition: _player.bufferedPosition,
      speed: _player.speed,
    );
  }
}

class GolhaApp extends StatelessWidget {
  final String? initError;
  const GolhaApp({super.key, this.initError});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'گلها',
      theme: ThemeData(
        scaffoldBackgroundColor: const Color(0xFF063B3A),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFE5B84B),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: GolhaHomePage(initError: initError),
      ),
    );
  }
}

class GolhaHomePage extends StatefulWidget {
  final String? initError;
  const GolhaHomePage({super.key, this.initError});

  @override
  State<GolhaHomePage> createState() => _GolhaHomePageState();
}

class _GolhaHomePageState extends State<GolhaHomePage> {
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _titleController = TextEditingController();
  String _currentTitle = 'آثاری انتخاب نشده است';
  String? _playError;
  bool _isLoading = false;

  final List> _sampleTracks = [
    {
      'title': 'گلهای رنگارنگ - نمونه پخش آنلاین',
      'artist': 'ارکستر گلها',
      'url': 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-1.mp3',
    },
    {
      'title': 'تکنوازی سنتور و ویولن - نمونه دوم',
      'artist': 'برنامه گلها',
      'url': 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-2.mp3',
    },
  ];

  Future<void> _startPlayback(String url, String title, String artist) async {
    if (widget.initError != null) return;
    setState(() {
      _isLoading = true;
      _playError = null;
      _currentTitle = title;
    });

    try {
      final handler = _audioHandler as GolhaAudioHandler;
      await handler.playFromUrl(url, title, artist);
    } catch (e) {
      setState(() {
        _playError = 'خطا در پخش فایل صوتی: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _urlController.dispose();
    _titleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF042928),
        title: const Text(
          'برنامه موسیقی گلها',
          style: TextStyle(color: Color(0xFFE5B84B), fontWeight: FontWeight.bold),
        ),
        centerTitle: true,
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.initError != null)
              Container(
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: Colors.red.shade900,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'خطای راه‌اندازی صدا: ${widget.initError}',
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF0A4F4E),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE5B84B), width: 1),
              ),
              child: Column(
                children: [
                  const Icon(Icons.album, color: Color(0xFFE5B84B), size: 48),
                  const SizedBox(height: 8),
                  Text(
                    _currentTitle,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  if (_isLoading) ...[
                    const SizedBox(height: 10),
                    const LinearProgressIndicator(color: Color(0xFFE5B84B)),
                  ],
                  if (_playError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _playError!,
                      style: const TextStyle(color: Colors.amberAccent, fontSize: 12),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.play_arrow, color: Color(0xFFE5B84B), size: 32),
                        onPressed: widget.initError == null ? () => _audioHandler.play() : null,
                      ),
                      const SizedBox(width: 16),
                      IconButton(
                        icon: const Icon(Icons.pause, color: Colors.white, size: 32),
                        onPressed: widget.initError == null ? () => _audioHandler.pause() : null,
                      ),
                      const SizedBox(width: 16),
                      IconButton(
                        icon: const Icon(Icons.stop, color: Colors.white70, size: 32),
                        onPressed: widget.initError == null ? () => _audioHandler.stop() : null,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'فهرست نمونه آثار',
              style: TextStyle(
                color: Color(0xFFE5B84B),
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: _sampleTracks.length,
                itemBuilder: (context, index) {
                  final track = _sampleTracks[index];
                  return Card(
                    color: const Color(0xFF0A4F4E),
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ListTile(
                      leading: const Icon(Icons.music_note, color: Color(0xFFE5B84B)),
                      title: Text(
                        track['title']!,
                        style: const TextStyle(color: Colors.white),
                      ),
                      subtitle: Text(
                        track['artist']!,
                        style: const TextStyle(color: Colors.white70),
                      ),
                      trailing: const Icon(Icons.play_circle_fill, color: Color(0xFFE5B84B)),
                      onTap: () => _startPlayback(
                        track['url']!,
                        track['title']!,
                        track['artist']!,
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
