import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:audio_service/audio_service.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

late AudioHandler _audioHandler;
final GlobalKey<ScaffoldMessengerState> _messengerKey =
    GlobalKey<ScaffoldMessengerState>();

void _showMessage(String text) {
  _messengerKey.currentState?.showSnackBar(
    SnackBar(
      content: Text(text, textDirection: TextDirection.rtl),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 2),
    ),
  );
}

String _formatDuration(Duration d) {
  final totalSeconds = d.inSeconds.clamp(0, 359999);
  final minutes = (totalSeconds ~/ 60).toString().padLeft(2, '0');
  final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

String _cleanAudioTitle(String rawName, {int fallbackIndex = 1}) {
  var cleaned = rawName.trim();
  cleaned = cleaned.replaceAll(
    RegExp(r'(\.(mp3|wav|m4a|ogg|flac|aac))+$', caseSensitive: false),
    '',
  );
  cleaned = cleaned.replaceAll(RegExp(r'\.\d+$'), '');
  cleaned = cleaned
      .replaceAll('_', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (cleaned.isEmpty) {
    return 'فایل صوتی گوشی $fallbackIndex';
  }
  return cleaned;
}

enum GolhaSortMode {
  defaultOrder,
  titleAsc,
  favoritesFirst,
}

enum GolhaSourceFilter {
  all,
  localFiles,
  cloudOrLink,
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _audioHandler = await AudioService.init(
    builder: () => GolhaAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.example.golha_music_app.channel.audio',
      androidNotificationChannelName: 'پخش صوتی گلها',
      androidNotificationOngoing: false,
    ),
  );
  runApp(const GolhaApp());
}

Uint8List _buildMelodyWavBytes({
  required List<double> notesHz,
  double noteDurationSec = 1.2,
}) {
  const sampleRate = 22050;
  final safeNotes =
      notesHz.isEmpty ? const <double>[293.66, 369.99, 440.0] : notesHz;
  final totalSeconds = safeNotes.length * noteDurationSec;
  final numSamples = max(1, (sampleRate * totalSeconds).round());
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

  final samplesPerNote =
      (sampleRate * noteDurationSec).round().clamp(1, numSamples);
  final fadeSamples = max(1, (sampleRate * 0.04).round());
  for (var i = 0; i < numSamples; i++) {
    final noteIndex = (i ~/ samplesPerNote).clamp(0, safeNotes.length - 1);
    final freq = safeNotes[noteIndex];
    final posInNote = i % samplesPerNote;
    final env = min(1.0, posInNote / fadeSamples) *
        min(1.0, (samplesPerNote - posInNote) / fadeSamples);
    final t = i / sampleRate;
    final sample =
        (sin(2 * pi * freq * t) * 13000 * env).toInt().clamp(-32768, 32767);
    buffer.setInt16(44 + i * 2, sample, Endian.little);
  }
  return buffer.buffer.asUint8List();
}

class GolhaLightVisualizer extends StatefulWidget {
  final bool isPlaying;
  final bool enabled;
  final int barCount;
  final double height;

  const GolhaLightVisualizer({
    super.key,
    required this.isPlaying,
    required this.enabled,
    this.barCount = 24,
    this.height = 24,
  });

  @override
  State<GolhaLightVisualizer> createState() => _GolhaLightVisualizerState();
}

class _GolhaLightVisualizerState extends State<GolhaLightVisualizer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    if (widget.isPlaying && widget.enabled) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant GolhaLightVisualizer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying && widget.enabled) {
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    } else if (_controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return const SizedBox.shrink();
    }
    return SizedBox(
      height: widget.height,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final phase = _controller.value * 2 * pi;
          return Row(
            children: List.generate(widget.barCount, (index) {
              final norm = index / max(1, widget.barCount - 1);
              final wave = (sin(phase + index * 0.55) +
                      0.5 * cos(phase * 1.7 - index * 0.35)) /
                  1.5;
              final amp = widget.isPlaying
                  ? (0.22 + 0.78 * ((wave + 1) * 0.5)).clamp(0.18, 1.0)
                  : 0.16;
              final color = Color.lerp(
                const Color(0xFFE5B84B),
                const Color(0xFF34D399),
                ((sin(phase * 0.5 + norm * 3.14) + 1) * 0.5),
              )!;

              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1.2),
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      height: widget.height * amp,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(4),
                        color: color.withValues(
                          alpha: widget.isPlaying ? 0.92 : 0.32,
                        ),
                        boxShadow: widget.isPlaying
                            ? [
                                BoxShadow(
                                  color: color.withValues(alpha: 0.45),
                                  blurRadius: 5,
                                  spreadRadius: 0.3,
                                ),
                              ]
                            : null,
                      ),
                    ),
                  ),
                ),
              );
            }),
          );
        },
      ),
    );
  }
}

