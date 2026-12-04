import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

late GolhaAudioHandler audioHandler;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  audioHandler = await AudioService.init(
    builder: () => GolhaAudioHandler(),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'ir.golha.archive.channel.audio',
      androidNotificationChannelName: 'پخش موسیقی سنتی گل‌ها',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: false,
    ),
  );

  runApp(const GolhaArchiveApp());
}

class GolhaEpisode {
  final String id;
  final String category;
  final String title;
  final String dastgah;
  final String artists;
  final String poet;
  final Duration duration;
  final String audioUrl;
  bool isFavorite;

  GolhaEpisode({
    required this.id,
    required this.category,
    required this.title,
    required this.dastgah,
    required this.artists,
    required this.poet,
    required this.duration,
    required this.audioUrl,
    this.isFavorite = false,
  });
}

class GolhaAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer _player = AudioPlayer();

  AudioPlayer get player => _player;

  GolhaAudioHandler() {
    _player.playbackEventStream.map(_transformEvent).pipe(playbackState);
  }

  Future<void> playEpisode(GolhaEpisode episode) async {
    mediaItem.add(
      MediaItem(
        id: episode.id,
        title: '${episode.title} • ${episode.dastgah}',
        artist: episode.artists,
        album: episode.category,
        duration: episode.duration,
      ),
    );

    await _player.setUrl(episode.audioUrl);
    await _player.play();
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
    await super.stop();
  }

  PlaybackState _transformEvent(PlaybackEvent event) {
    return PlaybackState(
      controls: [
        MediaControl.rewind,
        _player.playing ? MediaControl.pause : MediaControl.play,
        MediaControl.fastForward,
        MediaControl.stop,
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
      },
      androidCompactActionIndices: const [0, 1, 2],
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
      queueIndex: event.currentIndex,
    );
  }
}

String formatDuration(Duration d) {
  final totalSeconds = d.inSeconds < 0 ? 0 : d.inSeconds;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;

  if (hours > 0) {
    return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }
  return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
}

class GolhaArchiveApp extends StatelessWidget {
  const GolhaArchiveApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'گنجینه گل‌ها و موسیقی سنتی',
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF6D4C41),
        brightness: Brightness.light,
      ),
      home: const ArchiveHomeScreen(),
    );
  }
}

class ArchiveHomeScreen extends StatefulWidget {
  const ArchiveHomeScreen({super.key});

  @override
  State<ArchiveHomeScreen> createState() => _ArchiveHomeScreenState();
}

class _ArchiveHomeScreenState extends State<ArchiveHomeScreen> {
  static const String _favoritesKey = 'favorite_episode_ids';

  String selectedCategory = 'همه';
  String searchQuery = '';
  GolhaEpisode? activeEpisode;
  double? _draggingSeconds;

  final List<String> categories = [
    'همه',
    'گل‌های جاویدان',
    'گل‌های رنگارنگ',
    'برگ سبز',
    'یک شاخه گل',
    'گل‌های صحرایی',
    'سایر برنامه‌ها',
  ];

  final List<GolhaEpisode> episodes = [
    GolhaEpisode(
      id: 'gj_120',
      category: 'گل‌های جاویدان',
      title: 'گل‌های جاویدان ۱۲۰',
      dastgah: 'ماهور',
      artists: 'بنان، شهناز، محجوبی',
      poet: 'رهی معیری',
      duration: const Duration(minutes: 30, seconds: 40),
      audioUrl: 'https://example.com/audio/golhaye_javidan_120.mp3',
    ),
    GolhaEpisode(
      id: 'gr_245',
      category: 'گل‌های رنگارنگ',
      title: 'گل‌های رنگارنگ ۲۴۵',
      dastgah: 'همایون',
      artists: 'مرضیه، یاحقی، بدیعی',
      poet: 'حافظ',
      duration: const Duration(minutes: 27, seconds: 0),
      audioUrl: 'https://example.com/audio/golhaye_rangarang_245.mp3',
    ),
    GolhaEpisode(
      id: 'bs_310',
      category: 'برگ سبز',
      title: 'برگ سبز ۳۱۰',
      dastgah: 'سه‌گاه',
      artists: 'شجریان، پایور',
      poet: 'سعدی',
      duration: const Duration(minutes: 24, seconds: 50),
      audioUrl: 'https://example.com/audio/barg_e_sabz_310.mp3',
    ),
    GolhaEpisode(
      id: 'ys_088',
      category: 'یک شاخه گل',
      title: 'یک شاخه گل ۸۸',
      dastgah: 'شور',
      artists: 'ادیب خوانساری، کسایی',
      poet: 'مولانا',
      duration: const Duration(minutes: 16, seconds: 0),
      audioUrl: 'https://example.com/audio/yek_shakhe_gol_088.mp3',
    ),
    GolhaEpisode(
      id: 'gs_042',
      category: 'گل‌های صحرایی',
      title: 'گل‌های صحرایی ۴۲',
      dastgah: 'دشتی',
      artists: 'سیما بینا، گروه محلی',
      poet: 'ترانه‌های بومی',
      duration: const Duration(minutes: 21, seconds: 20),
      audioUrl: 'https://example.com/audio/golhaye_sahrayi_042.mp3',
    ),
  ];

