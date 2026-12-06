import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:audio_service/audio_service.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

late AudioHandler _audioHandler;
final GlobalKey<ScaffoldMessengerState> _messengerKey = GlobalKey<ScaffoldMessengerState>();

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
  cleaned = cleaned.replaceAll('_', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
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
  final safeNotes = notesHz.isEmpty ? const <double>[293.66, 369.99, 440.0] : notesHz;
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

  final samplesPerNote = (sampleRate * noteDurationSec).round().clamp(1, numSamples);
  final fadeSamples = max(1, (sampleRate * 0.04).round());
  for (var i = 0; i < numSamples; i++) {
    final noteIndex = (i ~/ samplesPerNote).clamp(0, safeNotes.length - 1);
    final freq = safeNotes[noteIndex];
    final posInNote = i % samplesPerNote;
    final env = min(1.0, posInNote / fadeSamples) *
        min(1.0, (samplesPerNote - posInNote) / fadeSamples);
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

  String get sourceBadge {
    if (filePath != null && filePath!.trim().isNotEmpty) return 'فایل گوشی';
    if (url != null && url!.trim().isNotEmpty) return 'لینک مستقیم';
    if (assetPath != null && assetPath!.trim().isNotEmpty) return 'دارایی داخلی';
    return 'نغمه داخلی';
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
      id: (map['id'] as String?) ?? 'custom_${DateTime.now().millisecondsSinceEpoch}',
      title: (map['title'] as String?) ?? 'برنامه گل‌ها',
      description: (map['description'] as String?) ?? 'برنامه سفارشی گلها',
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
      if (parsed != null && (parsed.scheme == 'http' || parsed.scheme == 'https')) {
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

  final TextEditingController _searchController = TextEditingController();
  final List<GolhaTrack> _tracks = List<GolhaTrack>.from(_initialGolhaTracks);
  final Set<String> _favoriteIds = <String>{};
  String _query = '';
  bool _onlyFavorites = false;
  bool _shuffle = false;
  GolhaSortMode _sortMode = GolhaSortMode.defaultOrder;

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

  Future<void> _persistPlaybackCheckpoint(GolhaTrack track, Duration position) async {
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
    final rawCustomTracks = prefs.getStringList(_customTracksKey) ?? const <String>[];
    final lastId = prefs.getString(_lastTrackIdKey);
    final lastSec = prefs.getInt(_lastPositionSecKey) ?? 0;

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
    });
    (_audioHandler as GolhaAudioHandler).updatePlaylist(_tracks);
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

  Future<void> _removeCustomTrack(GolhaTrack track) async {
    final handler = _audioHandler as GolhaAudioHandler;
    if (handler.currentTrack?.id == track.id) {
      await handler.stop();
    }
    setState(() {
      _tracks.removeWhere((t) => t.id == track.id);
      _favoriteIds.remove(track.id);
      if (_lastPlayedTrackId == track.id) {
        _lastPlayedTrackId = null;
        _lastPlayedSeconds = 0;
      }
    });
    handler.updatePlaylist(_tracks);
    await _saveCustomTracks();
    await _saveFavorites();
    _showMessage('«${track.title}» از لیست حذف شد.');
  }

  Future<void> _showAddTrackDialog(BuildContext ctx) async {
    final titleCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final urlCtrl = TextEditingController();

    final created = await showDialog<GolhaTrack>(
      context: ctx,
      builder: (dialogCtx) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: const Color(0xFF042928),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            title: const Text(
              'افزودن برنامه یا لینک گلها',
              style: TextStyle(color: Color(0xFFE5B84B), fontSize: 16, fontWeight: FontWeight.bold),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: titleCtrl,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: const InputDecoration(
                      labelText: 'عنوان برنامه (الزامی)',
                      labelStyle: TextStyle(color: Colors.white70, fontSize: 12),
                      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                      focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFFE5B84B))),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: descCtrl,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: const InputDecoration(
                      labelText: 'دستگاه، آواز یا توضیحات',
                      labelStyle: TextStyle(color: Colors.white70, fontSize: 12),
                      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                      focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFFE5B84B))),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: urlCtrl,
                    keyboardType: TextInputType.url,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: const InputDecoration(
                      labelText: 'لینک مستقیم صوتی (اختیاری)',
                      hintText: 'https://...',
                      hintStyle: TextStyle(color: Colors.white38, fontSize: 12),
                      labelStyle: TextStyle(color: Colors.white70, fontSize: 12),
                      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                      focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFFE5B84B))),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx),
                child: const Text('انصراف', style: TextStyle(color: Colors.white70)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFE5B84B),
                  foregroundColor: const Color(0xFF042928),
                ),
                onPressed: () {
                  final title = titleCtrl.text.trim();
                  if (title.isEmpty) {
                    _showMessage('لطفاً عنوان برنامه را وارد کنید.');
                    return;
                  }
                  final rawUrl = urlCtrl.text.trim();
                  final desc = descCtrl.text.trim().isEmpty
                      ? (rawUrl.isEmpty ? 'برنامه افزوده‌شده با نغمه داخلی' : 'پخش از لینک مستقیم')
                      : descCtrl.text.trim();
                  Navigator.pop(
                    dialogCtx,
                    GolhaTrack(
                      id: 'custom_${DateTime.now().millisecondsSinceEpoch}',
                      title: title,
                      description: desc,
                      url: rawUrl.isEmpty ? null : rawUrl,
                      notesHz: const [293.66, 392.0, 440.0, 523.25],
                      isCustom: true,
                    ),
                  );
                },
                child: const Text('افزودن'),
              ),
            ],
          ),
        );
      },
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      titleCtrl.dispose();
      descCtrl.dispose();
      urlCtrl.dispose();
    });

    if (created == null) return;
    setState(() {
      _tracks.insert(0, created);
    });
    (_audioHandler as GolhaAudioHandler).updatePlaylist(_tracks);
    await _saveCustomTracks();
    _showMessage('«${created.title}» به لیست اضافه شد.');
  }

  Future<void> _pickLocalAudioFiles() async {
    try {
      const typeGroup = XTypeGroup(
        label: 'audio',
        extensions: <String>['mp3', 'wav', 'm4a', 'ogg'],
      );
      final files = await openFiles(acceptedTypeGroups: <XTypeGroup>[typeGroup]);
      if (files.isEmpty) return;

      final added = <GolhaTrack>[];
      for (var i = 0; i < files.length; i++) {
        final f = files[i];
        final path = f.path;
        if (path.isEmpty) continue;
        final cleanTitle = _cleanAudioTitle(f.name, fallbackIndex: i + 1);
        added.add(
          GolhaTrack(
            id: 'local_${DateTime.now().millisecondsSinceEpoch}_$i',
            title: cleanTitle,
            description: 'فایل صوتی از حافظه گوشی',
            filePath: path,
            notesHz: const [293.66, 369.99, 440.0, 587.33],
            isCustom: true,
          ),
        );
      }

      if (added.isEmpty) {
        _showMessage('مسیر فایل صوتی در دسترس نبود.');
        return;
      }

      setState(() {
        _tracks.insertAll(0, added);
      });
      (_audioHandler as GolhaAudioHandler).updatePlaylist(_tracks);
      await _saveCustomTracks();
      _showMessage('${added.length} فایل صوتی ذخیره و به لیست اضافه شد.');
    } catch (e) {
      _showMessage('خطا در انتخاب فایل صوتی: $e');
    }
  }

  void _resetFilters() {
    _searchController.clear();
    setState(() {
      _query = '';
      _onlyFavorites = false;
      _sortMode = GolhaSortMode.defaultOrder;
    });
  }

  @override
  void dispose() {
    _checkpointTimer?.cancel();
    _sleepTimer?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _setSleepTimer(int? minutes) {
    _sleepTimer?.cancel();
    if (minutes == null) {
      setState(() => _sleepMinutesRemaining = null);
      _showMessage('تایمر خواب خاموش شد.');
      return;
    }
    setState(() => _sleepMinutesRemaining = minutes);
    _showMessage('تایمر خواب برای $minutes دقیقه تنظیم شد.');
    _sleepTimer = Timer.periodic(const Duration(minutes: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final next = (_sleepMinutesRemaining ?? 1) - 1;
      if (next <= 0) {
        timer.cancel();
        setState(() => _sleepMinutesRemaining = null);
        _audioHandler.pause();
        _showMessage('پخش طبق تایمر خواب متوقف شد.');
      } else {
        setState(() => _sleepMinutesRemaining = next);
      }
    });
  }

  void _showSleepTimerSheet(BuildContext ctx) {
    showModalBottomSheet<void>(
      context: ctx,
      backgroundColor: const Color(0xFF042928),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'تایمر خواب (توقف خودکار پخش)',
                    style: TextStyle(
                      color: Color(0xFFE5B84B),
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final mins in [5, 15, 30, 60])
                    ListTile(
                      leading: const Icon(Icons.bedtime_outlined, color: Color(0xFFE5B84B)),
                      title: Text('$mins دقیقه', style: const TextStyle(color: Colors.white)),
                      onTap: () {
                        Navigator.pop(ctx);
                        _setSleepTimer(mins);
                      },
                    ),
                  if (_sleepMinutesRemaining != null)
                    ListTile(
                      leading: const Icon(Icons.cancel_outlined, color: Colors.redAccent),
                      title: const Text('لغو تایمر خواب', style: TextStyle(color: Colors.redAccent)),
                      onTap: () {
                        Navigator.pop(ctx);
                        _setSleepTimer(null);
                      },
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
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

  void _toggleShuffle() {
    final next = !_shuffle;
    setState(() => _shuffle = next);
    (_audioHandler as GolhaAudioHandler).setShuffle(next);
    _showMessage(next ? 'پخش تصادفی روشن شد.' : 'پخش تصادفی خاموش شد.');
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
    final list = _tracks.where((track) {
      if (_onlyFavorites && !_favoriteIds.contains(track.id)) {
        return false;
      }
      if (q.isEmpty) return true;
      return track.title.toLowerCase().contains(q) ||
          track.description.toLowerCase().contains(q) ||
          track.sourceBadge.toLowerCase().contains(q);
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

        void handlePlayTap() {
          if (showPause) {
            handler.pause();
          } else if (isCurrentTrack && state?.processingState == AudioProcessingState.ready) {
            handler.play();
          } else {
            handler.playTrack(track);
          }
        }

        return InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: handlePlayTap,
          child: Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.fromLTRB(10, 12, 12, 8),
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
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: const Color(0xFF063B3A),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        track.isCustom ? Icons.audiotrack : Icons.music_note,
                        color: const Color(0xFFE5B84B),
                        size: 19,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  track.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13.5,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF063B3A),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: Colors.white24, width: 0.6),
                                ),
                                child: Text(
                                  track.sourceBadge,
                                  style: const TextStyle(color: Color(0xFFE5B84B), fontSize: 9.5),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            track.description,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white70, fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                    if (track.isCustom)
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                        padding: EdgeInsets.zero,
                        tooltip: 'حذف از لیست',
                        icon: const Icon(
                          Icons.delete_outline,
                          color: Colors.white70,
                          size: 20,
                        ),
                        onPressed: () => _removeCustomTrack(track),
                      ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                      padding: EdgeInsets.zero,
                      tooltip: 'علاقه‌مندی',
                      icon: Icon(
                        isFav ? Icons.star : Icons.star_border,
                        color: const Color(0xFFE5B84B),
                        size: 21,
                      ),
                      onPressed: () => _toggleFavorite(track.id),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                      padding: EdgeInsets.zero,
                      icon: Icon(
                        showPause ? Icons.pause : Icons.play_arrow,
                        color: const Color(0xFFE5B84B),
                        size: 23,
                      ),
                      onPressed: handlePlayTap,
                    ),
                  ],
                ),
                if (isCurrentTrack) ...[
                  const SizedBox(height: 4),
                  _buildProgressBar(handler),
                ],
              ],
            ),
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
              padding: const EdgeInsets.only(top: 6, bottom: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(
                      children: [
                        const Icon(Icons.equalizer, color: Color(0xFFE5B84B), size: 19),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                activeTrack.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                              Text(
                                activeTrack.description,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white70, fontSize: 10),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                          padding: EdgeInsets.zero,
                          tooltip: 'پخش تصادفی',
                          icon: Icon(
                            Icons.shuffle,
                            size: 18,
                            color: _shuffle ? const Color(0xFFE5B84B) : Colors.white54,
                          ),
                          onPressed: _toggleShuffle,
                        ),
                        StreamBuilder<LoopMode>(
                          stream: handler.loopModeStream,
                          builder: (context, loopSnap) {
                            final mode = loopSnap.data ?? LoopMode.off;
                            final icon = switch (mode) {
                              LoopMode.one => Icons.repeat_one,
                              LoopMode.all => Icons.repeat,
                              LoopMode.off => Icons.repeat,
                            };
                            final active = mode != LoopMode.off;
                            return IconButton(
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                              padding: EdgeInsets.zero,
                              tooltip: mode == LoopMode.one
                                  ? 'تکرار یک قطعه'
                                  : (mode == LoopMode.all ? 'تکرار کل لیست' : 'تکرار خاموش'),
                              icon: Icon(
                                icon,
                                size: 18,
                                color: active ? const Color(0xFFE5B84B) : Colors.white54,
                              ),
                              onPressed: handler.cycleLoopMode,
                            );
                          },
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                          padding: EdgeInsets.zero,
                          tooltip: 'برنامه قبلی',
                          icon: const Icon(Icons.skip_previous, size: 20, color: Color(0xFFE5B84B)),
                          onPressed: handler.skipToPrevious,
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            isPlaying ? Icons.pause : Icons.play_arrow,
                            size: 22,
                            color: const Color(0xFFE5B84B),
                          ),
                          onPressed: () => isPlaying ? handler.pause() : handler.play(),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                          padding: EdgeInsets.zero,
                          tooltip: 'برنامه بعدی',
                          icon: const Icon(Icons.skip_next, size: 20, color: Color(0xFFE5B84B)),
                          onPressed: handler.skipToNext,
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                          padding: EdgeInsets.zero,
                          icon: const Icon(Icons.stop, size: 18, color: Color(0xFFE5B84B)),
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

  Widget _buildSearchAndFilterBar(int visibleCount) {
    GolhaTrack? lastTrack;
    if (_lastPlayedTrackId != null) {
      for (final t in _tracks) {
        if (t.id == _lastPlayedTrackId) {
          lastTrack = t;
          break;
        }
      }
    }
    final showResume = lastTrack != null &&
        (_audioHandler as GolhaAudioHandler).currentTrack?.id != lastTrack.id;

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
                'مرتب‌سازی: $_sortLabel • $visibleCount برنامه',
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
          if (showResume) ...[
            const Divider(color: Colors.white12, height: 8),
            Row(
              children: [
                const Icon(Icons.history, color: Color(0xFFE5B84B), size: 18),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'آخرین پخش: ${lastTrack.title} (${_formatDuration(Duration(seconds: _lastPlayedSeconds))})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 11.5),
                  ),
                ),
                TextButton(
                  onPressed: _resumeLastPlayback,
                  child: const Text(
                    'ادامه پخش',
                    style: TextStyle(color: Color(0xFFE5B84B), fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tracks = _filteredTracks;
    final hasActiveFilter = _query.trim().isNotEmpty || _onlyFavorites || _sortMode != GolhaSortMode.defaultOrder;

    return MaterialApp(
      scaffoldMessengerKey: _messengerKey,
      debugShowCheckedModeBanner: false,
      home: Builder(
        builder: (innerContext) => Directionality(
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
              actions: [
                IconButton(
                  tooltip: 'افزودن برنامه یا لینک جدید',
                  icon: const Icon(Icons.add_circle_outline, color: Color(0xFFE5B84B)),
                  onPressed: () => _showAddTrackDialog(innerContext),
                ),
                IconButton(
                  tooltip: 'افزودن فایل صوتی از گوشی',
                  icon: const Icon(Icons.folder_open, color: Color(0xFFE5B84B)),
                  onPressed: _pickLocalAudioFiles,
                ),
                if (_sleepMinutesRemaining != null)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Text(
                        '${_sleepMinutesRemaining}m',
                        style: const TextStyle(
                          color: Color(0xFFE5B84B),
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                IconButton(
                  tooltip: 'تایمر خواب',
                  icon: Icon(
                    _sleepMinutesRemaining != null ? Icons.bedtime : Icons.bedtime_outlined,
                    color: const Color(0xFFE5B84B),
                  ),
                  onPressed: () => _showSleepTimerSheet(innerContext),
                ),
              ],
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
                _buildSearchAndFilterBar(tracks.length),
                if (tracks.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Column(
                      children: [
                        const Text(
                          'برنامه‌ای با این مشخصات پیدا نشد.',
                          style: TextStyle(color: Colors.white70),
                        ),
                        if (hasActiveFilter) ...[
                          const SizedBox(height: 10),
                          TextButton.icon(
                            onPressed: _resetFilters,
                            icon: const Icon(Icons.refresh, color: Color(0xFFE5B84B), size: 18),
                            label: const Text(
                              'بازنشانی فیلترها',
                              style: TextStyle(color: Color(0xFFE5B84B)),
                            ),
                          ),
                        ],
                      ],
                    ),
                  )
                else
                  ...tracks.map(_buildTrackCard),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