class GolhaTrack {
  final String id;
  final String title;
  final String description;
  final String? assetPath;
  final String? filePath;
  final String? url;
  final List<double> notesHz;
  final bool isCustom;

  const GolhaTrack({
    required this.id,
    required this.title,
    required this.description,
    this.assetPath,
    this.filePath,
    this.url,
    required this.notesHz,
    this.isCustom = false,
  });

  bool get hasLocalFile => filePath != null && filePath!.trim().isNotEmpty;
  bool get hasCloudUrl => url != null && url!.trim().isNotEmpty;

  String get sourceBadge {
    if (hasLocalFile) return 'فایل گوشی';
    if (hasCloudUrl) return 'لینک ابری';
    if (assetPath != null && assetPath!.trim().isNotEmpty) return 'دارایی داخلی';
    return 'نغمه داخلی';
  }

  GolhaTrack copyWith({
    String? id,
    String? title,
    String? description,
    String? assetPath,
    String? filePath,
    String? url,
    List<double>? notesHz,
    bool? isCustom,
  }) {
    return GolhaTrack(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      assetPath: assetPath ?? this.assetPath,
      filePath: filePath ?? this.filePath,
      url: url ?? this.url,
      notesHz: notesHz ?? this.notesHz,
      isCustom: isCustom ?? this.isCustom,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'description': description,
      'filePath': filePath,
      'url': url,
      'notesHz': notesHz,
    };
  }

  factory GolhaTrack.fromMap(Map<String, dynamic> map) {
    final rawNotes = map['notesHz'];
    final notes = rawNotes is List
        ? rawNotes.map((e) => (e as num).toDouble()).toList()
        : const <double>[293.66, 369.99, 440.0, 587.33];
    return GolhaTrack(
      id: (map['id'] as String?) ??
          'cloud_${DateTime.now().millisecondsSinceEpoch}',
      title: (map['title'] as String?) ?? 'برنامه گل‌ها',
      description: (map['description'] as String?) ?? 'برنامه ابری گلها',
      filePath: map['filePath'] as String?,
      url: map['url'] as String?,
      notesHz: notes,
      isCustom: true,
    );
  }
}

const List<GolhaTrack> _initialGolhaTracks = [
  GolhaTrack(
    id: 'golha_1',
    title: 'برنامه گل‌ها — شماره ۱',
    description: 'دستگاه شور • فایل داخلی یا نغمه جایگزین',
    assetPath: 'assets/audio/golha_demo.wav',
    notesHz: [293.66, 329.63, 369.99, 440.0],
  ),
  GolhaTrack(
    id: 'golha_2',
    title: 'برنامه گل‌ها — شماره ۲',
    description: 'آواز همایون • قابلیت پخش از لینک یا نغمه داخلی',
    url: null,
    notesHz: [329.63, 392.0, 440.0, 493.88],
  ),
  GolhaTrack(
    id: 'golha_3',
    title: 'برنامه گل‌ها — شماره ۳',
    description: 'دستگاه ماهور • نغمه داخلی بدون نیاز به اینترنت',
    notesHz: [392.0, 440.0, 523.25, 587.33],
  ),
  GolhaTrack(
    id: 'golha_4',
    title: 'برنامه گل‌ها — شماره ۴',
    description: 'دستگاه سه‌گاه • نغمه داخلی بدون نیاز به اینترنت',
    notesHz: [440.0, 392.0, 329.63, 293.66],
  ),
  GolhaTrack(
    id: 'golha_5',
    title: 'برنامه گل‌ها — شماره ۵',
    description: 'دستگاه چهارگاه • نغمه داخلی بدون نیاز به اینترنت',
    notesHz: [261.63, 329.63, 392.0, 523.25],
  ),
  GolhaTrack(
    id: 'golha_6',
    title: 'برنامه گل‌ها — شماره ۶',
    description: 'آواز اصفهان • نغمه داخلی بدون نیاز به اینترنت',
    notesHz: [349.23, 392.0, 440.0, 349.23],
  ),
];

