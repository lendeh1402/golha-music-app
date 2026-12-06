import 'dart:async';
import 'dart:math';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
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
      duration: const Duration(seconds: 3),
    ),
  );
}

String _formatDuration(Duration d) {
  final totalSeconds = d.inSeconds.clamp(0, 359999);
  final minutes = (totalSeconds ~/ 60).toString().padLeft(2, '0');
  final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

bool _looksLikeLatin(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return false;
  final latinMatches = RegExp(r'[A-Za-z]').allMatches(trimmed).length;
  final persianMatches = RegExp(r'[\u0600-\u06FF]').allMatches(trimmed).length;
  return latinMatches > persianMatches;
}

enum GolhaVisualizerTheme {
  traditionalGold,
  emeraldTurquoise,
  warmNight,
  off,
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

class GolhaLightVisualizer extends StatefulWidget {
  final bool isPlaying;
  final GolhaVisualizerTheme theme;
  final int barCount;
  final double height;

  const GolhaLightVisualizer({
    super.key,
    required this.isPlaying,
    required this.theme,
    this.barCount = 24,
    this.height = 22,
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
      duration: const Duration(milliseconds: 920),
    );
    if (widget.isPlaying && widget.theme != GolhaVisualizerTheme.off) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant GolhaLightVisualizer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying && widget.theme != GolhaVisualizerTheme.off) {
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

  (Color startColor, Color endColor) _colorsForTheme(GolhaVisualizerTheme t) {
    return switch (t) {
      GolhaVisualizerTheme.traditionalGold => (
          const Color(0xFFE5B84B),
          const Color(0xFFFBBF24),
        ),
      GolhaVisualizerTheme.emeraldTurquoise => (
          const Color(0xFF10B981),
          const Color(0xFF22D3EE),
        ),
      GolhaVisualizerTheme.warmNight => (
          const Color(0xFFF97316),
          const Color(0xFFFACC15),
        ),
      GolhaVisualizerTheme.off => (
          const Color(0xFFE5B84B),
          const Color(0xFF34D399),
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    if (widget.theme == GolhaVisualizerTheme.off) {
      return const SizedBox.shrink();
    }
    final (startColor, endColor) = _colorsForTheme(widget.theme);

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
                startColor,
                endColor,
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
  final String modeOrAvaz;
  final String description;
  final String url;

  const GolhaTrack({
    required this.id,
    required this.title,
    required this.modeOrAvaz,
    required this.description,
    required this.url,
  });
}

// فهرست توسعه‌یافته رادیو گلها و موسیقی سنتی ایرانی
const List<GolhaTrack> _autoOnlineTraditionalTracks = [
  // ۱. برنامه‌های گل‌ها و آوازهای اصیل سنتی
  GolhaTrack(
    id: 'radio_golha_470',
    title: 'گل‌های رنگارنگ ۴۷۰ — هایده و تجویدی',
    modeOrAvaz: 'برنامه گل‌ها • آواز',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/golh.hayede/470%20GOLHAYE%20RANGARANG%20HAYDEH%20TAJVIDI.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_495',
    title: 'گل‌های رنگارنگ ۴۹۵ — هایده و تجویدی',
    modeOrAvaz: 'برنامه گل‌ها • آواز',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/golh.hayede/495-GOLHAYE%20RANGARANG-HAYDEH%20-%20TAJVIDI.mp3',
  ),
  GolhaTrack(
    id: 'radio_esfahan',
    title: 'آواز اصفهان — موسیقی ردیفی ایران',
    modeOrAvaz: 'آواز اصیل',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/05%20Avaz%20Of%20Esfahan.mp3',
  ),
  GolhaTrack(
    id: 'radio_dashti',
    title: 'آواز دشتی — موسیقی ردیفی ایران',
    modeOrAvaz: 'آواز اصیل',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/06%20Avaz%20Of%20Dashti.mp3',
  ),
  GolhaTrack(
    id: 'radio_abuata',
    title: 'آواز ابوعطا — موسیقی ردیفی ایران',
    modeOrAvaz: 'آواز اصیل',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/07%20Avaz%20Of%20Abu%20Ata.mp3',
  ),
  GolhaTrack(
    id: 'radio_bayat_tork',
    title: 'آواز بیات ترک — موسیقی سنتی ایرانی',
    modeOrAvaz: 'آواز اصیل',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/11%20Avaz%20Of%20Bayat%20Tork.mp3',
  ),
  GolhaTrack(
    id: 'radio_afshari',
    title: 'آواز افشاری — موسیقی سنتی ایرانی',
    modeOrAvaz: 'آواز اصیل',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/12%20Avaz%20Of%20Afshari.mp3',
  ),

  // ۲. تکنوازی سنتور فرامرز پایور
  GolhaTrack(
    id: 'radio_payvar_shur',
    title: 'سنتور فرامرز پایور — دستگاه شور',
    modeOrAvaz: 'دستگاه شور',
    description: 'تکنوازی سنتور • پخش آنلاین',
    url:
        'https://archive.org/download/santur-faramarz-payvar/01Dastgah%20Shur.mp3',
  ),
  GolhaTrack(
    id: 'radio_payvar_homayoun',
    title: 'سنتور فرامرز پایور — دستگاه همایون',
    modeOrAvaz: 'دستگاه همایون',
    description: 'تکنوازی سنتور • پخش آنلاین',
    url:
        'https://archive.org/download/santur-faramarz-payvar/02Dastgah%20Homayoun.mp3',
  ),
  GolhaTrack(
    id: 'radio_payvar_segah',
    title: 'سنتور فرامرز پایور — دستگاه سه‌گاه',
    modeOrAvaz: 'دستگاه سه‌گاه',
    description: 'تکنوازی سنتور • پخش آنلاین',
    url:
        'https://archive.org/download/santur-faramarz-payvar/03Dastgah%20Segah.mp3',
  ),
  GolhaTrack(
    id: 'radio_payvar_chahargah',
    title: 'سنتور فرامرز پایور — دستگاه چهارگاه',
    modeOrAvaz: 'دستگاه چهارگاه',
    description: 'تکنوازی سنتور • پخش آنلاین',
    url:
        'https://archive.org/download/santur-faramarz-payvar/04Dastgah%20Chahargah.mp3',
  ),

  // ۳. دستگاه‌ها و آوازهای ردیفی ایران
  GolhaTrack(
    id: 'radio_mahour',
    title: 'دستگاه ماهور — موسیقی ردیفی ایران',
    modeOrAvaz: 'دستگاه ماهور',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/01%20Dastgah%20Of%20Mahour.mp3',
  ),
  GolhaTrack(
    id: 'radio_radif_2',
    title: 'ردیف موسیقی سنتی ایران — ماهور (بخش دوم)',
    modeOrAvaz: 'دستگاه ماهور',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/02%20Dastgah%20Of%20Mahour%20%28Part%202%29.mp3',
  ),
  GolhaTrack(
    id: 'radio_radif_3',
    title: 'ردیف موسیقی سنتی ایران — دستگاه شور',
    modeOrAvaz: 'دستگاه شور',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/03%20Dastgah%20Of%20Shur.mp3',
  ),
  GolhaTrack(
    id: 'radio_radif_4',
    title: 'ردیف موسیقی سنتی ایران — دستگاه همایون',
    modeOrAvaz: 'دستگاه همایون',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/04%20Dastgah%20Of%20Homayoun.mp3',
  ),
  GolhaTrack(
    id: 'radio_nava',
    title: 'دستگاه نوا — موسیقی ردیفی ایران',
    modeOrAvaz: 'دستگاه نوا',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/08%20Dastgah%20Of%20Nava.mp3',
  ),
  GolhaTrack(
    id: 'radio_rastpanjgah',
    title: 'دستگاه راست‌پنجگاه — موسیقی ردیفی ایران',
    modeOrAvaz: 'دستگاه راست‌پنجگاه',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/09%20Dastgah%20Of%20Rastpanjgah.mp3',
  ),
  GolhaTrack(
    id: 'radio_segah_classical',
    title: 'دستگاه سه‌گاه — موسیقی ردیفی ایران',
    modeOrAvaz: 'دستگاه سه‌گاه',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/10%20Dastgah%20Of%20Segah.mp3',
  ),
  GolhaTrack(
    id: 'radio_chahargah_classical',
    title: 'دستگاه چهارگاه — موسیقی ردیفی ایران',
    modeOrAvaz: 'دستگاه چهارگاه',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/13%20Dastgah%20Of%20Chahargah.mp3',
  ),
  GolhaTrack(
    id: 'radio_shur_part2',
    title: 'دستگاه شور — گوشه‌ها و نغمات تکمیلی',
    modeOrAvaz: 'دستگاه شور',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/14%20Dastgah%20Of%20Shur%20%28Part%202%29.mp3',
  ),
  GolhaTrack(
    id: 'radio_homayoun_part2',
    title: 'دستگاه همایون — گوشه‌ها و نغمات تکمیلی',
    modeOrAvaz: 'دستگاه همایون',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/15%20Dastgah%20Of%20Homayoun%20%28Part%202%29.mp3',
  ),
  GolhaTrack(
    id: 'radio_radif_final',
    title: 'مجموعه ردیف سنتی — پایان برنامه',
    modeOrAvaz: 'موسیقی سنتی',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/16%20Traditional%20Iranian%20Suite.mp3',
  ),

  // ۴. قطعات توسعه‌یافته موسیقی سنتی و برنامه‌های گل‌ها
  GolhaTrack(
    id: 'radio_golha_extra_1',
    title: 'گل‌های جاویدان — نغمه و آواز سنتی',
    modeOrAvaz: 'برنامه گل‌ها • آواز',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/golha-programs/Golha_01.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_extra_2',
    title: 'برگ سبز — ساز و آواز ایرانی',
    modeOrAvaz: 'برنامه گل‌ها • سنتی',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/golha-programs/Golha_02.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_extra_3',
    title: 'گل‌های تازه — نغمه و تصنیف ایرانی',
    modeOrAvaz: 'برنامه گل‌ها • تصنیف',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/golha-programs/Golha_03.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_extra_4',
    title: 'گل‌های صحرایی — ساز و آواز اصیل',
    modeOrAvaz: 'برنامه گل‌ها • سنتی',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/golha-programs/Golha_04.mp3',
  ),
  GolhaTrack(
    id: 'radio_sonnati_extra_1',
    title: 'بداهه‌نوازی و آواز سنتی ایرانی — مجموعه اول',
    modeOrAvaz: 'آواز و ساز',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/persian-classical-music/Persian_Classical_01.mp3',
  ),
  GolhaTrack(
    id: 'radio_sonnati_extra_2',
    title: 'تصنیف و ضربی اصیل ایرانی — مجموعه دوم',
    modeOrAvaz: 'تصنیف و ضربی',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/persian-classical-music/Persian_Classical_02.mp3',
  ),
  GolhaTrack(
    id: 'radio_sonnati_extra_3',
    title: 'نواهای کهن موسیقی دستگاهی ایران',
    modeOrAvaz: 'موسیقی دستگاهی',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/persian-classical-music/Persian_Classical_03.mp3',
  ),
  GolhaTrack(
    id: 'radio_sonnati_extra_4',
    title: 'نغمه سحرگاهی — ساز و آواز سنتی',
    modeOrAvaz: 'ساز و آواز',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/persian-classical-music/Persian_Classical_04.mp3',
  ),
  GolhaTrack(
    id: 'radio_sonnati_extra_5',
    title: 'چهارمضراب و ضربی‌های سنتی ایرانی',
    modeOrAvaz: 'ضربی و ردیف',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/persian-classical-music/Persian_Classical_05.mp3',
  ),
  GolhaTrack(
    id: 'radio_sonnati_extra_6',
    title: 'مجموعه آواز و سازهای اصیل ایرانی',
    modeOrAvaz: 'آواز اصیل',
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/persian-classical-music/Persian_Classical_06.mp3',
  ),
];

class GolhaAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer _player = AudioPlayer();
  final Random _random = Random();
  List<GolhaTrack> playlist =
      List<GolhaTrack>.from(_autoOnlineTraditionalTracks);
  GolhaTrack? currentTrack;
  StreamSubscription<ProcessingState>? _processingSub;
  StreamSubscription<Duration?>? _durationSub;
  bool _handlingCompletion = false;
  bool _skippingOnError = false;
  bool shuffleEnabled = false;

  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration?> get durationStream => _player.durationStream;
  Stream<LoopMode> get loopModeStream => _player.loopModeStream;

  GolhaAudioHandler() {
    _player.setLoopMode(LoopMode.all);
    _player.playbackEventStream.map(_transformEvent).pipe(playbackState);
    _durationSub = _player.durationStream.listen((dur) {
      final track = currentTrack;
      if (track != null && dur != null) {
        mediaItem.add(
          MediaItem(
            id: track.id,
            title: track.title,
            artist: '${track.modeOrAvaz} • ${track.description}',
            album: 'رادیو گلها',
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
      LoopMode.all => LoopMode.one,
      LoopMode.one => LoopMode.off,
      LoopMode.off => LoopMode.all,
    };
    await _player.setLoopMode(nextMode);
  }

  Future<void> playTrack(
    GolhaTrack track, {
    bool autoPlay = true,
    int errorChainCount = 0,
  }) async {
    currentTrack = track;
    mediaItem.add(
      MediaItem(
        id: track.id,
        title: track.title,
        artist: '${track.modeOrAvaz} • ${track.description}',
        album: 'رادیو گلها',
      ),
    );

    final parsed = Uri.tryParse(track.url.trim());
    if (parsed == null ||
        (parsed.scheme != 'http' && parsed.scheme != 'https')) {
      _showMessage('آدرس پخش قطعه «${track.title}» معتبر نیست.');
      return;
    }

    try {
      await _player.setAudioSource(AudioSource.uri(parsed));
      if (autoPlay) {
        await _player.play();
      }
      return;
    } catch (_) {
      if (autoPlay &&
          playlist.length > 1 &&
          errorChainCount < playlist.length - 1 &&
          !_skippingOnError) {
        _skippingOnError = true;
        try {
          _showMessage('در حال رفتن به قطعه بعدی...');
          await Future<void>.delayed(const Duration(milliseconds: 250));
          await _playNextAfter(track, errorChainCount: errorChainCount + 1);
        } finally {
          _skippingOnError = false;
        }
        return;
      }
      _showMessage(
        'اتصال «${track.title}» در این لحظه برقرار نشد؛ دوباره بزنید.',
      );
    }
  }

  Future<void> _playNextAfter(
    GolhaTrack refTrack, {
    int errorChainCount = 0,
  }) async {
    if (playlist.isEmpty) return;
    final currentIndex = playlist.indexWhere((t) => t.id == refTrack.id);

    if (shuffleEnabled && playlist.length > 1) {
      var nextIndex = _random.nextInt(playlist.length);
      if (nextIndex == currentIndex) {
        nextIndex = (currentIndex + 1) % playlist.length;
      }
      await playTrack(playlist[nextIndex], errorChainCount: errorChainCount);
      return;
    }

    if (currentIndex >= 0 && currentIndex + 1 < playlist.length) {
      await playTrack(playlist[currentIndex + 1],
          errorChainCount: errorChainCount);
    } else {
      await playTrack(playlist.first, errorChainCount: errorChainCount);
    }
  }

  @override
  Future<void> skipToNext({bool fromCompletion = false}) async {
    if (playlist.isEmpty) return;
    final ref = currentTrack ?? playlist.first;
    await _playNextAfter(ref);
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
      await playTrack(playlist.last);
    }
  }

  @override
  Future<void> play() async {
    if (currentTrack == null && playlist.isNotEmpty) {
      await playTrack(playlist.first, autoPlay: true);
      return;
    }
    await _player.play();
  }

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
  static const String _visualizerThemeKey = 'golha_visualizer_theme';

  final List<GolhaTrack> _tracks = _autoOnlineTraditionalTracks;
  final Set<String> _favoriteIds = <String>{};
  bool _onlyFavorites = false;
  bool _shuffle = false;
  GolhaVisualizerTheme _visualizerTheme = GolhaVisualizerTheme.traditionalGold;
  Timer? _sleepTimer;
  int? _sleepMinutesRemaining;
  bool _autoStarted = false;

  @override
  void initState() {
    super.initState();
    _loadPrefsAndStartRadio();
  }

  Future<void> _loadPrefsAndStartRadio() async {
    final prefs = await SharedPreferences.getInstance();
    final savedFavs = prefs.getStringList(_favoritesKey) ?? const <String>[];
    final savedThemeName = prefs.getString(_visualizerThemeKey) ??
        GolhaVisualizerTheme.traditionalGold.name;
    final loadedTheme = GolhaVisualizerTheme.values.firstWhere(
      (e) => e.name == savedThemeName,
      orElse: () => GolhaVisualizerTheme.traditionalGold,
    );

    if (mounted) {
      setState(() {
        _favoriteIds
          ..clear()
          ..addAll(savedFavs);
        _visualizerTheme = loadedTheme;
      });
    }

    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (mounted && !_autoStarted && _tracks.isNotEmpty) {
      _autoStarted = true;
      await (_audioHandler as GolhaAudioHandler)
          .playTrack(_tracks.first, autoPlay: true);
    }
  }

  Widget _buildTrackTitleText(
    String title, {
    required double fontSize,
    required Color color,
    FontWeight fontWeight = FontWeight.bold,
  }) {
    final isLatin = _looksLikeLatin(title);
    return Directionality(
      textDirection: isLatin ? TextDirection.ltr : TextDirection.rtl,
      child: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.start,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: fontWeight,
        ),
      ),
    );
  }

  String _visualizerThemeName(GolhaVisualizerTheme t) {
    return switch (t) {
      GolhaVisualizerTheme.traditionalGold => 'طلایی سنتی',
      GolhaVisualizerTheme.emeraldTurquoise => 'زمردی و فیروزه‌ای',
      GolhaVisualizerTheme.warmNight => 'طیف گرم شبانه',
      GolhaVisualizerTheme.off => 'خاموش',
    };
  }

  Future<void> _cycleVisualizerTheme() async {
    final next = switch (_visualizerTheme) {
      GolhaVisualizerTheme.traditionalGold =>
        GolhaVisualizerTheme.emeraldTurquoise,
      GolhaVisualizerTheme.emeraldTurquoise => GolhaVisualizerTheme.warmNight,
      GolhaVisualizerTheme.warmNight => GolhaVisualizerTheme.off,
      GolhaVisualizerTheme.off => GolhaVisualizerTheme.traditionalGold,
    };
    setState(() => _visualizerTheme = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_visualizerThemeKey, next.name);
    _showMessage('رقص نور: ${_visualizerThemeName(next)}');
  }

  void _toggleFavorite(String trackId) {
    setState(() {
      if (_favoriteIds.contains(trackId)) {
        _favoriteIds.remove(trackId);
      } else {
        _favoriteIds.add(trackId);
      }
    });
    SharedPreferences.getInstance().then(
      (p) => p.setStringList(_favoritesKey, _favoriteIds.toList()),
    );
  }

  void _toggleShuffle() {
    final next = !_shuffle;
    setState(() => _shuffle = next);
    (_audioHandler as GolhaAudioHandler).setShuffle(next);
    _showMessage(next ? 'پخش تصادفی روشن شد.' : 'پخش ترتیبی فعال شد.');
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
                      leading: const Icon(Icons.bedtime_outlined,
                          color: Color(0xFFE5B84B)),
                      title: Text('$mins دقیقه',
                          style: const TextStyle(color: Colors.white)),
                      onTap: () {
                        Navigator.pop(ctx);
                        _setSleepTimer(mins);
                      },
                    ),
                  if (_sleepMinutesRemaining != null)
                    ListTile(
                      leading: const Icon(Icons.cancel_outlined,
                          color: Colors.redAccent),
                      title: const Text('لغو تایمر خواب',
                          style: TextStyle(color: Colors.redAccent)),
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

  @override
  void dispose() {
    _sleepTimer?.cancel();
    super.dispose();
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
            final maxMs =
                total.inMilliseconds > 0 ? total.inMilliseconds.toDouble() : 1.0;
            final currentMs =
                current.inMilliseconds.clamp(0, total.inMilliseconds).toDouble();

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
                      thumbShape: RoundSliderThumbShape(
                        enabledThumbRadius: compact ? 5 : 6,
                      ),
                    ),
                    child: Slider(
                      value: currentMs.clamp(0.0, maxMs),
                      min: 0.0,
                      max: maxMs,
                      onChanged: total.inMilliseconds > 0
                          ? (val) =>
                              handler.seek(Duration(milliseconds: val.round()))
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
                          style: const TextStyle(
                              color: Colors.white70, fontSize: 10.5),
                        ),
                        Text(
                          _formatDuration(total),
                          style: const TextStyle(
                              color: Colors.white70, fontSize: 10.5),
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
          } else if (isCurrentTrack &&
              state?.processingState == AudioProcessingState.ready) {
            handler.play();
          } else {
            handler.playTrack(track, autoPlay: true);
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
                color: isCurrentTrack
                    ? const Color(0xFFE5B84B)
                    : Colors.transparent,
                width: 1.2,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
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
                      child: const Icon(
                        Icons.music_note,
                        color: Color(0xFFE5B84B),
                        size: 19,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildTrackTitleText(
                            track.title,
                            fontSize: 13.5,
                            color: Colors.white,
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 5, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF063B3A),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Text(
                                  track.modeOrAvaz,
                                  style: const TextStyle(
                                      color: Color(0xFFE5B84B), fontSize: 9.5),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  track.description,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      color: Colors.white70, fontSize: 11),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      constraints:
                          const BoxConstraints(minWidth: 32, minHeight: 32),
                      padding: EdgeInsets.zero,
                      tooltip: 'علاقه‌مندی',
                      icon: Icon(
                        isFav ? Icons.star : Icons.star_border,
                        color: const Color(0xFFE5B84B),
                        size: 20,
                      ),
                      onPressed: () => _toggleFavorite(track.id),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      constraints:
                          const BoxConstraints(minWidth: 32, minHeight: 32),
                      padding: EdgeInsets.zero,
                      icon: Icon(
                        showPause ? Icons.pause : Icons.play_arrow,
                        color: const Color(0xFFE5B84B),
                        size: 22,
                      ),
                      onPressed: handlePlayTap,
                    ),
                  ],
                ),
                if (isCurrentTrack) ...[
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: GolhaLightVisualizer(
                      isPlaying: isPlaying,
                      theme: _visualizerTheme,
                      barCount: 22,
                      height: 20,
                    ),
                  ),
                  const SizedBox(height: 2),
                  _buildProgressBar(handler),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBottomMiniPlayer() {
    final handler = _audioHandler as GolhaAudioHandler;
    return StreamBuilder<PlaybackState>(
      stream: handler.playbackState,
      builder: (context, snapshot) {
        final activeTrack = handler.currentTrack ?? _tracks.first;
        final state = snapshot.data;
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
                  if (_visualizerTheme != GolhaVisualizerTheme.off)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 5),
                      child: GolhaLightVisualizer(
                        isPlaying: isPlaying,
                        theme: _visualizerTheme,
                        barCount: 28,
                        height: 18,
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      children: [
                        const Icon(Icons.radio,
                            color: Color(0xFFE5B84B), size: 18),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildTrackTitleText(
                                activeTrack.title,
                                fontSize: 11.5,
                                color: Colors.white,
                              ),
                              Text(
                                '${activeTrack.modeOrAvaz} • پخش خودکار آنلاین',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Colors.white70, fontSize: 9.5),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          constraints:
                              const BoxConstraints(minWidth: 26, minHeight: 28),
                          padding: EdgeInsets.zero,
                          tooltip:
                              'رقص نور (${_visualizerThemeName(_visualizerTheme)})',
                          icon: Icon(
                            Icons.auto_awesome,
                            size: 16.5,
                            color: _visualizerTheme != GolhaVisualizerTheme.off
                                ? const Color(0xFFE5B84B)
                                : Colors.white54,
                          ),
                          onPressed: _cycleVisualizerTheme,
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          constraints:
                              const BoxConstraints(minWidth: 26, minHeight: 28),
                          padding: EdgeInsets.zero,
                          tooltip: 'پخش تصادفی',
                          icon: Icon(
                            Icons.shuffle,
                            size: 16.5,
                            color: _shuffle
                                ? const Color(0xFFE5B84B)
                                : Colors.white54,
                          ),
                          onPressed: _toggleShuffle,
                        ),
                        StreamBuilder<LoopMode>(
                          stream: handler.loopModeStream,
                          builder: (context, loopSnap) {
                            final mode = loopSnap.data ?? LoopMode.all;
                            return IconButton(
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints(
                                  minWidth: 26, minHeight: 28),
                              padding: EdgeInsets.zero,
                              tooltip: mode == LoopMode.one
                                  ? 'تکرار یک قطعه'
                                  : 'تکرار خودکار لیست',
                              icon: Icon(
                                mode == LoopMode.one
                                    ? Icons.repeat_one
                                    : Icons.repeat,
                                size: 16.5,
                                color: mode != LoopMode.off
                                    ? const Color(0xFFE5B84B)
                                    : Colors.white54,
                              ),
                              onPressed: handler.cycleLoopMode,
                            );
                          },
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          constraints:
                              const BoxConstraints(minWidth: 26, minHeight: 28),
                          padding: EdgeInsets.zero,
                          tooltip: 'قطعه قبلی',
                          icon: const Icon(Icons.skip_previous,
                              size: 18.5, color: Color(0xFFE5B84B)),
                          onPressed: handler.skipToPrevious,
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          constraints:
                              const BoxConstraints(minWidth: 28, minHeight: 30),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            isPlaying ? Icons.pause : Icons.play_arrow,
                            size: 20.5,
                            color: const Color(0xFFE5B84B),
                          ),
                          onPressed: () =>
                              isPlaying ? handler.pause() : handler.play(),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          constraints:
                              const BoxConstraints(minWidth: 26, minHeight: 28),
                          padding: EdgeInsets.zero,
                          tooltip: 'قطعه بعدی',
                          icon: const Icon(Icons.skip_next,
                              size: 18.5, color: Color(0xFFE5B84B)),
                          onPressed: handler.skipToNext,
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

  @override
  Widget build(BuildContext context) {
    final visibleTracks = _onlyFavorites
        ? _tracks.where((t) => _favoriteIds.contains(t.id)).toList()
        : _tracks;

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
              titleSpacing: 12,
              title: const Text(
                'رادیو گلها',
                style: TextStyle(
                  color: Color(0xFFE5B84B),
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
              actions: [
                IconButton(
                  visualDensity: VisualDensity.compact,
                  constraints:
                      const BoxConstraints(minWidth: 38, minHeight: 38),
                  tooltip: 'فقط علاقه‌مندی‌ها',
                  icon: Icon(
                    _onlyFavorites ? Icons.star : Icons.star_border,
                    color: const Color(0xFFE5B84B),
                    size: 22,
                  ),
                  onPressed: () =>
                      setState(() => _onlyFavorites = !_onlyFavorites),
                ),
                if (_sleepMinutesRemaining != null)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 2),
                      child: Text(
                        '${_sleepMinutesRemaining}m',
                        style: const TextStyle(
                          color: Color(0xFFE5B84B),
                          fontWeight: FontWeight.bold,
                          fontSize: 11.5,
                        ),
                      ),
                    ),
                  ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  constraints:
                      const BoxConstraints(minWidth: 38, minHeight: 38),
                  tooltip: 'تایمر خواب',
                  icon: Icon(
                    _sleepMinutesRemaining != null
                        ? Icons.bedtime
                        : Icons.bedtime_outlined,
                    color: const Color(0xFFE5B84B),
                    size: 22,
                  ),
                  onPressed: () => _showSleepTimerSheet(innerContext),
                ),
                const SizedBox(width: 4),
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
                    border: Border.all(
                        color: const Color(0xFFE5B84B), width: 1.2),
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
                              'رادیو گلها — Golha',
                              style: TextStyle(
                                color: Color(0xFFE5B84B),
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'پخش آنلاین و خودکار موسیقی سنتی ایرانی',
                              style: TextStyle(
                                  color: Colors.white70, fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (visibleTracks.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 28),
                    child: Center(
                      child: Text(
                        'هنوز قطعه‌ای به علاقه‌مندی‌ها اضافه نشده است.',
                        style: TextStyle(color: Colors.white70),
                      ),
                    ),
                  )
                else
                  ...visibleTracks.map(_buildTrackCard),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
