import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

late AudioHandler _audioHandler;
final GlobalKey<ScaffoldMessengerState> _messengerKey = GlobalKey<ScaffoldMessengerState>();

void _showMessage(String text) {
  _messengerKey.currentState?.showSnackBar(
    SnackBar(content: Text(text, textDirection: TextDirection.rtl)),
  );
}

String _formatDuration(Duration d) {
  final totalSeconds = d.inSeconds.clamp(0, 359999);
  final minutes = (totalSeconds ~/ 60).toString().padLeft(2, '0');
  final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

enum GolhaSortMode {
  defaultOrder,
  titleAsc,
  favoritesFirst,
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

Uint8List _buildMelodyWavBytes({
  required List<double> notesHz,
  double noteDurationSec = 1.2,
}) {
  const sampleRate = 22050;
  final totalSeconds = notesHz.length * noteDurationSec;
  final numSamples = (sampleRate * totalSeconds).round();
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

  final samplesPerNote = (sampleRate * noteDurationSec).round().clamp(1, numSamples);
  for (var i = 0; i < numSamples; i++) {
    final noteIndex = (i ~/ samplesPerNote).clamp(0, notesHz.length - 1);
    final freq = notesHz[noteIndex];
    final posInNote = i % samplesPerNote;
    final env = min(1.0, posInNote / (sampleRate * 0.04)) *
        min(1.0, (samplesPerNote - posInNote) / (sampleRate * 0.04));
    final t = i / sampleRate;
    final sample = (sin(2 * pi * freq * t) * 13000 * env).toInt().clamp(-32768, 32767);
    buffer.setInt16(44 + i * 2, sample, Endian.little);
  }
  return buffer.buffer.asUint8List();
}

class GolhaTrack {
  final String id;
  final String title;
  final String description;
  final List<double> notesHz;

  const GolhaTrack({
    required this.id,
    required this.title,
    required this.description,
    required this.notesHz,
  });
}

const List<GolhaTrack> _golhaTracks = [
  GolhaTrack(
    id: 'golha_1',
    title: 'برنامه گل‌ها — شماره ۱',
    description: 'نغمه داخلی شماره ۱ • بدون نیاز به اینترنت یا فایل',
    notesHz: [293.66, 329.63, 369.99, 440.0],
  ),
  GolhaTrack(
    id: 'golha_2',
    title: 'برنامه گل‌ها — شماره ۲',
    description: 'نغمه داخلی شماره ۲ • الگوی متفاوت آزمایشی',
    notesHz: [329.63, 392.0, 440.0, 493.88],
  ),
  GolhaTrack(
    id: 'golha_3',
    title: 'برنامه گل‌ها — شماره ۳',
    description: 'نغمه داخلی شماره ۳ • الگوی متفاوت آزمایشی',
    notesHz: [392.0, 440.0, 523.25, 587.33],
  ),
  GolhaTrack(
    id: 'golha_4',
    title: 'برنامه گل‌ها — شماره ۴',
    description: 'نغمه داخلی شماره ۴ • الگوی متفاوت آزمایشی',
    notesHz: [440.0, 392.0, 329.63, 293.66],
  ),
];

class GolhaAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer _player = AudioPlayer();
  GolhaTrack? currentTrack;
  StreamSubscription<ProcessingState>? _processingSub;
  bool _handlingCompletion = false;

  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration?> get durationStream => _player.durationStream;
  Stream<LoopMode> get loopModeStream => _player.loopModeStream;

  GolhaAudioHandler() {
    _player.playbackEventStream.map(_transformEvent).pipe(playbackState);
    _processingSub = _player.processingStateStream.listen((state) async {
      if (state == ProcessingState.completed && !_handlingCompletion) {
        if (_player.loopMode == LoopMode.one) return;
        _handlingCompletion = true;
        try {
          final currentIndex = _golhaTracks.indexWhere((t) => t.id == currentTrack?.id);
          if (currentIndex >= 0 && currentIndex + 1 < _golhaTracks.length) {
            await playTrack(_golhaTracks[currentIndex + 1]);
          } else {
            await stop();
          }
        } finally {
          _handlingCompletion = false;
        }
      }
    });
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

  Future<void> toggleRepeatOne() async {
    final nextMode = _player.loopMode == LoopMode.one ? LoopMode.off : LoopMode.one;
    await _player.setLoopMode(nextMode);
  }

  Future<void> playTrack(GolhaTrack track) async {
    try {
      currentTrack = track;
      mediaItem.add(
        MediaItem(
          id: track.id,
          title: track.title,
          artist: track.description,
          album: 'گلها',
        ),
      );
      final wavBytes = _buildMelodyWavBytes(notesHz: track.notesHz);
      final base64Wav = base64Encode(wavBytes);
      final uri = Uri.parse('data:audio/wav;base64,$base64Wav');
      await _player.setAudioSource(AudioSource.uri(uri));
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
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> stop() async {
    await _player.stop();
    currentTrack = null;
    await super.stop();
  }

  @override
  Future<void> onTaskRemoved() async {
    await _processingSub?.cancel();
    await stop();
    await super.onTaskRemoved();
  }
}

class GolhaApp extends StatefulWidget {
  const GolhaApp({super.key});

  @override
  State<GolhaApp> createState() => _GolhaAppState();
}

class _GolhaAppState extends State<GolhaApp> {
  static const String _favoritesKey = 'golha_favorite_track_ids';
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _favoriteIds = <String>{};
  String _query = '';
  bool _onlyFavorites = false;
  GolhaSortMode _sortMode = GolhaSortMode.defaultOrder;

  @override
  void initState() {
    super.initState();
    _loadFavorites();
  }

  Future<void> _loadFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(_favoritesKey) ?? const <String>[];
    if (!mounted) return;
    setState(() {
      _favoriteIds
        ..clear()
        ..addAll(saved);
    });
  }

  Future<void> _saveFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_favoritesKey, _favoriteIds.toList());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _toggleFavorite(String trackId) {
    setState(() {
      if (_favoriteIds.contains(trackId)) {
        _favoriteIds.remove(trackId);
      } else {
        _favoriteIds.add(trackId);
      }
    });
    _saveFavorites();
  }

  void _cycleSortMode() {
    setState(() {
      if (_sortMode == GolhaSortMode.defaultOrder) {
        _sortMode = GolhaSortMode.favoritesFirst;
      } else if (_sortMode == GolhaSortMode.favoritesFirst) {
        _sortMode = GolhaSortMode.titleAsc;
      } else {
        _sortMode = GolhaSortMode.defaultOrder;
      }
    });
  }

  String get _sortLabel {
    switch (_sortMode) {
      case GolhaSortMode.defaultOrder:
        return 'ترتیب پیش‌فرض';
      case GolhaSortMode.favoritesFirst:
        return 'علاقه‌مندی‌ها اول';
      case GolhaSortMode.titleAsc:
        return 'مرتب بر اساس عنوان';
    }
  }

  List<GolhaTrack> get _filteredTracks {
    final q = _query.trim().toLowerCase();
    final list = _golhaTracks.where((track) {
      if (_onlyFavorites && !_favoriteIds.contains(track.id)) {
        return false;
      }
      if (q.isEmpty) return true;
      return track.title.toLowerCase().contains(q) ||
          track.description.toLowerCase().contains(q);
    }).toList();

    if (_sortMode == GolhaSortMode.titleAsc) {
      list.sort((a, b) => a.title.compareTo(b.title));
    } else if (_sortMode == GolhaSortMode.favoritesFirst) {
      list.sort((a, b) {
        final aFav = _favoriteIds.contains(a.id) ? 0 : 1;
        final bFav = _favoriteIds.contains(b.id) ? 0 : 1;
        return aFav.compareTo(bFav);
      });
    }
    return list;
  }

  Widget _buildProgressBar(GolhaAudioHandler handler, {bool compact = false}) {
    return StreamBuilder<Duration?>(
      stream: handler.durationStream,
      builder: (context, durationSnap) {
        final total = durationSnap.data ?? Duration.zero;
        return StreamBuilder<Duration>(
          stream: handler.positionStream,
          builder: (context, posSnap) {
            final current = posSnap.data ?? Duration.zero;
            final maxMs = total.inMilliseconds > 0 ? total.inMilliseconds.toDouble() : 1.0;
            final currentMs = current.inMilliseconds.clamp(0, total.inMilliseconds).toDouble();

            return Padding(
              padding: EdgeInsets.only(bottom: compact ? 2 : 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: const Color(0xFFE5B84B),
                      inactiveTrackColor: Colors.white24,
                      thumbColor: const Color(0xFFE5B84B),
                      overlayColor: const Color(0x33E5B84B),
                      trackHeight: compact ? 2.5 : 3,
                      thumbShape: RoundSliderThumbShape(enabledThumbRadius: compact ? 5 : 6),
                    ),
                    child: Slider(
                      value: currentMs.clamp(0.0, maxMs),
                      min: 0.0,
                      max: maxMs,
                      onChanged: total.inMilliseconds > 0
                          ? (val) => handler.seek(Duration(milliseconds: val.round()))
                          : null,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _formatDuration(current),
                          style: const TextStyle(color: Colors.white70, fontSize: 10.5),
                        ),
                        Text(
                          _formatDuration(total),
                          style: const TextStyle(color: Colors.white70, fontSize: 10.5),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildTrackCard(GolhaTrack track) {
    final handler = _audioHandler as GolhaAudioHandler;
    final isFav = _favoriteIds.contains(track.id);
    return StreamBuilder<PlaybackState>(
      stream: handler.playbackState,
      builder: (context, snapshot) {
        final state = snapshot.data;
        final isPlaying = state?.playing ?? false;
        final isCurrentTrack = handler.currentTrack?.id == track.id;
        final showPause = isCurrentTrack && isPlaying;
        final showStop =
            isCurrentTrack && (isPlaying || state?.processingState == AudioProcessingState.ready);

        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: const Color(0xFF0A4F4E),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isCurrentTrack ? const Color(0xFFE5B84B) : Colors.transparent,
              width: 1.2,
            ),
          ),
          child: Column(
            children: [
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                leading: const Icon(Icons.music_note, color: Color(0xFFE5B84B)),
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
                      tooltip: 'علاقه‌مندی',
                      icon: Icon(
                        isFav ? Icons.star : Icons.star_border,
                        color: const Color(0xFFE5B84B),
                      ),
                      onPressed: () => _toggleFavorite(track.id),
                    ),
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
              if (isCurrentTrack) _buildProgressBar(handler),
            ],
          ),
        );
      },
    );
  }

  Widget? _buildBottomMiniPlayer() {
    final handler = _audioHandler as GolhaAudioHandler;
    return StreamBuilder<PlaybackState>(
      stream: handler.playbackState,
      builder: (context, snapshot) {
        final activeTrack = handler.currentTrack;
        final state = snapshot.data;
        final processing = state?.processingState ?? AudioProcessingState.idle;
        if (activeTrack == null || processing == AudioProcessingState.idle) {
          return const SizedBox.shrink();
        }
        final isPlaying = state?.playing ?? false;

        return Container(
          decoration: const BoxDecoration(
            color: Color(0xFF042928),
            border: Border(top: BorderSide(color: Color(0xFFE5B84B), width: 1)),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    dense: true,
                    visualDensity: VisualDensity.compact,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                    leading: const Icon(Icons.equalizer, color: Color(0xFFE5B84B), size: 20),
                    title: Text(
                      activeTrack.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 12.5,
                      ),
                    ),
                    subtitle: Text(
                      activeTrack.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white70, fontSize: 10.5),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        StreamBuilder<LoopMode>(
                          stream: handler.loopModeStream,
                          builder: (context, loopSnap) {
                            final isRepeatOne = loopSnap.data == LoopMode.one;
                            return IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: 'تکرار قطعه',
                              icon: Icon(
                                Icons.repeat_one,
                                size: 20,
                                color: isRepeatOne ? const Color(0xFFE5B84B) : Colors.white54,
                              ),
                              onPressed: handler.toggleRepeatOne,
                            );
                          },
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: Icon(
                            isPlaying ? Icons.pause : Icons.play_arrow,
                            size: 22,
                            color: const Color(0xFFE5B84B),
                          ),
                          onPressed: () => isPlaying ? handler.pause() : handler.play(),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.stop, size: 22, color: Color(0xFFE5B84B)),
                          onPressed: () => handler.stop(),
                        ),
                      ],
                    ),
                  ),
                  _buildProgressBar(handler, compact: true),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSearchAndFilterBar() {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF0A4F4E),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white24),
      ),
      child: Column(
        children: [
          Row(
            children: [
              const Icon(Icons.search, color: Color(0xFFE5B84B)),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _searchController,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'جستجو در برنامه‌های گلها...',
                    hintStyle: const TextStyle(color: Colors.white54, fontSize: 12.5),
                    border: InputBorder.none,
                    isDense: true,
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, color: Colors.white70, size: 18),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                          )
                        : null,
                  ),
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
              IconButton(
                tooltip: 'نمایش فقط علاقه‌مندی‌ها',
                icon: Icon(
                  _onlyFavorites ? Icons.star : Icons.star_border,
                  color: _onlyFavorites ? const Color(0xFFE5B84B) : Colors.white70,
                ),
                onPressed: () => setState(() => _onlyFavorites = !_onlyFavorites),
              ),
            ],
          ),
          const Divider(color: Colors.white12, height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'مرتب‌سازی: $_sortLabel',
                style: const TextStyle(color: Colors.white70, fontSize: 11.5),
              ),
              TextButton.icon(
                onPressed: _cycleSortMode,
                icon: const Icon(Icons.sort, color: Color(0xFFE5B84B), size: 18),
                label: const Text(
                  'تغییر ترتیب',
                  style: TextStyle(color: Color(0xFFE5B84B), fontSize: 12),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tracks = _filteredTracks;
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
          bottomNavigationBar: _buildBottomMiniPlayer(),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                margin: const EdgeInsets.only(bottom: 14),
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
              _buildSearchAndFilterBar(),
              if (tracks.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Text(
                      'برنامه‌ای با این مشخصات پیدا نشد.',
                      style: TextStyle(color: Colors.white70),
                    ),
                  ),
                )
              else
                ...tracks.map(_buildTrackCard),
            ],
          ),
        ),
      ),
    );
  }
}