  @override
  void initState() {
    super.initState();
    _loadFavorites();
  }

  Future<void> _loadFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    final savedIds = prefs.getStringList(_favoritesKey) ?? [];
    if (!mounted) return;
    setState(() {
      for (final ep in episodes) {
        ep.isFavorite = savedIds.contains(ep.id);
      }
    });
  }

  Future<void> _toggleFavorite(GolhaEpisode episode) async {
    setState(() {
      episode.isFavorite = !episode.isFavorite;
    });
    final prefs = await SharedPreferences.getInstance();
    final favIds =
        episodes.where((ep) => ep.isFavorite).map((ep) => ep.id).toList();
    await prefs.setStringList(_favoritesKey, favIds);
  }

  @override
  Widget build(BuildContext context) {
    final filtered = episodes.where((ep) {
      final matchesCat =
          selectedCategory == 'همه' || ep.category == selectedCategory;
      final q = searchQuery.trim();
      final matchesQuery = q.isEmpty ||
          ep.title.contains(q) ||
          ep.artists.contains(q) ||
          ep.dastgah.contains(q) ||
          ep.poet.contains(q);
      return matchesCat && matchesQuery;
    }).toList();

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('گنجینه گل‌ها و موسیقی سنتی'),
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                decoration: InputDecoration(
                  hintText: 'جستجو بر اساس برنامه، هنرمند، دستگاه یا شاعر...',
                  prefixIcon: const Icon(Icons.search),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onChanged: (val) => setState(() => searchQuery = val),
              ),
            ),
            SizedBox(
              height: 44,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                scrollDirection: Axis.horizontal,
                itemCount: categories.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final cat = categories[index];
                  final isSelected = cat == selectedCategory;
                  return ChoiceChip(
                    label: Text(cat),
                    selected: isSelected,
                    onSelected: (_) => setState(() => selectedCategory = cat),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: filtered.length,
                itemBuilder: (context, index) {
                  final ep = filtered[index];
                  return Card(
                    margin:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: ListTile(
                      title: Text('${ep.title} • دستگاه ${ep.dastgah}'),
                      subtitle:
                          Text('هنرمندان: ${ep.artists} | شاعر: ${ep.poet}'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(formatDuration(ep.duration)),
                          IconButton(
                            icon: Icon(
                              ep.isFavorite
                                  ? Icons.favorite
                                  : Icons.favorite_border,
                            ),
                            onPressed: () => _toggleFavorite(ep),
                          ),
                        ],
                      ),
                      onTap: () async {
                        setState(() {
                          activeEpisode = ep;
                          _draggingSeconds = null;
                        });
                        await audioHandler.playEpisode(ep);
                      },
                    ),
                  );
                },
              ),
            ),
            if (activeEpisode != null) _buildMiniPlayer(context, activeEpisode!),
          ],
        ),
      ),
    );
  }

  Widget _buildMiniPlayer(BuildContext context, GolhaEpisode episode) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          StreamBuilder<PlaybackState>(
            stream: audioHandler.playbackState,
            builder: (context, snapshot) {
              final playing = snapshot.data?.playing ?? false;
              return Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          episode.title,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        Text(
                          '${episode.artists} (${episode.dastgah})',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      playing
                          ? Icons.pause_circle_filled
                          : Icons.play_circle_filled,
                    ),
                    iconSize: 38,
                    onPressed: () async {
                      if (playing) {
                        await audioHandler.pause();
                      } else {
                        await audioHandler.play();
                      }
                    },
                  ),
                ],
              );
            },
          ),
          StreamBuilder<Duration>(
            stream: audioHandler.player.positionStream,
            builder: (context, posSnapshot) {
              final totalDuration =
                  audioHandler.player.duration ?? episode.duration;
              final totalSeconds =
                  totalDuration.inSeconds > 0 ? totalDuration.inSeconds : 1;
              final currentPos = posSnapshot.data ?? Duration.zero;
              final currentSeconds = (_draggingSeconds ??
                      currentPos.inSeconds.clamp(0, totalSeconds).toDouble())
                  .clamp(0.0, totalSeconds.toDouble());

              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Slider(
                    value: currentSeconds,
                    min: 0,
                    max: totalSeconds.toDouble(),
                    onChanged: (val) {
                      setState(() => _draggingSeconds = val);
                    },
                    onChangeEnd: (val) async {
                      final target = Duration(seconds: val.round());
                      setState(() => _draggingSeconds = null);
                      await audioHandler.seek(target);
                    },
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        formatDuration(Duration(seconds: currentSeconds.round())),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      Text(
                        formatDuration(totalDuration),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