const List<GolhaTrack> _curatedIranianCloudTracks = [
  GolhaTrack(
    id: 'cloud_iran_shur_payvar',
    title: 'سنتور فرامرز پایور — دستگاه شور',
    description: 'موسیقی سنتی ایرانی • فضای ابری',
    url: 'https://archive.org/details/santur-faramarz-payvar',
    notesHz: [293.66, 329.63, 369.99, 440.0],
    isCustom: true,
  ),
  GolhaTrack(
    id: 'cloud_iran_golha_rangarang',
    title: 'گل‌های رنگارنگ — آرشیو کلاسیک',
    description: 'برنامه گل‌ها • موسیقی سنتی ایرانی',
    url: 'https://archive.org/details/golh.hayede',
    notesHz: [329.63, 392.0, 440.0, 493.88],
    isCustom: true,
  ),
  GolhaTrack(
    id: 'cloud_iran_mahur_esfahan',
    title: 'دستگاه ماهور و آواز اصفهان',
    description: 'موسیقی دستگاهی ایرانی • فضای ابری',
    url:
        'https://archive.org/details/lp_classical-music-of-iran-dastgah-systems_various_0',
    notesHz: [392.0, 440.0, 523.25, 587.33],
    isCustom: true,
  ),
];

class GolhaAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer _player = AudioPlayer();
  final Random _random = Random();
  List<GolhaTrack> playlist = List<GolhaTrack>.from(_initialGolhaTracks);
  GolhaTrack? currentTrack;
  StreamSubscription<ProcessingState>? _processingSub;
  StreamSubscription<Duration?>? _durationSub;
  bool _handlingCompletion = false;
  bool shuffleEnabled = false;

  void Function(GolhaTrack track, Duration position)? onPlaybackCheckpoint;

  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration?> get durationStream => _player.durationStream;
  Stream<LoopMode> get loopModeStream => _player.loopModeStream;
  Duration get currentPosition => _player.position;

  GolhaAudioHandler() {
    _player.playbackEventStream.map(_transformEvent).pipe(playbackState);
    _durationSub = _player.durationStream.listen((dur) {
      final track = currentTrack;
      if (track != null && dur != null) {
        mediaItem.add(
          MediaItem(
            id: track.id,
            title: track.title,
            artist: track.description,
            album: 'گلها',
            duration: dur,
          ),
        );
      }
    });
    _processingSub = _player.processingStateStream.listen((state) async {
      if (state == ProcessingState.completed && !_handlingCompletion) {
        if (_player.loopMode == LoopMode.one) return;
        _handlingCompletion = true;
        try {
          await skipToNext(fromCompletion: true);
        } finally {
          _handlingCompletion = false;
        }
      }
    });
  }

  void updatePlaylist(List<GolhaTrack> tracks) {
    playlist = List<GolhaTrack>.from(tracks);
  }

  void syncCurrentTrackMetadata(GolhaTrack updated) {
    if (currentTrack?.id == updated.id) {
      currentTrack = updated;
      mediaItem.add(
        MediaItem(
          id: updated.id,
          title: updated.title,
          artist: updated.description,
          album: 'گلها',
        ),
      );
    }
  }

  void setShuffle(bool enabled) {
    shuffleEnabled = enabled;
  }

  PlaybackState _transformEvent(PlaybackEvent event) {
    final playing = _player.playing;
    return PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        if (playing) MediaControl.pause else MediaControl.play,
        MediaControl.skipToNext,
        MediaControl.stop,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.skipToPrevious,
        MediaAction.skipToNext,
      },
      androidCompactActionIndices: const [0, 1, 2],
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

  Future<void> cycleLoopMode() async {
    final nextMode = switch (_player.loopMode) {
      LoopMode.off => LoopMode.all,
      LoopMode.all => LoopMode.one,
      LoopMode.one => LoopMode.off,
    };
    await _player.setLoopMode(nextMode);
  }

  Future<AudioSource> _resolveAudioSource(GolhaTrack track) async {
    final localFile = track.filePath?.trim();
    if (localFile != null && localFile.isNotEmpty) {
      return AudioSource.file(localFile);
    }

    final asset = track.assetPath?.trim();
    if (asset != null && asset.isNotEmpty) {
      try {
        return AudioSource.asset(asset);
      } catch (_) {}
    }

    final link = track.url?.trim();
    if (link != null && link.isNotEmpty) {
      final parsed = Uri.tryParse(link);
      if (parsed != null &&
          (parsed.scheme == 'http' || parsed.scheme == 'https')) {
        return AudioSource.uri(parsed);
      }
    }

    final wavBytes = _buildMelodyWavBytes(notesHz: track.notesHz);
    final base64Wav = base64Encode(wavBytes);
    return AudioSource.uri(Uri.parse('data:audio/wav;base64,$base64Wav'));
  }

  Future<void> playTrack(
    GolhaTrack track, {
    Duration? initialPosition,
    bool autoPlay = true,
  }) async {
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

      final source = await _resolveAudioSource(track);
      try {
        await _player.setAudioSource(source, initialPosition: initialPosition);
      } catch (_) {
        final wavBytes = _buildMelodyWavBytes(notesHz: track.notesHz);
        final base64Wav = base64Encode(wavBytes);
        await _player.setAudioSource(
          AudioSource.uri(Uri.parse('data:audio/wav;base64,$base64Wav')),
          initialPosition: initialPosition,
        );
      }
      onPlaybackCheckpoint?.call(track, _player.position);
      if (autoPlay) {
        await _player.play();
      }
    } catch (e) {
      _showMessage('خطا در پخش «${track.title}»: $e');
    }
  }

  @override
  Future<void> skipToNext({bool fromCompletion = false}) async {
    if (playlist.isEmpty) return;
    final currentIndex = playlist.indexWhere((t) => t.id == currentTrack?.id);

    if (shuffleEnabled && playlist.length > 1) {
      var nextIndex = _random.nextInt(playlist.length);
      if (nextIndex == currentIndex) {
        nextIndex = (currentIndex + 1) % playlist.length;
      }
      await playTrack(playlist[nextIndex]);
      return;
    }

    if (currentIndex >= 0 && currentIndex + 1 < playlist.length) {
      await playTrack(playlist[currentIndex + 1]);
    } else if (_player.loopMode == LoopMode.all) {
      await playTrack(playlist.first);
    } else if (fromCompletion) {
      await stop();
    }
  }

  @override
  Future<void> skipToPrevious() async {
    if (playlist.isEmpty) return;
    if (_player.position.inSeconds > 3) {
      await seek(Duration.zero);
      return;
    }
    final currentIndex = playlist.indexWhere((t) => t.id == currentTrack?.id);
    if (currentIndex > 0) {
      await playTrack(playlist[currentIndex - 1]);
    } else {
      await playTrack(playlist.first);
    }
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() {
    final track = currentTrack;
    if (track != null) {
      onPlaybackCheckpoint?.call(track, _player.position);
    }
    return _player.pause();
  }

  @override
  Future<void> seek(Duration position) {
    final track = currentTrack;
    if (track != null) {
      onPlaybackCheckpoint?.call(track, position);
    }
    return _player.seek(position);
  }

  @override
  Future<void> stop() async {
    final track = currentTrack;
    if (track != null) {
      onPlaybackCheckpoint?.call(track, _player.position);
    }
    await _player.stop();
    currentTrack = null;
    await super.stop();
  }

  @override
  Future<void> onTaskRemoved() async {
    await _durationSub?.cancel();
    await _processingSub?.cancel();
    await stop();
    await _player.dispose();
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
  static const String _customTracksKey = 'golha_saved_user_tracks';
  static const String _lastTrackIdKey = 'golha_last_track_id';
  static const String _lastPositionSecKey = 'golha_last_position_sec';
  static const String _cloudFeedUrlKey = 'golha_cloud_feed_url';
  static const String _lightVisualizerKey = 'golha_light_visualizer_enabled';

  final TextEditingController _searchController = TextEditingController();
  final List<GolhaTrack> _tracks = List<GolhaTrack>.from(_initialGolhaTracks);
  final Set<String> _favoriteIds = <String>{};
  String _query = '';
  bool _onlyFavorites = false;
  bool _shuffle = false;
  bool _lightVisualizerEnabled = true;
  GolhaSortMode _sortMode = GolhaSortMode.defaultOrder;
  GolhaSourceFilter _sourceFilter = GolhaSourceFilter.all;

  String _cloudFeedUrl = '';
  bool _syncingCloud = false;
  String? _lastPlayedTrackId;
  int _lastPlayedSeconds = 0;
  Timer? _checkpointTimer;

  Timer? _sleepTimer;
  int? _sleepMinutesRemaining;

  @override
  void initState() {
    super.initState();
    final handler = _audioHandler as GolhaAudioHandler;
    handler.updatePlaylist(_tracks);
    handler.onPlaybackCheckpoint = _persistPlaybackCheckpoint;
    _loadSavedData();
    _checkpointTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      final current = handler.currentTrack;
      if (current != null) {
        _persistPlaybackCheckpoint(current, handler.currentPosition);
      }
    });
  }

  Future<void> _persistPlaybackCheckpoint(
    GolhaTrack track,
    Duration position,
  ) async {
    final sec = position.inSeconds.clamp(0, 359999);
    if (!mounted) return;
    setState(() {
      _lastPlayedTrackId = track.id;
      _lastPlayedSeconds = sec;
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastTrackIdKey, track.id);
    await prefs.setInt(_lastPositionSecKey, sec);
  }

  Future<void> _resumeLastPlayback() async {
    final lastId = _lastPlayedTrackId;
    if (lastId == null) return;
    GolhaTrack? target;
    for (final t in _tracks) {
      if (t.id == lastId) {
        target = t;
        break;
      }
    }
    if (target == null) return;
    final handler = _audioHandler as GolhaAudioHandler;
    await handler.playTrack(
      target,
      initialPosition: Duration(seconds: _lastPlayedSeconds),
      autoPlay: true,
    );
  }

  Future<void> _loadSavedData() async {
    final prefs = await SharedPreferences.getInstance();
    final savedFavs = prefs.getStringList(_favoritesKey) ?? const <String>[];
    final rawCustomTracks =
        prefs.getStringList(_customTracksKey) ?? const <String>[];
    final lastId = prefs.getString(_lastTrackIdKey);
    final lastSec = prefs.getInt(_lastPositionSecKey) ?? 0;
    final cloudUrl = prefs.getString(_cloudFeedUrlKey) ?? '';
    final visualizerPref = prefs.getBool(_lightVisualizerKey) ?? true;

    final loadedCustomTracks = <GolhaTrack>[];
    for (final item in rawCustomTracks) {
      try {
        final decoded = jsonDecode(item);
        if (decoded is Map<String, dynamic>) {
          loadedCustomTracks.add(GolhaTrack.fromMap(decoded));
        }
      } catch (_) {}
    }

    if (!mounted) return;
    setState(() {
      _favoriteIds
        ..clear()
        ..addAll(savedFavs);
      _tracks
        ..clear()
        ..addAll(loadedCustomTracks)
        ..addAll(_initialGolhaTracks);
      _lastPlayedTrackId = lastId;
      _lastPlayedSeconds = lastSec;
      _cloudFeedUrl = cloudUrl;
      _lightVisualizerEnabled = visualizerPref;
    });
    (_audioHandler as GolhaAudioHandler).updatePlaylist(_tracks);
  }

  Future<void> _toggleLightVisualizer() async {
    final next = !_lightVisualizerEnabled;
    setState(() => _lightVisualizerEnabled = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_lightVisualizerKey, next);
    _showMessage(next ? 'رقص نور فعال شد.' : 'رقص نور خاموش شد.');
  }

  Future<void> _saveFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_favoritesKey, _favoriteIds.toList());
  }

  Future<void> _saveCustomTracks() async {
    final prefs = await SharedPreferences.getInstance();
    final customTracks = _tracks.where((t) => t.isCustom).toList();
    final encoded = customTracks.map((t) => jsonEncode(t.toMap())).toList();
    await prefs.setStringList(_customTracksKey, encoded);
  }

  Future<void> _saveCloudFeedUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cloudFeedUrlKey, url.trim());
    if (!mounted) return;
    setState(() => _cloudFeedUrl = url.trim());
  }

  Future<void> _addCuratedCloudCollection() async {
    final existingIds = _tracks.map((t) => t.id).toSet();
    final additions = <GolhaTrack>[];
    for (final item in _curatedIranianCloudTracks) {
      if (!existingIds.contains(item.id)) {
        additions.add(item);
        existingIds.add(item.id);
      }
    }
    if (additions.isEmpty) {
      _showMessage('مجموعه موسیقی سنتی ابری هم‌اکنون در لیست وجود دارد.');
      return;
    }
    setState(() {
      _tracks.insertAll(0, additions);
    });
    (_audioHandler as GolhaAudioHandler).updatePlaylist(_tracks);
    await _saveCustomTracks();
    _showMessage('${additions.length} اثر موسیقی سنتی ایرانی به لیست اضافه شد.');
  }

  String _buildBackupJson() {
    final customList =
        _tracks.where((t) => t.isCustom).map((t) => t.toMap()).toList();
    final payload = {
      'app': 'golha_music_app',
      'favorites': _favoriteIds.toList(),
      'tracks': customList,
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  Future<int> _importTracksAndFavoritesFromJson(String jsonText) async {
    final decoded = jsonDecode(jsonText);
    var addedOrUpdated = 0;

    List<dynamic> rawList = const [];
    List<dynamic> favList = const [];

    if (decoded is Map<String, dynamic>) {
      if (decoded['tracks'] is List) {
        rawList = decoded['tracks'] as List<dynamic>;
      }
      if (decoded['favorites'] is List) {
        favList = decoded['favorites'] as List<dynamic>;
      }
    } else if (decoded is List) {
      rawList = decoded;
    }

    final existingIds = _tracks.map((t) => t.id).toSet();
    final importedTracks = <GolhaTrack>[];

    for (var i = 0; i < rawList.length; i++) {
      final item = rawList[i];
      if (item is Map<String, dynamic>) {
        final track = GolhaTrack.fromMap(item);
        if (!existingIds.contains(track.id)) {
          importedTracks.add(track);
          existingIds.add(track.id);
          addedOrUpdated++;
        }
      }
    }

    if (favList.isNotEmpty) {
      for (final f in favList) {
        if (f is String && f.trim().isNotEmpty) {
          _favoriteIds.add(f.trim());
        }
      }
      await _saveFavorites();
    }

    if (importedTracks.isNotEmpty) {
      setState(() {
        _tracks.insertAll(0, importedTracks);
      });
      (_audioHandler as GolhaAudioHandler).updatePlaylist(_tracks);
      await _saveCustomTracks();
    }
    return addedOrUpdated;
  }

  Future<void> _syncFromCloudUrl(String rawUrl) async {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      _showMessage('لطفاً آدرس JSON فضای ابری را وارد کنید.');
      return;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      _showMessage('آدرس واردشده معتبر نیست.');
      return;
    }

    await _saveCloudFeedUrl(trimmed);
    if (!mounted) return;
    setState(() => _syncingCloud = true);
    try {
      final response = await http.get(uri).timeout(const Duration(seconds: 12));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        _showMessage('دریافت اطلاعات ابری ناموفق بود (${response.statusCode}).');
        return;
      }
      final count = await _importTracksAndFavoritesFromJson(response.body);
      _showMessage(
        count > 0
            ? '$count برنامه جدید از فضای ابری اضافه شد.'
            : 'همگام‌سازی ابری انجام شد (آیتم جدیدی نبود).',
      );
    } catch (e) {
      _showMessage('خطا در اتصال به فضای ابری: $e');
    } finally {
      if (mounted) {
        setState(() => _syncingCloud = false);
      }
    }
  }

  Future<void> _showCloudStorageSheet(BuildContext ctx) async {
    final urlCtrl = TextEditingController(text: _cloudFeedUrl);
    final jsonCtrl = TextEditingController(text: _buildBackupJson());

    await showModalBottomSheet<void>(
      context: ctx,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF042928),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetCtx) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: Padding(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 14,
              bottom: MediaQuery.of(sheetCtx).viewInsets.bottom + 16,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'فضای ابری و موسیقی سنتی ایرانی',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Color(0xFFE5B84B),
                      fontWeight: FontWeight.bold,
                      fontSize: 15.5,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF0A4F4E),
                      foregroundColor: const Color(0xFFE5B84B),
                      side: const BorderSide(color: Color(0xFFE5B84B)),
                    ),
                    onPressed: () {
                      Navigator.pop(sheetCtx);
                      _addCuratedCloudCollection();
                    },
                    icon: const Icon(Icons.library_music),
                    label: const Text('افزودن مجموعه موسیقی سنتی ایرانی'),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'لینک فایل JSON ابری (شامل لیست برنامه‌ها و لینک‌های صوتی):',
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  const SizedBox(height: 6),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: TextField(
                      controller: urlCtrl,
                      keyboardType: TextInputType.url,
                      style: const TextStyle(color: Colors.white, fontSize: 12.5),
                      decoration: const InputDecoration(
                        hintText: 'https://.../golha_iranian_music.json',
                        hintStyle: TextStyle(color: Colors.white38, fontSize: 12),
                        filled: true,
                        fillColor: Color(0xFF0A4F4E),
                        border: OutlineInputBorder(borderSide: BorderSide.none),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFE5B84B),
                      foregroundColor: const Color(0xFF042928),
                    ),
                    onPressed: _syncingCloud
                        ? null
                        : () {
                            final targetUrl = urlCtrl.text;
                            Navigator.pop(sheetCtx);
                            _syncFromCloudUrl(targetUrl);
                          },
                    icon: _syncingCloud
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.cloud_download),
                    label: Text(
                      _syncingCloud
                          ? 'در حال همگام‌سازی...'
                          : 'دریافت و همگام‌سازی از فضای ابری',
                    ),
                  ),
                  const Divider(color: Colors.white12, height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Text(
                          'نسخه پشتیبان JSON (علاقه‌مندی‌ها و موارد سفارشی):',
                          style: TextStyle(color: Colors.white70, fontSize: 11.5),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: jsonCtrl.text));
                          _showMessage('متن پشتیبان JSON کپی شد.');
                        },
                        child: const Text(
                          'کپی JSON',
                          style: TextStyle(color: Color(0xFFE5B84B), fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: TextField(
                      controller: jsonCtrl,
                      maxLines: 5,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontFamily: 'monospace',
                      ),
                      decoration: const InputDecoration(
                        filled: true,
                        fillColor: Color(0xFF0A4F4E),
                        border: OutlineInputBorder(borderSide: BorderSide.none),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFE5B84B),
                      side: const BorderSide(color: Color(0xFFE5B84B)),
                    ),
                    onPressed: () async {
                      final text = jsonCtrl.text.trim();
                      if (text.isEmpty) return;
                      Navigator.pop(sheetCtx);
                      try {
                        final count =
                            await _importTracksAndFavoritesFromJson(text);
                        _showMessage('پشتیبان بازیابی شد ($count مورد جدید).');
                      } catch (e) {
                        _showMessage('خطا در خواندن JSON: $e');
                      }
                    },
                    icon: const Icon(Icons.restore),
                    label: const Text('بازیابی از متن JSON بالا'),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      urlCtrl.dispose();
      jsonCtrl.dispose();
    });
  }

  Future<void> _showEditCustomTrackDialog(
    BuildContext ctx,
    GolhaTrack track,
  ) async {
    final titleCtrl = TextEditingController(text: track.title);
    final descCtrl = TextEditingController(text: track.description);
    final urlCtrl = TextEditingController(text: track.url ?? '');

    final updated = await showDialog<GolhaTrack>(
      context: ctx,
      builder: (dialogCtx) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: const Color(0xFF042928),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: const Text(
              'ویرایش مشخصات برنامه',
              style: TextStyle(
                color: Color(0xFFE5B84B),
                fontSize: 15.5,
                fontWeight: FontWeight.bold,
              ),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: titleCtrl,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: const InputDecoration(
                      labelText: 'عنوان برنامه',
                      labelStyle: TextStyle(color: Colors.white70, fontSize: 12),
                      enabledBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: Colors.white24),
                      ),
                      focusedBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: Color(0xFFE5B84B)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: descCtrl,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: const InputDecoration(
                      labelText: 'توضیحات یا دستگاه',
                      labelStyle: TextStyle(color: Colors.white70, fontSize: 12),
                      enabledBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: Colors.white24),
                      ),
                      focusedBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: Color(0xFFE5B84B)),
                      ),
                    ),
                  ),
                  if (!track.hasLocalFile) ...[
                    const SizedBox(height: 10),
                    Directionality
