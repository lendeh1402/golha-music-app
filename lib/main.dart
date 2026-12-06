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

bool _looksLikeLatin(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return false;
  final latinMatches = RegExp(r'[A-Za-z]').allMatches(trimmed).length;
  final persianMatches = RegExp(r'[\u0600-\u06FF]').allMatches(trimmed).length;
  return latinMatches > persianMatches;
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

enum GolhaVisualizerTheme {
  traditionalGold,
  emeraldTurquoise,
  warmNight,
  off,
}

const List<String> _availableGolhaTags = <String>[
  'گل‌ها',
  'دستگاهی',
  'آوازی',
  'سنتی',
  'شبانه',
];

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
  final String modeOrAvaz;
  final String description;
  final String note;
  final List<String> tags;
  final String? assetPath;
  final String? filePath;
  final String? url;
  final List<double> notesHz;
  final bool isCustom;

  const GolhaTrack({
    required this.id,
    required this.title,
    this.modeOrAvaz = 'دستگاه شور',
    required this.description,
    this.note = '',
    this.tags = const <String>['گل‌ها', 'سنتی'],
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
    String? modeOrAvaz,
    String? description,
    String? note,
    List<String>? tags,
    String? assetPath,
    String? filePath,
    String? url,
    List<double>? notesHz,
    bool? isCustom,
  }) {
    return GolhaTrack(
      id: id ?? this.id,
      title: title ?? this.title,
      modeOrAvaz: modeOrAvaz ?? this.modeOrAvaz,
      description: description ?? this.description,
      note: note ?? this.note,
      tags: tags ?? this.tags,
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
      'modeOrAvaz': modeOrAvaz,
      'description': description,
      'note': note,
      'tags': tags,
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
    final rawTags = map['tags'];
    final parsedTags = rawTags is List
        ? rawTags
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList()
        : const <String>['سنتی'];
    return GolhaTrack(
      id: (map['id'] as String?) ??
          'cloud_${DateTime.now().millisecondsSinceEpoch}',
      title: (map['title'] as String?) ?? 'برنامه گل‌ها',
      modeOrAvaz: (map['modeOrAvaz'] as String?) ?? 'موسیقی سنتی',
      description: (map['description'] as String?) ?? 'برنامه ابری گلها',
      note: (map['note'] as String?) ?? '',
      tags: parsedTags.isEmpty ? const <String>['سنتی'] : parsedTags,
      filePath: map['filePath'] as String?,
      url: map['url'] as String?,
      notesHz: notes,
      isCustom: true,
    );
  }
}

// لینک‌های ثابت موسیقی مستقیم را اینجا وارد کنید
const List<GolhaTrack> _fixedStreamTracks = [
  GolhaTrack(
    id: 'fixed_stream_1',
    title: 'قطعه ثابت اول — شور',
    modeOrAvaz: 'دستگاه شور',
    description: 'پخش مستقیم از لینک ثابت',
    note: 'ثابت در کد برنامه',
    tags: ['گل‌ها', 'دستگاهی', 'سنتی'],
    url: 'https://example.com/music/shur-01.mp3',
    notesHz: [293.66, 329.63, 369.99, 440.0],
  ),
  GolhaTrack(
    id: 'fixed_stream_2',
    title: 'قطعه ثابت دوم — همایون',
    modeOrAvaz: 'آواز همایون',
    description: 'پخش مستقیم از لینک ثابت',
    note: 'ثابت در کد برنامه',
    tags: ['گل‌ها', 'آوازی', 'سنتی'],
    url: 'https://example.com/music/homayoun-02.mp3',
    notesHz: [329.63, 392.0, 440.0, 493.88],
  ),
];

const List<GolhaTrack> _initialGolhaTracks = [
  GolhaTrack(
    id: 'golha_1',
    title: 'برنامه گل‌ها — شماره ۱',
    modeOrAvaz: 'دستگاه شور',
    description: 'درآمد شور و تکنوازی سنتور • نغمه یا فایل داخلی',
    note: 'مناسب شنیدن آرام شبانه در فضای سنتی',
    tags: ['گل‌ها', 'دستگاهی', 'شبانه'],
    assetPath: 'assets/audio/golha_demo.wav',
    notesHz: [293.66, 329.63, 369.99, 440.0],
  ),
  GolhaTrack(
    id: 'golha_2',
    title: 'برنامه گل‌ها — شماره ۲',
    modeOrAvaz: 'آواز همایون',
    description: 'آواز و بیداد با همراهی تار و نی',
    note: 'فرود دلنشین در گوشه بیداد',
    tags: ['گل‌ها', 'آوازی', 'سنتی'],
    notesHz: [329.63, 392.0, 440.0, 493.88],
  ),
  GolhaTrack(
    id: 'golha_3',
    title: 'برنامه گل‌ها — شماره ۳',
    modeOrAvaz: 'دستگاه ماهور',
    description: 'گشایش ماهور و داد • نغمه داخلی بدون نیاز به اینترنت',
    note: 'فضای روشن و مجلس‌افروز ماهور',
    tags: ['گل‌ها', 'دستگاهی', 'سنتی'],
    notesHz: [392.0, 440.0, 523.25, 587.33],
  ),
  GolhaTrack(
    id: 'golha_4',
    title: 'برنامه گل‌ها — شماره ۴',
    modeOrAvaz: 'دستگاه سه‌گاه',
    description: 'درآمد سه‌گاه و مخالف • نغمه داخلی بدون نیاز به اینترنت',
    note: 'حالت تأمل و شعرخوانی همراه با ساز',
    tags: ['گل‌ها', 'دستگاهی', 'شبانه'],
    notesHz: [440.0, 392.0, 329.63, 293.66],
  ),
  GolhaTrack(
    id: 'golha_5',
    title: 'برنامه گل‌ها — شماره ۵',
    modeOrAvaz: 'دستگاه چهارگاه',
    description: 'چهارگاه و زابل • نغمه داخلی بدون نیاز به اینترنت',
    note: 'ریتم پرصلابت و اصیل چهارگاه',
    tags: ['گل‌ها', 'دستگاهی', 'سنتی'],
    notesHz: [261.63, 329.63, 392.0, 523.25],
  ),
  GolhaTrack(
    id: 'golha_6',
    title: 'برنامه گل‌ها — شماره ۶',
    modeOrAvaz: 'آواز اصفهان',
    description: 'اصفهان، بیات راجع و جامه‌دران',
    note: 'لطافت و نرمی آواز اصفهان',
    tags: ['گل‌ها', 'آوازی', 'شبانه'],
    notesHz: [349.23, 392.0, 440.0, 349.23],
  ),
];

const List<GolhaTrack> _curatedIranianCloudTracks = [
  GolhaTrack(
    id: 'cloud_golha_470_hayedeh',
    title: 'گل‌های رنگارنگ ۴۷۰ — هایده و تجویدی',
    modeOrAvaz: 'آواز و ارکستر',
    description: 'آرشیو برنامه گل‌ها • فضای ابری',
    note: 'مجموعه گل‌های رنگارنگ در آرشیو اینترنتی',
    tags: ['گل‌ها', 'آوازی', 'سنتی'],
    url:
        'https://archive.org/download/golh.hayede/470%20GOLHAYE%20RANGARANG%20HAYDEH%20TAJVIDI.mp3',
    notesHz: [329.63, 392.0, 440.0, 493.88],
    isCustom: true,
  ),
  GolhaTrack(
    id: 'cloud_golha_495_hayedeh',
    title: 'گل‌های رنگارنگ ۴۹۵ — هایده و تجویدی',
    modeOrAvaz: 'آواز و ارکستر',
    description: 'آرشیو برنامه گل‌ها • فضای ابری',
    note: 'مجموعه گل‌های رنگارنگ در آرشیو اینترنتی',
    tags: ['گل‌ها', 'آوازی', 'سنتی'],
    url:
        'https://archive.org/download/golh.hayede/495-GOLHAYE%20RANGARANG-HAYDEH%20-%20TAJVIDI.mp3',
    notesHz: [329.63, 392.0, 440.0, 493.88],
    isCustom: true,
  ),
  GolhaTrack(
    id: 'cloud_payvar_shur',
    title: 'سنتور فرامرز پایور — دستگاه شور',
    modeOrAvaz: 'دستگاه شور',
    description: 'موسیقی سنتی ایرانی • فضای ابری',
    note: 'اجرای سنتور فرامرز پایور در دستگاه شور',
    tags: ['دستگاهی', 'سنتی', 'شبانه'],
    url:
        'https://archive.org/download/santur-faramarz-payvar/01Dastgah%20Shur.mp3',
    notesHz: [293.66, 329.63, 369.99, 440.0],
    isCustom: true,
  ),
  GolhaTrack(
    id: 'cloud_payvar_homayoun',
    title: 'سنتور فرامرز پایور — دستگاه همایون',
    modeOrAvaz: 'دستگاه همایون',
    description: 'موسیقی سنتی ایرانی • فضای ابری',
    note: 'اجرای سنتور فرامرز پایور در همایون',
    tags: ['دستگاهی', 'سنتی'],
    url:
        'https://archive.org/download/santur-faramarz-payvar/02Dastgah%20Homayoun.mp3',
    notesHz: [329.63, 392.0, 440.0, 493.88],
    isCustom: true,
  ),
  GolhaTrack(
    id: 'cloud_payvar_segah',
    title: 'سنتور فرامرز پایور — دستگاه سه‌گاه',
    modeOrAvaz: 'دستگاه سه‌گاه',
    description: 'موسیقی سنتی ایرانی • فضای ابری',
    note: 'اجرای سنتور فرامرز پایور در سه‌گاه',
    tags: ['دستگاهی', 'سنتی', 'شبانه'],
    url:
        'https://archive.org/download/santur-faramarz-payvar/03Dastgah%20Segah.mp3',
    notesHz: [440.0, 392.0, 329.63, 293.66],
    isCustom: true,
  ),
  GolhaTrack(
    id: 'cloud_payvar_chahargah',
    title: 'سنتور فرامرز پایور — دستگاه چهارگاه',
    modeOrAvaz: 'دستگاه چهارگاه',
    description: 'موسیقی سنتی ایرانی • فضای ابری',
    note: 'اجرای سنتور فرامرز پایور در چهارگاه',
    tags: ['دستگاهی', 'سنتی'],
    url:
        'https://archive.org/download/santur-faramarz-payvar/04Dastgah%20Chahargah.mp3',
    notesHz: [261.63, 329.63, 392.0, 523.25],
    isCustom: true,
  ),
  GolhaTrack(
    id: 'cloud_dastgah_mahour',
    title: 'دستگاه ماهور — موسیقی ردیفی ایران',
    modeOrAvaz: 'دستگاه ماهور',
    description: 'موسیقی سنتی ایرانی • فضای ابری',
    note: 'مجموعه دستگاه‌های موسیقی کلاسیک ایران',
    tags: ['دستگاهی', 'سنتی'],
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/01%20Dastgah%20Of%20Mahour.mp3',
    notesHz: [392.0, 440.0, 523.25, 587.33],
    isCustom: true,
  ),
  GolhaTrack(
    id: 'cloud_dastgah_esfahan',
    title: 'آواز اصفهان — موسیقی ردیفی ایران',
    modeOrAvaz: 'آواز اصفهان',
    description: 'موسیقی سنتی ایرانی • فضای ابری',
    note: 'مجموعه آوازها و دستگاه‌های سنتی ایران',
    tags: ['آوازی', 'سنتی', 'شبانه'],
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/05%20Avaz%20Of%20Esfahan.mp3',
    notesHz: [349.23, 392.0, 440.0, 349.23],
    isCustom: true,
  ),
  GolhaTrack(
    id: 'cloud_dastgah_dashti',
    title: 'آواز دشتی — موسیقی سنتی ایرانی',
    modeOrAvaz: 'آواز دشتی',
    description: 'موسیقی سنتی ایرانی • فضای ابری',
    note: 'نغمه‌های آرام و شبانه در آواز دشتی',
    tags: ['آوازی', 'سنتی', 'شبانه'],
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/06%20Avaz%20Of%20Dashti.mp3',
    notesHz: [293.66, 349.23, 392.0, 440.0],
    isCustom: true,
  ),
  GolhaTrack(
    id: 'cloud_dastgah_abuata',
    title: 'آواز ابوعطا — موسیقی سنتی ایرانی',
    modeOrAvaz: 'آواز ابوعطا',
    description: 'موسیقی سنتی ایرانی • فضای ابری',
    note: 'گوشه‌ها و نغمه‌های سنتی در ابوعطا',
    tags: ['آوازی', 'سنتی'],
    url:
        'https://archive.org/download/lp_classical-music-of-iran-dastgah-systems_various_0/07%20Avaz%20Of%20Abu%20Ata.mp3',
    notesHz: [293.66, 329.63, 440.0, 493.88],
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
            artist: '${track.modeOrAvaz} • ${track.description}',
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
          artist: '${updated.modeOrAvaz} • ${updated.description}',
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
          artist: '${track.modeOrAvaz} • ${track.description}',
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
  static const String _visualizerThemeKey = 'golha_visualizer_theme';

  final TextEditingController _searchController = TextEditingController();
  final List<GolhaTrack> _tracks = List<GolhaTrack>.from(_initialGolhaTracks);
  final Set<String> _favoriteIds = <String>{};
  String _query = '';
  String? _selectedTag;
  bool _onlyFavorites = false;
  bool _shuffle = false;
  GolhaVisualizerTheme _visualizerTheme = GolhaVisualizerTheme.traditionalGold;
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
    final savedThemeName = prefs.getString(_visualizerThemeKey) ??
        GolhaVisualizerTheme.traditionalGold.name;

    final loadedTheme = GolhaVisualizerTheme.values.firstWhere(
      (e) => e.name == savedThemeName,
      orElse: () => GolhaVisualizerTheme.traditionalGold,
    );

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
        ..addAll(_fixedStreamTracks)
        ..addAll(_initialGolhaTracks);
      _lastPlayedTrackId = lastId;
      _lastPlayedSeconds = lastSec;
      _cloudFeedUrl = cloudUrl;
      _visualizerTheme = loadedTheme;
    });
    (_audioHandler as GolhaAudioHandler).updatePlaylist(_tracks);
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

  Future<void> _showEditTrackMetadataDialog(
    BuildContext ctx,
    GolhaTrack track,
  ) async {
    final titleCtrl = TextEditingController(text: track.title);
    final modeCtrl = TextEditingController(text: track.modeOrAvaz);
    final descCtrl = TextEditingController(text: track.description);
    final noteCtrl = TextEditingController(text: track.note);
    final urlCtrl = TextEditingController(text: track.url ?? '');
    final selectedTags = Set<String>.from(track.tags);

    final updated = await showDialog<GolhaTrack>(
      context: ctx,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return Directionality(
              textDirection: TextDirection.rtl,
              child: AlertDialog(
                backgroundColor: const Color(0xFF042928),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                title: const Text(
                  'ویرایش دستگاه، یادداشت و برچسب‌ها',
                  style: TextStyle(
                    color: Color(0xFFE5B84B),
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (track.isCustom)
                        TextField(
                          controller: titleCtrl,
                          style:
                              const TextStyle(color: Colors.white, fontSize: 13),
                          decoration: const InputDecoration(
                            labelText: 'عنوان برنامه',
                            labelStyle:
                                TextStyle(color: Colors.white70, fontSize: 12),
                            enabledBorder: UnderlineInputBorder(
                              borderSide: BorderSide(color: Colors.white24),
                            ),
                            focusedBorder: UnderlineInputBorder(
                              borderSide: BorderSide(color: Color(0xFFE5B84B)),
                            ),
                          ),
                        ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: modeCtrl,
                        style:
                            const TextStyle(color: Colors.white, fontSize: 13),
                        decoration: const InputDecoration(
                          labelText: 'دستگاه یا آواز (مثلاً: شور، همایون، ماهور)',
                          labelStyle:
                              TextStyle(color: Colors.white70, fontSize: 12),
                          enabledBorder: UnderlineInputBorder(
                            borderSide: BorderSide(color: Colors.white24),
                          ),
                          focusedBorder: UnderlineInputBorder(
                            borderSide: BorderSide(color: Color(0xFFE5B84B)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: descCtrl,
                        style:
                            const TextStyle(color: Colors.white, fontSize: 13),
                        decoration: const InputDecoration(
                          labelText: 'توضیحات کوتاه',
                          labelStyle:
                              TextStyle(color: Colors.white70, fontSize: 12),
                          enabledBorder: UnderlineInputBorder(
                            borderSide: BorderSide(color: Colors.white24),
                          ),
                          focusedBorder: UnderlineInputBorder(
                            borderSide: BorderSide(color: Color(0xFFE5B84B)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: noteCtrl,
                        maxLines: 2,
                        style:
                            const TextStyle(color: Colors.white, fontSize: 13),
                        decoration: const InputDecoration(
                          labelText: 'یادداشت شخصی',
                          labelStyle:
                              TextStyle(color: Colors.white70, fontSize: 12),
                          enabledBorder: UnderlineInputBorder(
                            borderSide: BorderSide(color: Colors.white24),
                          ),
                          focusedBorder: UnderlineInputBorder(
                            borderSide: BorderSide(color: Color(0xFFE5B84B)),
                          ),
                        ),
                      ),
                      if (track.isCustom && !track.hasLocalFile) ...[
                        const SizedBox(height: 8),
                        Directionality(
                          textDirection: TextDirection.ltr,
                          child: TextField(
                            controller: urlCtrl,
                            keyboardType: TextInputType.url,
                            style: const TextStyle(
                                color: Colors.white, fontSize: 12.5),
                            decoration: const InputDecoration(
                              labelText: 'Audio URL (https://...)',
                              labelStyle: TextStyle(
                                  color: Colors.white70, fontSize: 12),
                              enabledBorder: UnderlineInputBorder(
                                borderSide: BorderSide(color: Colors.white24),
                              ),
                              focusedBorder: UnderlineInputBorder(
                                borderSide:
                                    BorderSide(color: Color(0xFFE5B84B)),
                              ),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      const Text(
                        'برچسب‌ها:',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: _availableGolhaTags.map((tag) {
                          final active = selectedTags.contains(tag);
                          return FilterChip(
                            label: Text(tag, style: const TextStyle(fontSize: 11)),
                            selected: active,
                            selectedColor: const Color(0xFFE5B84B),
                            checkmarkColor: const Color(0xFF042928),
                            backgroundColor: const Color(0xFF0A4F4E),
                            labelStyle: TextStyle(
                              color: active
                                  ? const Color(0xFF042928)
                                  : Colors.white,
                              fontWeight:
                                  active ? FontWeight.bold : FontWeight.normal,
                            ),
                            onSelected: (val) {
                              setDialogState(() {
                                if (val) {
                                  selectedTags.add(tag);
                                } else {
                                  selectedTags.remove(tag);
                                }
                              });
                            },
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogCtx),
                    child: const Text('انصراف',
                        style: TextStyle(color: Colors.white70)),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFE5B84B),
                      foregroundColor: const Color(0xFF042928),
                    ),
                    onPressed: () {
                      final nextTitle =
                          track.isCustom ? titleCtrl.text.trim() : track.title;
                      if (nextTitle.isEmpty) {
                        _showMessage('عنوان برنامه نمی‌تواند خالی باشد.');
                        return;
                      }
                      final nextUrl =
                          track.hasLocalFile ? track.url : urlCtrl.text.trim();
                      final finalTags = selectedTags.isEmpty
                          ? const <String>['سنتی']
                          : selectedTags.toList();
                      Navigator.pop(
                        dialogCtx,
                        track.copyWith(
                          title: nextTitle,
                          modeOrAvaz: modeCtrl.text.trim().isEmpty
                              ? track.modeOrAvaz
                              : modeCtrl.text.trim(),
                          description: descCtrl.text.trim().isEmpty
                              ? track.description
                              : descCtrl.text.trim(),
                          note: noteCtrl.text.trim(),
                          tags: finalTags,
                          url: nextUrl == null || nextUrl.isEmpty
                              ? null
                              : nextUrl,
                        ),
                      );
                    },
                    child: const Text('ذخیره'),
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      titleCtrl.dispose();
      modeCtrl.dispose();
      descCtrl.dispose();
      noteCtrl.dispose();
      urlCtrl.dispose();
    });

    if (updated == null) return;
    final idx = _tracks.indexWhere((t) => t.id == track.id);
    if (idx < 0) return;

    setState(() {
      _tracks[idx] = updated.copyWith(isCustom: true);
    });
    final handler = _audioHandler as GolhaAudioHandler;
    handler.updatePlaylist(_tracks);
    handler.syncCurrentTrackMetadata(_tracks[idx]);
    await _saveCustomTracks();
    _showMessage('مشخصات «${updated.title}» ذخیره شد.');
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
    final modeCtrl = TextEditingController(text: 'دستگاه شور');
    final descCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    final selectedTags = <String>{'گل‌ها', 'سنتی'};

    final created = await showDialog<GolhaTrack>(
      context: ctx,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return Directionality(
              textDirection: TextDirection.rtl,
              child: AlertDialog(
                backgroundColor: const Color(0xFF042928),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14)),
                title: const Text(
                  'افزودن برنامه یا لینک گلها',
                  style: TextStyle(
                    color: Color(0xFFE5B84B),
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: titleCtrl,
                        style:
                            const TextStyle(color: Colors.white, fontSize: 13),
                        decoration: const InputDecoration(
                          labelText: 'عنوان برنامه (الزامی)',
                          labelStyle:
                              TextStyle(color: Colors.white70, fontSize: 12),
                          enabledBorder: UnderlineInputBorder(
                            borderSide: BorderSide(color: Colors.white24),
                          ),
                          focusedBorder: UnderlineInputBorder(
                            borderSide: BorderSide(color: Color(0xFFE5B84B)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: modeCtrl,
                        style:
                            const TextStyle(color: Colors.white, fontSize: 13),
                        decoration: const InputDecoration(
                          labelText: 'دستگاه یا آواز',
                          labelStyle:
                              TextStyle(color: Colors.white70, fontSize: 12),
                          enabledBorder: UnderlineInputBorder(
                            borderSide: BorderSide(color: Colors.white24),
                          ),
                          focusedBorder: UnderlineInputBorder(
                            borderSide: BorderSide(color: Color(0xFFE5B84B)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: descCtrl,
                        style:
                            const TextStyle(color: Colors.white, fontSize: 13),
                        decoration: const InputDecoration(
                          labelText: 'توضیحات',
                          labelStyle:
                              TextStyle(color: Colors.white70, fontSize: 12),
                          enabledBorder: UnderlineInputBorder(
                            borderSide: BorderSide(color: Colors.white24),
                          ),
                          focusedBorder: UnderlineInputBorder(
                            borderSide: BorderSide(color: Color(0xFFE5B84B)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: noteCtrl,
                        style:
                            const TextStyle(color: Colors.white, fontSize: 13),
                        decoration: const InputDecoration(
                          labelText: 'یادداشت شخصی (اختیاری)',
                          labelStyle:
                              TextStyle(color: Colors.white70, fontSize: 12),
                          enabledBorder: UnderlineInputBorder(
                            borderSide: BorderSide(color: Colors.white24),
                          ),
                          focusedBorder: UnderlineInputBorder(
                            borderSide: BorderSide(color: Color(0xFFE5B84B)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Directionality(
                        textDirection: TextDirection.ltr,
                        child: TextField(
                          controller: urlCtrl,
                          keyboardType: TextInputType.url,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 12.5),
                          decoration: const InputDecoration(
                            labelText: 'Direct Audio URL (https://...)',
                            hintText: 'https://.../track.mp3',
                            hintStyle:
                                TextStyle(color: Colors.white38, fontSize: 12),
                            labelStyle:
                                TextStyle(color: Colors.white70, fontSize: 12),
                            enabledBorder: UnderlineInputBorder(
                              borderSide: BorderSide(color: Colors.white24),
                            ),
                            focusedBorder: UnderlineInputBorder(
                              borderSide: BorderSide(color: Color(0xFFE5B84B)),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: _availableGolhaTags.map((tag) {
                          final active = selectedTags.contains(tag);
                          return FilterChip(
                            label: Text(tag, style: const TextStyle(fontSize: 11)),
                            selected: active,
                            selectedColor: const Color(0xFFE5B84B),
                            checkmarkColor: const Color(0xFF042928),
                            backgroundColor: const Color(0xFF0A4F4E),
                            labelStyle: TextStyle(
                              color: active
                                  ? const Color(0xFF042928)
                                  : Colors.white,
                            ),
                            onSelected: (val) {
                              setDialogState(() {
                                if (val) {
                                  selectedTags.add(tag);
                                } else {
                                  selectedTags.remove(tag);
                                }
                              });
                            },
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogCtx),
                    child: const Text('انصراف',
                        style: TextStyle(color: Colors.white70)),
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
                          ? (rawUrl.isEmpty
                              ? 'برنامه افزوده‌شده با نغمه داخلی'
                              : 'پخش از فضای ابری')
                          : descCtrl.text.trim();
                      Navigator.pop(
                        dialogCtx,
                        GolhaTrack(
                          id: 'custom_${DateTime.now().millisecondsSinceEpoch}',
                          title: title,
                          modeOrAvaz: modeCtrl.text.trim().isEmpty
                              ? 'دستگاه شور'
                              : modeCtrl.text.trim(),
                          description: desc,
                          note: noteCtrl.text.trim(),
                          tags: selectedTags.isEmpty
                              ? const <String>['سنتی']
                              : selectedTags.toList(),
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
      },
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      titleCtrl.dispose();
      modeCtrl.dispose();
      descCtrl.dispose();
      noteCtrl.dispose();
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
        extensions: <String>['mp3', 'wav', 'm4a', 'ogg', 'flac', 'aac'],
      );
      final files =
          await openFiles(acceptedTypeGroups: <XTypeGroup>[typeGroup]);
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
            modeOrAvaz: 'فایل صوتی گوشی',
            description: 'فایل صوتی از حافظه گوشی',
            note: 'افزوده‌شده از حافظه داخلی',
            tags: const <String>['سنتی'],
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
      _selectedTag = null;
      _onlyFavorites = false;
      _sourceFilter = GolhaSourceFilter.all;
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

  void _cycleSourceFilter() {
    setState(() {
      _sourceFilter = switch (_sourceFilter) {
        GolhaSourceFilter.all => GolhaSourceFilter.localFiles,
        GolhaSourceFilter.localFiles => GolhaSourceFilter.cloudOrLink,
        GolhaSourceFilter.cloudOrLink => GolhaSourceFilter.all,
      };
    });
  }

  String get _sourceFilterLabel {
    return switch (_sourceFilter) {
      GolhaSourceFilter.all => 'همه منابع',
      GolhaSourceFilter.localFiles => 'فایل گوشی',
      GolhaSourceFilter.cloudOrLink => 'فضای ابری',
    };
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
        return 'پیش‌فرض';
      case GolhaSortMode.favoritesFirst:
        return 'علاقه‌مندی';
      case GolhaSortMode.titleAsc:
        return 'الفبایی';
    }
  }

  List<GolhaTrack> get _filteredTracks {
    final q = _query.trim().toLowerCase();
    final list = _tracks.where((track) {
      if (_onlyFavorites && !_favoriteIds.contains(track.id)) {
        return false;
      }
      if (_sourceFilter == GolhaSourceFilter.localFiles && !track.hasLocalFile) {
        return false;
      }
      if (_sourceFilter == GolhaSourceFilter.cloudOrLink && !track.hasCloudUrl) {
        return false;
      }
      if (_selectedTag != null && !track.tags.contains(_selectedTag)) {
        return false;
      }
      if (q.isEmpty) return true;
      return track.title.toLowerCase().contains(q) ||
          track.modeOrAvaz.toLowerCase().contains(q) ||
          track.description.toLowerCase().contains(q) ||
          track.note.toLowerCase().contains(q) ||
          track.tags.any((tag) => tag.toLowerCase().contains(q)) ||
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

  Widget _buildTrackCard(BuildContext ctx, GolhaTrack track) {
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
                                  border: Border.all(
                                      color: Colors.white24, width: 0.6),
                                ),
                                child: Text(
                                  track.sourceBadge,
                                  style: const TextStyle(
                                      color: Color(0xFFE5B84B), fontSize: 9.5),
                                ),
                              ),
                              const SizedBox(width: 6),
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
                                      color: Colors.white70, fontSize: 9.5),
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
                          const BoxConstraints(minWidth: 30, minHeight: 30),
                      padding: EdgeInsets.zero,
                      tooltip: 'ویرایش دستگاه، یادداشت و برچسب',
                      icon: const Icon(
                        Icons.edit_outlined,
                        color: Colors.white70,
                        size: 18,
                      ),
                      onPressed: () => _showEditTrackMetadataDialog(ctx, track),
                    ),
                    if (track.isCustom)
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        constraints:
                            const BoxConstraints(minWidth: 30, minHeight: 30),
                        padding: EdgeInsets.zero,
                        tooltip: 'حذف از لیست',
                        icon: const Icon(
                          Icons.delete_outline,
                          color: Colors.white70,
                          size: 19,
                        ),
                        onPressed: () => _removeCustomTrack(track),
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
                if (track.note.trim().isNotEmpty || track.tags.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final tag in track.tags)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: const Color(0xFF063B3A),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                                color: const Color(0x55E5B84B), width: 0.7),
                          ),
                          child: Text(
                            '#$tag',
                            style: const TextStyle(
                                color: Color(0xFFE5B84B), fontSize: 10),
                          ),
                        ),
                      if (track.note.trim().isNotEmpty)
                        Text(
                          track.note,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white60, fontSize: 10.5),
                        ),
                    ],
                  ),
                ],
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
                        const Icon(Icons.equalizer,
                            color: Color(0xFFE5B84B), size: 18),
                        const SizedBox(width: 5),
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
                                '${activeTrack.modeOrAvaz} • ${activeTrack.description}',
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
                            final mode = loopSnap.data ?? LoopMode.off;
                            final icon = switch (mode) {
                              LoopMode.one => Icons.repeat_one,
                              LoopMode.all => Icons.repeat,
                              LoopMode.off => Icons.repeat,
                            };
                            final active = mode != LoopMode.off;
                            return IconButton(
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints(
                                  minWidth: 26, minHeight: 28),
                              padding: EdgeInsets.zero,
                              tooltip: mode == LoopMode.one
                                  ? 'تکرار یک قطعه'
                                  : (mode == LoopMode.all
                                      ? 'تکرار کل لیست'
                                      : 'تکرار خاموش'),
                              icon: Icon(
                                icon,
                                size: 16.5,
                                color: active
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
                          tooltip: 'برنامه قبلی',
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
                          tooltip: 'برنامه بعدی',
                          icon: const Icon(Icons.skip_next,
                              size: 18.5, color: Color(0xFFE5B84B)),
                          onPressed: handler.skipToNext,
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          constraints:
                              const BoxConstraints(minWidth: 26, minHeight: 28),
                          padding: EdgeInsets.zero,
                          icon: const Icon(Icons.stop,
                              size: 16.5, color: Color(0xFFE5B84B)),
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF0A4F4E),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.search, color: Color(0xFFE5B84B), size: 21),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _searchController,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'جستجو در نام، دستگاه، یادداشت یا برچسب...',
                    hintStyle:
                        const TextStyle(color: Colors.white54, fontSize: 12),
                    border: InputBorder.none,
                    isDense: true,
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear,
                                color: Colors.white70, size: 18),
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
                visualDensity: VisualDensity.compact,
                tooltip: 'نمایش فقط علاقه‌مندی‌ها',
                icon: Icon(
                  _onlyFavorites ? Icons.star : Icons.star_border,
                  color:
                      _onlyFavorites ? const Color(0xFFE5B84B) : Colors.white70,
                ),
                onPressed: () =>
                    setState(() => _onlyFavorites = !_onlyFavorites),
              ),
            ],
          ),
          const Divider(color: Colors.white12, height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  '$_sortLabel • $visibleCount مورد',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70, fontSize: 11),
                ),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(0, 32),
                ),
                onPressed: _cycleSourceFilter,
                icon: const Icon(Icons.filter_alt_outlined,
                    color: Color(0xFFE5B84B), size: 15),
                label: Text(
                  _sourceFilterLabel,
                  style:
                      const TextStyle(color: Color(0xFFE5B84B), fontSize: 10.5),
                ),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(0, 32),
                ),
                onPressed: _cycleSortMode,
                icon: const Icon(Icons.sort,
                    color: Color(0xFFE5B84B), size: 15),
                label: const Text(
                  'ترتیب',
                  style: TextStyle(color: Color(0xFFE5B84B), fontSize: 10.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _availableGolhaTags.map((tag) {
                final isSelected = _selectedTag == tag;
                return Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: ChoiceChip(
                    label: Text(tag, style: const TextStyle(fontSize: 10.5)),
                    selected: isSelected,
                    selectedColor: const Color(0xFFE5B84B),
                    backgroundColor: const Color(0xFF063B3A),
                    labelStyle: TextStyle(
                      color: isSelected
                          ? const Color(0xFF042928)
                          : Colors.white70,
                      fontWeight:
                          isSelected ? FontWeight.bold : FontWeight.normal,
                    ),
                    onSelected: (sel) {
                      setState(() {
                        _selectedTag = sel ? tag : null;
                      });
                    },
                  ),
                );
              }).toList(),
            ),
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
                    style: TextStyle(
                      color: Color(0xFFE5B84B),
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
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
    final hasActiveFilter = _query.trim().isNotEmpty ||
        _selectedTag != null ||
        _onlyFavorites ||
        _sourceFilter != GolhaSourceFilter.all ||
        _sortMode != GolhaSortMode.defaultOrder;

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
                'موسیقی گلها',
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
                  tooltip: 'فضای ابری و پشتیبان‌گیری',
                  icon: const Icon(Icons.cloud_sync,
                      color: Color(0xFFE5B84B), size: 22),
                  onPressed: () => _showCloudStorageSheet(innerContext),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  constraints:
                      const BoxConstraints(minWidth: 38, minHeight: 38),
                  tooltip: 'افزودن برنامه یا لینک جدید',
                  icon: const Icon(Icons.add_circle_outline,
                      color: Color(0xFFE5B84B), size: 22),
                  onPressed: () => _showAddTrackDialog(innerContext),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  constraints:
                      const BoxConstraints(minWidth: 38, minHeight: 38),
                  tooltip: 'افزودن فایل صوتی از گوشی',
                  icon: const Icon(Icons.folder_open,
                      color: Color(0xFFE5B84B), size: 22),
                  onPressed: _pickLocalAudioFiles,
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
                              style: TextStyle(
                                  color: Colors.white70, fontSize: 13),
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
                            icon: const Icon(Icons.refresh,
                                color: Color(0xFFE5B84B), size: 18),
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
                  ...tracks.map((t) => _buildTrackCard(innerContext, t)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
