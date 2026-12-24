import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const MethodChannel _golhaStorage = MethodChannel('golha.music/storage');

late AudioHandler _audioHandler;
final GlobalKey<ScaffoldMessengerState> _messengerKey =
    GlobalKey<ScaffoldMessengerState>();

void _showMessage(String text) {
  final state = _messengerKey.currentState;
  if (state == null) return;
  state.clearSnackBars();
  state.showSnackBar(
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

String _normalizePersian(String input) {
  final normalized = StringBuffer();
  for (final rune in input.toLowerCase().runes) {
    if (rune >= 0x06F0 && rune <= 0x06F9) {
      normalized.write(String.fromCharCode(0x30 + rune - 0x06F0));
    } else if (rune >= 0x0660 && rune <= 0x0669) {
      normalized.write(String.fromCharCode(0x30 + rune - 0x0660));
    } else {
      normalized.writeCharCode(rune);
    }
  }

  return normalized
      .toString()
      .replaceAll('ي', 'ی')
      .replaceAll('ك', 'ک')
      .replaceAll('ة', 'ه')
      .replaceAll('ۀ', 'ه')
      .replaceAll('‌', ' ')
      .replaceAll(RegExp(r'[،؛؟!.,:;_()\[\]{}«»"“”‘’/\\-]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

List<GolhaTrack> _dedupeTracksById(List<GolhaTrack> items) {
  final seen = <String>{};
  final result = <GolhaTrack>[];
  for (final item in items) {
    if (seen.add(item.id)) {
      result.add(item);
    }
  }
  return result;
}

List<GolhaTrack> _dedupeTracksByUrl(List<GolhaTrack> items) {
  final seenIds = <String>{};
  final seenUrls = <String>{};
  final result = <GolhaTrack>[];
  for (final item in items) {
    final normalizedUrl = item.url.trim().toLowerCase();
    if (seenIds.add(item.id) && seenUrls.add(normalizedUrl)) {
      result.add(item);
    }
  }
  return result;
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
  final handler = _audioHandler;
  if (handler is GolhaAudioHandler) {
    await handler.restorePersistedQueue();
  }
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


class _GolhaVinylRecord extends StatefulWidget {
  final bool isPlaying;
  const _GolhaVinylRecord({required this.isPlaying});

  @override
  State<_GolhaVinylRecord> createState() => _GolhaVinylRecordState();
}

class _GolhaVinylRecordState extends State<_GolhaVinylRecord>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rotation;

  @override
  void initState() {
    super.initState();
    _rotation = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 9),
    );
    if (widget.isPlaying) _rotation.repeat();
  }

  @override
  void didUpdateWidget(covariant _GolhaVinylRecord oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying && !_rotation.isAnimating) {
      _rotation.repeat();
    } else if (!widget.isPlaying && _rotation.isAnimating) {
      _rotation.stop();
    }
  }

  @override
  void dispose() {
    _rotation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _rotation,
      builder: (context, child) => Transform.rotate(
        angle: _rotation.value * 2 * pi,
        child: child,
      ),
      child: Container(
        width: 246,
        height: 246,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: const RadialGradient(
            colors: [Color(0xFF34483B), Color(0xFF17241D), Color(0xFF080D0A)],
            stops: [0.0, .68, 1.0],
          ),
          border: Border.all(color: const Color(0xFFD9B45D), width: 1.5),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFFD9B45D).withValues(alpha: .18),
              blurRadius: 32,
              spreadRadius: 3,
            ),
          ],
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            for (double size in [224, 204, 184, 164, 144, 124])
              Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: .075),
                    width: 1,
                  ),
                ),
              ),
            Container(
              width: 104,
              height: 104,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFFFFE6A3), Color(0xFFB88732), Color(0xFF73501F)],
                ),
                border: Border.all(color: const Color(0xFFFFE7A8), width: 2),
              ),
              child: const Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.local_florist_rounded,
                      color: Color(0xFF193126), size: 37),
                  SizedBox(height: 1),
                  Text('گلها', style: TextStyle(
                    color: Color(0xFF193126),
                    fontWeight: FontWeight.w900,
                    fontSize: 17,
                  )),
                  Text('آرشیو نغمه‌ها', style: TextStyle(
                    color: Color(0xFF294333), fontSize: 7,
                  )),
                ],
              ),
            ),
            Positioned(
              top: 17,
              right: 49,
              child: Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                  color: Color(0xFFFFE6A3),
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}


class GolhaTrack {
  final String id;
  final String title;
  final String modeOrAvaz;
  final String categoryTag;
  final String albumName;
  final List<String> singers;
  final String description;
  final String url;

  const GolhaTrack({
    required this.id,
    required this.title,
    required this.modeOrAvaz,
    required this.categoryTag,
    required this.albumName,
    this.singers = const [],
    required this.description,
    required this.url,
  });
}

const String _fiftyYearsArchiveBase =
    'https://dn711004.ca.archive.org/0/items/50salmusic6';
const String _parisaArchiveBase =
    'https://dn710707.ca.archive.org/0/items/Parisa';
const String _radioIran37Cd4Base =
    'https://dn710605.ca.archive.org/0/items/Farsmusic.37Sal.radio.iran-cd.no-4';
const String _marziehArchiveBase = 'https://archive.org/download/Marzieh';
const String _fiftyYears3ArchiveBase =
    'https://dn711003.ca.archive.org/0/items/50sal';
const String _fiftyYears4ArchiveBase = 'https://archive.org/download/50sal4';
const String _fiftyYears7ArchiveBase = 'https://archive.org/download/50sal7';
const String _fiftyYears8ArchiveBase =
    'https://dn711305.ca.archive.org/0/items/50salmusic8';
const String _fiftyYears1ArchiveBase =
    'https://dn720900.ca.archive.org/0/items/50salmusic';
const String _hayedehSatarArchiveBase =
    'https://dn710709.ca.archive.org/0/items/hayede.satar';
const String _fiftyYears9ArchiveBase =
    'https://dn710701.ca.archive.org/0/items/50salmusic9';
const String _fiftyYears5ArchiveBase = 'https://archive.org/download/50sal5';
const String _fiftyYears10ArchiveBase =
    'https://dn710305.ca.archive.org/0/items/50sal.music10_201309';
const String _golhaProgramBase = 'https://music.golhaprogram.com';

// Resolve actual Internet Archive MP3 names instead of assuming 01.mp3, 02.mp3.
final Map<String, Future<List<String>>> _archiveAudioFilesCache = {};

Future<String> _resolveArchiveAudioUrl(String originalUrl) async {
  final uri = Uri.tryParse(originalUrl);
  if (uri == null) return originalUrl;
  final segments = uri.pathSegments;
  final markerIndex = segments.indexWhere(
    (part) => part == 'items' || part == 'download',
  );
  if (markerIndex < 0 || markerIndex + 1 >= segments.length) return originalUrl;
  final identifier = segments[markerIndex + 1];
  if (identifier.isEmpty) return originalUrl;
  final requestedName = segments.isNotEmpty ? segments.last : '';
  try {
    final filesFuture = _archiveAudioFilesCache.putIfAbsent(identifier, () async {
      final metadataUri = Uri.https('archive.org', '/metadata/$identifier');
      final response = await http.get(metadataUri).timeout(const Duration(seconds: 18));
      if (response.statusCode != 200) {
        throw HttpException('Archive metadata HTTP ${response.statusCode}');
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map || decoded['files'] is! List) {
        throw const FormatException('Invalid Archive.org metadata');
      }
      final names = (decoded['files'] as List)
          .whereType<Map>()
          .map((file) => file['name']?.toString() ?? '')
          .where((name) => name.toLowerCase().endsWith('.mp3'))
          .toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      if (names.isEmpty) throw const FormatException('No MP3 files in Archive.org item');
      return names;
    });
    final names = await filesFuture;
    final exact = names.where((name) => name.split('/').last.toLowerCase() == requestedName.toLowerCase());
    String selected;
    if (exact.isNotEmpty) {
      selected = exact.first;
    } else {
      final lowerName = requestedName.toLowerCase();
      final stem = lowerName.endsWith('.mp3') ? lowerName.substring(0, lowerName.length - 4) : '';
      final ordinal = int.tryParse(stem);
      if (ordinal == null || ordinal < 1 || ordinal > names.length) return originalUrl;
      selected = names[ordinal - 1];
    }
    final encodedPath = selected.split('/').map(Uri.encodeComponent).join('/');
    return 'https://archive.org/download/$identifier/$encodedPath';
  } catch (_) {
    _archiveAudioFilesCache.remove(identifier);
    return originalUrl;
  }
}
// برنامه‌های گل‌های رنگارنگ (آذر — ۱۴ قطعه یکتا)
const List<GolhaTrack> _golhaRangarangAzarTracks = [
  GolhaTrack(
    id: 'gr_564',
    title: 'گل‌های رنگارنگ ۵۶۴ — سه‌گاه (محمودی خوانساری، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه • ۱۳۵۰',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_564.mp3',
  ),
  GolhaTrack(
    id: 'gr_545',
    title: 'گل‌های رنگارنگ ۵۴۵ — بیات اصفهان (اکبر گلپایگانی، مهستی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان • ۱۳۴۹',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'مهستی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_545.mp3',
  ),
  GolhaTrack(
    id: 'gr_510',
    title: 'گل‌های رنگارنگ ۵۱۰ — سه‌گاه (الهه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه • ۱۳۴۸',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_510.mp3',
  ),
  GolhaTrack(
    id: 'gr_488',
    title: 'گل‌های رنگارنگ ۴۸۸ — شور (رویا، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور • ۱۳۴۷',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['رویا', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_488.mp3',
  ),
  GolhaTrack(
    id: 'gr_453',
    title: 'گل‌های رنگارنگ ۴۵۳ — ماهور (سیما بینا، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور • ۱۳۴۶',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_453.mp3',
  ),
  GolhaTrack(
    id: 'gr_417',
    title: 'گل‌های رنگارنگ ۴۱۷ — شور (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور • ۱۳۴۵',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_417.mp3',
  ),
  GolhaTrack(
    id: 'gr_392',
    title: 'گل‌های رنگارنگ ۳۹۲ — سه‌گاه (ناهید دایی‌جواد، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه • ۱۳۴۴',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_392.mp3',
  ),
  GolhaTrack(
    id: 'gr_329',
    title: 'گل‌های رنگارنگ ۳۲۹ — افشاری (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری • ۱۳۴۲',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_329.mp3',
  ),
  GolhaTrack(
    id: 'gr_309',
    title: 'گل‌های رنگارنگ ۳۰۹ — شور (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور • ۱۳۴۱',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_309.mp3',
  ),
  GolhaTrack(
    id: 'gr_256',
    title: 'گل‌های رنگارنگ ۲۵۶ — شور (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور • ۱۳۴۰',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_256.mp3',
  ),
  GolhaTrack(
    id: 'gr_236',
    title: 'گل‌های رنگارنگ ۲۳۶ — دشتی (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی • ۱۳۳۹',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_236.mp3',
  ),
  GolhaTrack(
    id: 'gr_219b',
    title: 'گل‌های رنگارنگ ۲۱۹ب — شور (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور • ۱۳۳۸',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_219B.mp3',
  ),
  GolhaTrack(
    id: 'gr_201',
    title: 'گل‌های رنگارنگ ۲۰۱ — ابوعطا (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا • ۱۳۳۷',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_201.mp3',
  ),
  GolhaTrack(
    id: 'gr_172',
    title: 'گل‌های رنگارنگ ۱۷۲ — شور (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور • ۱۳۳۶',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_172.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (۴۲۱ تا ۵۱۰ — مطابق سه تصویر ارسالی)
const List<GolhaTrack> _golhaRangarang421To510Tracks = [
  GolhaTrack(
    id: 'gr_421',
    title: 'گل‌های رنگارنگ ۴۲۱ — سه‌گاه (ناهید دایی‌جواد، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_421.mp3',
  ),
  GolhaTrack(
    id: 'gr_422',
    title: 'گل‌های رنگارنگ ۴۲۲ — دشتی (رویا، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['رویا', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_422.mp3',
  ),
  GolhaTrack(
    id: 'gr_423',
    title: 'گل‌های رنگارنگ ۴۲۳ — دشتی (پوران، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_423.mp3',
  ),
  GolhaTrack(
    id: 'gr_424',
    title: 'گل‌های رنگارنگ ۴۲۴ — سه‌گاه (ناهید دایی‌جواد، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_424.mp3',
  ),
  GolhaTrack(
    id: 'gr_425',
    title: 'گل‌های رنگارنگ ۴۲۵ — ماهور (پوران، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_425.mp3',
  ),
  GolhaTrack(
    id: 'gr_426',
    title: 'گل‌های رنگارنگ ۴۲۶ — دشتی (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_426.mp3',
  ),
  GolhaTrack(
    id: 'gr_427',
    title: 'گل‌های رنگارنگ ۴۲۷ — همایون (مرضیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_427.mp3',
  ),
  GolhaTrack(
    id: 'gr_428',
    title: 'گل‌های رنگارنگ ۴۲۸ — سه‌گاه (مهستی، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مهستی', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_428.mp3',
  ),
  GolhaTrack(
    id: 'gr_429',
    title: 'گل‌های رنگارنگ ۴۲۹ — بیات اصفهان (الهه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_429.mp3',
  ),
  GolhaTrack(
    id: 'gr_430',
    title: 'گل‌های رنگارنگ ۴۳۰ — دشتی (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_430.mp3',
  ),
  GolhaTrack(
    id: 'gr_431',
    title: 'گل‌های رنگارنگ ۴۳۱ — ماهور (عهدیه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_431.mp3',
  ),
  GolhaTrack(
    id: 'gr_432',
    title: 'گل‌های رنگارنگ ۴۳۲ — افشاری (عهدیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_432.mp3',
  ),
  GolhaTrack(
    id: 'gr_433',
    title: 'گل‌های رنگارنگ ۴۳۳ — همایون (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_433.mp3',
  ),
  GolhaTrack(
    id: 'gr_434',
    title: 'گل‌های رنگارنگ ۴۳۴ — دشتی (رویا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['رویا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_434.mp3',
  ),
  GolhaTrack(
    id: 'gr_435',
    title: 'گل‌های رنگارنگ ۴۳۵ — سه‌گاه (عهدیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_435.mp3',
  ),
  GolhaTrack(
    id: 'gr_436',
    title: 'گل‌های رنگارنگ ۴۳۶ — دشتی (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_436.mp3',
  ),
  GolhaTrack(
    id: 'gr_437',
    title: 'گل‌های رنگارنگ ۴۳۷ — دشتی (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_437.mp3',
  ),
  GolhaTrack(
    id: 'gr_437b',
    title: 'گل‌های رنگارنگ ۴۳۷ب — دشتی (الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_437B.mp3',
  ),
  GolhaTrack(
    id: 'gr_438',
    title: 'گل‌های رنگارنگ ۴۳۸ — چهارگاه (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_438.mp3',
  ),
  GolhaTrack(
    id: 'gr_439',
    title: 'گل‌های رنگارنگ ۴۳۹ — ماهور (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_439.mp3',
  ),
  GolhaTrack(
    id: 'gr_440',
    title: 'گل‌های رنگارنگ ۴۴۰ — همایون (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_440.mp3',
  ),
  GolhaTrack(
    id: 'gr_441',
    title: 'گل‌های رنگارنگ ۴۴۱ — دشتی (سیما بینا، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_441.mp3',
  ),
  GolhaTrack(
    id: 'gr_442',
    title: 'گل‌های رنگارنگ ۴۴۲ — ابوعطا (عهدیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_442.mp3',
  ),
  GolhaTrack(
    id: 'gr_443',
    title: 'گل‌های رنگارنگ ۴۴۳ — ابوعطا (عهدیه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_443.mp3',
  ),
  GolhaTrack(
    id: 'gr_444',
    title: 'گل‌های رنگارنگ ۴۴۴ — همایون (پوران، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_444.mp3',
  ),
  GolhaTrack(
    id: 'gr_445',
    title: 'گل‌های رنگارنگ ۴۴۵ — بیات اصفهان (عهدیه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_445.mp3',
  ),
  GolhaTrack(
    id: 'gr_446',
    title: 'گل‌های رنگارنگ ۴۴۶ — ماهور (سیما بینا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_446.mp3',
  ),
  GolhaTrack(
    id: 'gr_447',
    title: 'گل‌های رنگارنگ ۴۴۷ — شور (عهدیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_447.mp3',
  ),
  GolhaTrack(
    id: 'gr_448',
    title: 'گل‌های رنگارنگ ۴۴۸ — ماهور (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',    categoryTag: 'گل‌ها',    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_448.mp3',
  ),
  GolhaTrack(
    id: 'gr_449',
    title: 'گل‌های رنگارنگ ۴۴۹ — بیات اصفهان (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_449.mp3',
  ),
  GolhaTrack(
    id: 'gr_450',
    title: 'گل‌های رنگارنگ ۴۵۰ — بیات اصفهان (عهدیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_450.mp3',
  ),
  GolhaTrack(
    id: 'gr_451',
    title: 'گل‌های رنگارنگ ۴۵۱ — دشتی (الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_451.mp3',
  ),
  GolhaTrack(
    id: 'gr_452',
    title: 'گل‌های رنگارنگ ۴۵۲ — همایون (عهدیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_452.mp3',
  ),
  GolhaTrack(
    id: 'gr_453',
    title: 'گل‌های رنگارنگ ۴۵۳ — ماهور (سیما بینا، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_453.mp3',
  ),
  GolhaTrack(
    id: 'gr_454',
    title: 'گل‌های رنگارنگ ۴۵۴ — بیات اصفهان (ناهید دایی‌جواد، ایرج، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'ایرج', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_454.mp3',
  ),
  GolhaTrack(
    id: 'gr_455',
    title: 'گل‌های رنگارنگ ۴۵۵ — همایون (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_455.mp3',
  ),
  GolhaTrack(
    id: 'gr_456',
    title: 'گل‌های رنگارنگ ۴۵۶ — بیات اصفهان (محمودی خوانساری، جمال وفایی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'جمال وفایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_456.mp3',
  ),
  GolhaTrack(
    id: 'gr_457',
    title: 'گل‌های رنگارنگ ۴۵۷ — همایون (ناهید دایی‌جواد، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_457.mp3',
  ),
  GolhaTrack(
    id: 'gr_458',
    title: 'گل‌های رنگارنگ ۴۵۸ — ماهور (عهدیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_458.mp3',
  ),
  GolhaTrack(
    id: 'gr_459',
    title: 'گل‌های رنگارنگ ۴۵۹ — دشتی (سیما بینا، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_459.mp3',
  ),
  GolhaTrack(
    id: 'gr_460',
    title: 'گل‌های رنگارنگ ۴۶۰ — افشاری (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_460.mp3',
  ),
  GolhaTrack(
    id: 'gr_461',
    title: 'گل‌های رنگارنگ ۴۶۱ — بیات اصفهان (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_461.mp3',
  ),
  GolhaTrack(
    id: 'gr_462',
    title: 'گل‌های رنگارنگ ۴۶۲ — بیات اصفهان (ناهید، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_462.mp3',
  ),
  GolhaTrack(
    id: 'gr_463',
    title: 'گل‌های رنگارنگ ۴۶۳ — بیات اصفهان (رویا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['رویا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_463.mp3',
  ),
  GolhaTrack(
    id: 'gr_464',
    title: 'گل‌های رنگارنگ ۴۶۴ — چهارگاه (ایرج، سیما بینا)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ایرج', 'سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_464.mp3',
  ),
  GolhaTrack(
    id: 'gr_465',
    title: 'گل‌های رنگارنگ ۴۶۵ — شور (حسین قوامی، جمال وفایی)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'جمال وفایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_465.mp3',
  ),
  GolhaTrack(
    id: 'gr_466',
    title: 'گل‌های رنگارنگ ۴۶۶ — دشتی (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_466.mp3',
  ),
  GolhaTrack(
    id: 'gr_467',
    title: 'گل‌های رنگارنگ ۴۶۷ — ماهور (سیما بینا، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_467.mp3',
  ),
  GolhaTrack(
    id: 'gr_468',
    title: 'گل‌های رنگارنگ ۴۶۸ — ماهور (عهدیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_468.mp3',
  ),
  GolhaTrack(
    id: 'gr_469',
    title: 'گل‌های رنگارنگ ۴۶۹ — افشاری (سیما بینا، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_469.mp3',
  ),
  GolhaTrack(
    id: 'gr_470',
    title: 'گل‌های رنگارنگ ۴۷۰ — سه‌گاه (هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_470.mp3',
  ),
  GolhaTrack(
    id: 'gr_471',
    title: 'گل‌های رنگارنگ ۴۷۱ — سه‌گاه (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_471.mp3',
  ),
  GolhaTrack(
    id: 'gr_472',
    title: 'گل‌های رنگارنگ ۴۷۲ — همایون (مرضیه، محمدرضا شجریان)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'محمدرضا شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_472.mp3',
  ),
  GolhaTrack(
    id: 'gr_473',
    title: 'گل‌های رنگارنگ ۴۷۳ — شور (رویا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['رویا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_473.mp3',
  ),
  GolhaTrack(
    id: 'gr_474',
    title: 'گل‌های رنگارنگ ۴۷۴ — چهارگاه (پوران)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_474.mp3',
  ),
  GolhaTrack(
    id: 'gr_475',
    title: 'گل‌های رنگارنگ ۴۷۵ — نوا (عهدیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • نوا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_475.mp3',
  ),
  GolhaTrack(
    id: 'gr_476',
    title: 'گل‌های رنگارنگ ۴۷۶ — دشتی (عهدیه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_476.mp3',
  ),
  GolhaTrack(
    id: 'gr_477',
    title: 'گل‌های رنگارنگ ۴۷۷ — چهارگاه (ناهید دایی‌جواد، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_477.mp3',
  ),
  GolhaTrack(
    id: 'gr_478',
    title: 'گل‌های رنگارنگ ۴۷۸ — افشاری (ناهید دایی‌جواد، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_478.mp3',
  ),
  GolhaTrack(
    id: 'gr_479',
    title: 'گل‌های رنگارنگ ۴۷۹ — بیات اصفهان (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_479.mp3',
  ),
  GolhaTrack(
    id: 'gr_480',
    title: 'گل‌های رنگارنگ ۴۸۰ — همایون (سیما بینا، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_480.mp3',
  ),
  GolhaTrack(
    id: 'gr_481',
    title: 'گل‌های رنگارنگ ۴۸۱ — ماهور (عهدیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_481.mp3',
  ),
  GolhaTrack(
    id: 'gr_482',
    title: 'گل‌های رنگارنگ ۴۸۲ — ماهور (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_482.mp3',
  ),
  GolhaTrack(
    id: 'gr_483',
    title: 'گل‌های رنگارنگ ۴۸۳ — همایون (سیما بینا، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_483.mp3',
  ),
  GolhaTrack(
    id: 'gr_484',
    title: 'گل‌های رنگارنگ ۴۸۴ — سه‌گاه (مهستی، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مهستی', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_484.mp3',
  ),
  GolhaTrack(
    id: 'gr_485',
    title: 'گل‌های رنگارنگ ۴۸۵ — ماهور (هایده، بنان، الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده', 'بنان', 'الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_485.mp3',
  ),
  GolhaTrack(
    id: 'gr_486',
    title: 'گل‌های رنگارنگ ۴۸۶ — شور (عهدیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_486.mp3',
  ),
  GolhaTrack(
    id: 'gr_487',
    title: 'گل‌های رنگارنگ ۴۸۷ — شور (هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_487.mp3',
  ),
  GolhaTrack(
    id: 'gr_488',
    title: 'گل‌های رنگارنگ ۴۸۸ — شور (رویا، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['رویا', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_488.mp3',
  ),
  GolhaTrack(
    id: 'gr_489',
    title: 'گل‌های رنگارنگ ۴۸۹ — سه‌گاه (سیما بینا، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_489.mp3',
  ),
  GolhaTrack(
    id: 'gr_490',
    title: 'گل‌های رنگارنگ ۴۹۰ — شور (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_490.mp3',
  ),
  GolhaTrack(
    id: 'gr_491',
    title: 'گل‌های رنگارنگ ۴۹۱ — ماهور (سیما بینا، ایرج، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'ایرج', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_491.mp3',
  ),
  GolhaTrack(
    id: 'gr_492',
    title: 'گل‌های رنگارنگ ۴۹۲ — همایون (عهدیه، محمودی خوانساری، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'محمودی خوانساری', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_492.mp3',
  ),
  GolhaTrack(
    id: 'gr_492b',
    title: 'گل‌های رنگارنگ ۴۹۲ب — همایون (عهدیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_492B.mp3',
  ),
  GolhaTrack(
    id: 'gr_493',
    title: 'گل‌های رنگارنگ ۴۹۳ — بیات ترک (سیما بینا، اکبر گلپایگانی، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'اکبر گلپایگانی', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_493.mp3',
  ),
  GolhaTrack(
    id: 'gr_493b',
    title: 'گل‌های رنگارنگ ۴۹۳ب — بیات ترک (سیما بینا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_493B.mp3',
  ),
  GolhaTrack(
    id: 'gr_494',
    title: 'گل‌های رنگارنگ ۴۹۴ — بیات اصفهان (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_494.mp3',
  ),
  GolhaTrack(
    id: 'gr_495',
    title: 'گل‌های رنگارنگ ۴۹۵ — همایون (هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_495.mp3',
  ),
  GolhaTrack(
    id: 'gr_496',
    title: 'گل‌های رنگارنگ ۴۹۶ — بیات زند (ایرج، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات زند',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ایرج', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_496.mp3',
  ),
  GolhaTrack(
    id: 'gr_497',
    title: 'گل‌های رنگارنگ ۴۹۷ — شور (سیما بینا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_497.mp3',
  ),
  GolhaTrack(
    id: 'gr_498',
    title: 'گل‌های رنگارنگ ۴۹۸ — ماهور (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_498.mp3',
  ),
  GolhaTrack(
    id: 'gr_498b',
    title: 'گل‌های رنگارنگ ۴۹۸ب — ماهور (مرضیه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_498B.mp3',
  ),
  GolhaTrack(
    id: 'gr_499',
    title: 'گل‌های رنگارنگ ۴۹۹ — افشاری (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_499.mp3',
  ),
  GolhaTrack(
    id: 'gr_500',
    title: 'گل‌های رنگارنگ ۵۰۰ — همایون (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_500.mp3',
  ),
  GolhaTrack(
    id: 'gr_501',
    title: 'گل‌های رنگارنگ ۵۰۱ — سه‌گاه (سیما بینا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_501.mp3',
  ),
  GolhaTrack(
    id: 'gr_502',
    title: 'گل‌های رنگارنگ ۵۰۲ — سه‌گاه (مرضیه، عبدالوهاب شهیدی، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'عبدالوهاب شهیدی', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_502.mp3',
  ),
  GolhaTrack(
    id: 'gr_503',
    title: 'گل‌های رنگارنگ ۵۰۳ — شور (پروین، حسین قوامی، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'حسین قوامی', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_503.mp3',
  ),
  GolhaTrack(
    id: 'gr_504',
    title: 'گل‌های رنگارنگ ۵۰۴ — سه‌گاه (مرضیه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_504.mp3',
  ),
  GolhaTrack(
    id: 'gr_505',
    title: 'گل‌های رنگارنگ ۵۰۵ — ابوعطا (پوران، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_505.mp3',
  ),
  GolhaTrack(
    id: 'gr_506',
    title: 'گل‌های رنگارنگ ۵۰۶ — همایون (هایده، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_506.mp3',
  ),
  GolhaTrack(
    id: 'gr_507',
    title: 'گل‌های رنگارنگ ۵۰۷ — ابوعطا (عهدیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_507.mp3',
  ),
  GolhaTrack(
    id: 'gr_508',
    title: 'گل‌های رنگارنگ ۵۰۸ — ماهور (سیما بینا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_508.mp3',
  ),
  GolhaTrack(
    id: 'gr_509',
    title: 'گل‌های رنگارنگ ۵۰۹ — همایون (عهدیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_509.mp3',
  ),
  GolhaTrack(
    id: 'gr_510',
    title: 'گل‌های رنگارنگ ۵۱۰ — سه‌گاه (الهه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_510.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (۵۱۰ب تا ۵۵۰ — بدون ۵۲۱ب و ۵۳۰ب به دلیل نداشتن لینک)
const List<GolhaTrack> _golhaRangarang510bTo550Tracks = [
  GolhaTrack(
    id: 'gr_510b',
    title: 'گل‌های رنگارنگ ۵۱۰ب — سه‌گاه (الهه، ایرج، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'ایرج', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_510B.mp3',
  ),
  GolhaTrack(
    id: 'gr_511',
    title: 'گل‌های رنگارنگ ۵۱۱ — ابوعطا (سیما بینا، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_511.mp3',
  ),
  GolhaTrack(
    id: 'gr_512',
    title: 'گل‌های رنگارنگ ۵۱۲ — افشاری (پوران، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_512.mp3',
  ),
  GolhaTrack(
    id: 'gr_512b',
    title: 'گل‌های رنگارنگ ۵۱۲ب — افشاری (پوران، اکبر گلپایگانی، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'اکبر گلپایگانی', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_512B.mp3',
  ),  GolhaTrack(
    id: 'gr_514',    title: 'گل‌های رنگارنگ ۵۱۴ — ماهور (عهدیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_514.mp3',
  ),
  GolhaTrack(
    id: 'gr_515',
    title: 'گل‌های رنگارنگ ۵۱۵ — همایون (هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_515.mp3',
  ),
  GolhaTrack(
    id: 'gr_516',
    title: 'گل‌های رنگارنگ ۵۱۶ — بیات اصفهان (مهستی، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مهستی', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_516.mp3',
  ),
  GolhaTrack(
    id: 'gr_517',
    title: 'گل‌های رنگارنگ ۵۱۷ — بیات اصفهان (جمال وفایی، سیما بینا)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['جمال وفایی', 'سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_517.mp3',
  ),
  GolhaTrack(
    id: 'gr_518',
    title: 'گل‌های رنگارنگ ۵۱۸ — سه‌گاه (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_518.mp3',
  ),
  GolhaTrack(
    id: 'gr_519',
    title: 'گل‌های رنگارنگ ۵۱۹ — ماهور (محمدرضا شجریان، سیما بینا)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمدرضا شجریان', 'سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_519.mp3',
  ),
  GolhaTrack(
    id: 'gr_520',
    title: 'گل‌های رنگارنگ ۵۲۰ — سه‌گاه (هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_520.mp3',
  ),
  GolhaTrack(
    id: 'gr_521',
    title: 'گل‌های رنگارنگ ۵۲۱ — دشتی (حسین قوامی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_521.mp3',
  ),
  GolhaTrack(
    id: 'gr_522',
    title: 'گل‌های رنگارنگ ۵۲۲ — ابوعطا (پوران، ایرج، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'ایرج', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_522.mp3',
  ),
  GolhaTrack(
    id: 'gr_523',
    title: 'گل‌های رنگارنگ ۵۲۳ — بیات اصفهان (عبدالوهاب شهیدی، مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی', 'مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_523.mp3',
  ),
  GolhaTrack(
    id: 'gr_524',
    title: 'گل‌های رنگارنگ ۵۲۴ — ماهور (سیما بینا، محمدرضا شجریان، عهدیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'محمدرضا شجریان', 'عهدیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_524.mp3',
  ),
  GolhaTrack(
    id: 'gr_525',
    title: 'گل‌های رنگارنگ ۵۲۵ — سه‌گاه (رویا، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['رویا', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_525.mp3',
  ),
  GolhaTrack(
    id: 'gr_526',
    title: 'گل‌های رنگارنگ ۵۲۶ — بیات اصفهان (ایرج، مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ایرج', 'مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_526.mp3',
  ),
  GolhaTrack(
    id: 'gr_527',
    title: 'گل‌های رنگارنگ ۵۲۷ — ماهور (محمودی خوانساری، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_527.mp3',
  ),
  GolhaTrack(
    id: 'gr_528',
    title: 'گل‌های رنگارنگ ۵۲۸ — بیات اصفهان (عبدالوهاب شهیدی، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_528.mp3',
  ),
  GolhaTrack(
    id: 'gr_529',
    title: 'گل‌های رنگارنگ ۵۲۹ — بیات اصفهان (محمودی خوانساری، مهستی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'مهستی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_529.mp3',
  ),
  GolhaTrack(
    id: 'gr_529b',
    title: 'گل‌های رنگارنگ ۵۲۹ب — بیات اصفهان (محمودی خوانساری، مهستی، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'مهستی', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_529B.mp3',
  ),
  GolhaTrack(
    id: 'gr_530',
    title: 'گل‌های رنگارنگ ۵۳۰ — همایون (اکبر گلپایگانی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_530.mp3',
  ),
  GolhaTrack(
    id: 'gr_531',
    title: 'گل‌های رنگارنگ ۵۳۱ — دشتی (مرضیه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_531.mp3',
  ),
  GolhaTrack(
    id: 'gr_532',
    title: 'گل‌های رنگارنگ ۵۳۲ — ماهور (عهدیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_532.mp3',
  ),
  GolhaTrack(
    id: 'gr_533',
    title: 'گل‌های رنگارنگ ۵۳۳ — شور (الهه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_533.mp3',
  ),
  GolhaTrack(
    id: 'gr_534',
    title: 'گل‌های رنگارنگ ۵۳۴ — دشتی (عهدیه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_534.mp3',
  ),
  GolhaTrack(
    id: 'gr_535',
    title: 'گل‌های رنگارنگ ۵۳۵ — همایون (عهدیه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_535.mp3',
  ),
  GolhaTrack(
    id: 'gr_536',
    title: 'گل‌های رنگارنگ ۵۳۶ — همایون (عهدیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_536.mp3',
  ),
  GolhaTrack(
    id: 'gr_537',
    title: 'گل‌های رنگارنگ ۵۳۷ — سه‌گاه (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_537.mp3',
  ),
  GolhaTrack(
    id: 'gr_538',
    title: 'گل‌های رنگارنگ ۵۳۸ — همایون (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_538.mp3',
  ),
  GolhaTrack(
    id: 'gr_539',
    title: 'گل‌های رنگارنگ ۵۳۹ — شور (اکبر گلپایگانی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_539.mp3',
  ),
  GolhaTrack(
    id: 'gr_540',
    title: 'گل‌های رنگارنگ ۵۴۰ — نوا (محمودی خوانساری، هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • نوا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_540.mp3',
  ),
  GolhaTrack(
    id: 'gr_541',
    title: 'گل‌های رنگارنگ ۵۴۱ — افشاری (جمال وفایی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['جمال وفایی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_541.mp3',
  ),
  GolhaTrack(
    id: 'gr_541b',
    title: 'گل‌های رنگارنگ ۵۴۱ب — افشاری (جمال وفایی، الهه، محمدرضا شجریان)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['جمال وفایی', 'الهه', 'محمدرضا شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_541B.mp3',
  ),
  GolhaTrack(
    id: 'gr_542',
    title: 'گل‌های رنگارنگ ۵۴۲ — ماهور (ایرج، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ایرج', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_542.mp3',
  ),
  GolhaTrack(
    id: 'gr_543',
    title: 'گل‌های رنگارنگ ۵۴۳ — همایون (ایرج، سیما بینا)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ایرج', 'سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_543.mp3',
  ),
  GolhaTrack(
    id: 'gr_544',
    title: 'گل‌های رنگارنگ ۵۴۴ — ابوعطا (عبدالوهاب شهیدی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_544.mp3',
  ),
  GolhaTrack(
    id: 'gr_545',
    title: 'گل‌های رنگارنگ ۵۴۵ — بیات اصفهان (اکبر گلپایگانی، مهستی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'مهستی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_545.mp3',
  ),
  GolhaTrack(
    id: 'gr_545b',
    title: 'گل‌های رنگارنگ ۵۴۵ب — بیات اصفهان (اکبر گلپایگانی، مهستی، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'مهستی', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_545B.mp3',
  ),
  GolhaTrack(
    id: 'gr_546',
    title: 'گل‌های رنگارنگ ۵۴۶ — ماهور (محمودی خوانساری، سیما بینا)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_546.mp3',
  ),
  GolhaTrack(
    id: 'gr_547',
    title: 'گل‌های رنگارنگ ۵۴۷ — افشاری (جمال وفایی، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['جمال وفایی', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_547.mp3',
  ),
  GolhaTrack(
    id: 'gr_548',
    title: 'گل‌های رنگارنگ ۵۴۸ — دشتی (هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_548.mp3',
  ),
  GolhaTrack(
    id: 'gr_549',
    title: 'گل‌های رنگارنگ ۵۴۹ — چهارگاه (مرضیه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_549.mp3',
  ),
  GolhaTrack(
    id: 'gr_550',
    title: 'گل‌های رنگارنگ ۵۵۰ — افشاری (رویا، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['رویا', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_550.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (۵۵۱ تا ۵۸۱ — مطابق تصویر و لینک‌های ارسالی)
const List<GolhaTrack> _golhaRangarang551To581Tracks = [
  GolhaTrack(
    id: 'gr_551',
    title: 'گل‌های رنگارنگ ۵۵۱ — بیات ترک (عهدیه، جمال وفایی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'جمال وفایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_551.mp3',
  ),
  GolhaTrack(
    id: 'gr_552',
    title: 'گل‌های رنگارنگ ۵۵۲ — چهارگاه (حسین قوامی، سیما بینا)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_552.mp3',
  ),
  GolhaTrack(
    id: 'gr_553',
    title: 'گل‌های رنگارنگ ۵۵۳ — همایون (ایرج، هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ایرج', 'هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_553.mp3',
  ),
  GolhaTrack(
    id: 'gr_554',
    title: 'گل‌های رنگارنگ ۵۵۴ — دشتی (محمودی خوانساری، سیما بینا)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_554.mp3',
  ),
  GolhaTrack(
    id: 'gr_556',
    title: 'گل‌های رنگارنگ ۵۵۶ — بیات اصفهان (اکبر گلپایگانی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_556.mp3',
  ),
  GolhaTrack(
    id: 'gr_557',
    title: 'گل‌های رنگارنگ ۵۵۷ — ماهور (محمودی خوانساری، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_557.mp3',
  ),
  GolhaTrack(
    id: 'gr_557b',
    title: 'گل‌های رنگارنگ ۵۵۷ب — ماهور (محمودی خوانساری، الهه، جمال وفایی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'الهه', 'جمال وفایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_557B.mp3',
  ),
  GolhaTrack(
    id: 'gr_558',
    title: 'گل‌های رنگارنگ ۵۵۸ — چهارگاه (عبدالوهاب شهیدی، مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی', 'مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_558.mp3',
  ),
  GolhaTrack(
    id: 'gr_559',
    title: 'گل‌های رنگارنگ ۵۵۹ — ماهور (جمال وفایی، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['جمال وفایی', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_559.mp3',
  ),
  GolhaTrack(
    id: 'gr_559b',
    title: 'گل‌های رنگارنگ ۵۵۹ب — ماهور (جمال وفایی، عهدیه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['جمال وفایی', 'عهدیه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_559B.mp3',
  ),
  GolhaTrack(
    id: 'gr_560',
    title: 'گل‌های رنگارنگ ۵۶۰ — چهارگاه (محمودی خوانساری، مهستی)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'مهستی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_560.mp3',
  ),
  GolhaTrack(
    id: 'gr_561',
    title: 'گل‌های رنگارنگ ۵۶۱ — ماهور (هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_561.mp3',
  ),
  GolhaTrack(
    id: 'gr_562',
    title: 'گل‌های رنگارنگ ۵۶۲ — دشتی (عبدالوهاب شهیدی، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_562.mp3',
  ),
  GolhaTrack(
    id: 'gr_562b',
    title: 'گل‌های رنگارنگ ۵۶۲ب — دشتی (عبدالوهاب شهیدی، عهدیه، محمدرضا شجریان)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی', 'عهدیه', 'محمدرضا شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_562B.mp3',
  ),
  GolhaTrack(
    id: 'gr_563',
    title: 'گل‌های رنگارنگ ۵۶۳ — شور (جمال وفایی، پروین)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['جمال وفایی', 'پروین'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_563.mp3',
  ),
  GolhaTrack(
    id: 'gr_564',
    title: 'گل‌های رنگارنگ ۵۶۴ — سه‌گاه (محمودی خوانساری، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_564.mp3',
  ),
  GolhaTrack(
    id: 'gr_565',
    title: 'گل‌های رنگارنگ ۵۶۵ — بیات اصفهان (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_565.mp3',
  ),
  GolhaTrack(
    id: 'gr_566',
    title: 'گل‌های رنگارنگ ۵۶۶ — دشتی (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_566.mp3',
  ),
  GolhaTrack(
    id: 'gr_567',
    title: 'گل‌های رنگارنگ ۵۶۷ — دشتی (محمدرضا شجریان، سیما بینا)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمدرضا شجریان', 'سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_567.mp3',
  ),
  GolhaTrack(
    id: 'gr_568',
    title: 'گل‌های رنگارنگ ۵۶۸ — دشتی (حسین قوامی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_568.mp3',
  ),
  GolhaTrack(
    id: 'gr_569',
    title: 'گل‌های رنگارنگ ۵۶۹ — ابوعطا (ایرج، مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ایرج', 'مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_569.mp3',
  ),
  GolhaTrack(
    id: 'gr_569b',
    title: 'گل‌های رنگارنگ ۵۶۹ب — ابوعطا (ایرج، مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ایرج', 'مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_569B.mp3',
  ),
  GolhaTrack(
    id: 'gr_570',
    title: 'گل‌های رنگارنگ ۵۷۰ — شور (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_570.mp3',
  ),
  GolhaTrack(
    id: 'gr_571',
    title: 'گل‌های رنگارنگ ۵۷۱ — بیات اصفهان (عبدالوهاب شهیدی، رویا)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی', 'رویا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_571.mp3',
  ),
  GolhaTrack(
    id: 'gr_572',
    title: 'گل‌های رنگارنگ ۵۷۲ — ابوعطا (حسین قوامی، پروین)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'پروین'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_572.mp3',
  ),
  GolhaTrack(
    id: 'gr_572b',
    title: 'گل‌های رنگارنگ ۵۷۲ب — ابوعطا (حسین قوامی، محمدرضا شجریان، پروین)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'محمدرضا شجریان', 'پروین'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_572B.mp3',
  ),
  GolhaTrack(
    id: 'gr_573',
    title: 'گل‌های رنگارنگ ۵۷۳ — ابوعطا (حسین قوامی، مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_573.mp3',
  ),
  GolhaTrack(
    id: 'gr_574',
    title: 'گل‌های رنگارنگ ۵۷۴ — دشتی (عبدالوهاب شهیدی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_574.mp3',
  ),
  GolhaTrack(
    id: 'gr_574b',
    title: 'گل‌های رنگارنگ ۵۷۴ب — دشتی (محمدرضا شجریان، اکبر گلپایگانی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمدرضا شجریان', 'اکبر گلپایگانی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_574B.mp3',
  ),
  GolhaTrack(
    id: 'gr_575',
    title: 'گل‌های رنگارنگ ۵۷۵ — بیات اصفهان (سیمین غانم، محمدرضا شجریان)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',    singers: ['سیمین غانم', 'محمدرضا شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_575.mp3',  ),
  GolhaTrack(
    id: 'gr_576',
    title: 'گل‌های رنگارنگ ۵۷۶ — سه‌گاه (مهستی، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مهستی', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_576.mp3',
  ),
  GolhaTrack(
    id: 'gr_577',
    title: 'گل‌های رنگارنگ ۵۷۷ — بیات اصفهان (سیما بینا، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_577.mp3',
  ),
  GolhaTrack(
    id: 'gr_578',
    title: 'گل‌های رنگارنگ ۵۷۸ — سه‌گاه (مرضیه، محمدرضا شجریان)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'محمدرضا شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_578.mp3',
  ),
  GolhaTrack(
    id: 'gr_579',
    title: 'گل‌های رنگارنگ ۵۷۹ — نوا (هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • نوا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_579.mp3',
  ),
  GolhaTrack(
    id: 'gr_580',
    title: 'گل‌های رنگارنگ ۵۸۰ — افشاری (هایده، محمدرضا شجریان)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده', 'محمدرضا شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_580.mp3',
  ),
  GolhaTrack(
    id: 'gr_580b',
    title: 'گل‌های رنگارنگ ۵۸۰ب — افشاری (هایده، محمدرضا شجریان)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده', 'محمدرضا شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_580B.mp3',
  ),
  GolhaTrack(
    id: 'gr_581',
    title: 'گل‌های رنگارنگ ۵۸۱ — ابوعطا (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_581.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (سری دوم — ۱۶ قطعه جدید)
const List<GolhaTrack> _golhaRangarangBatch2Tracks = [
  GolhaTrack(
    id: 'gr_batch2_563',
    title: 'گل‌های رنگارنگ ۵۶۳ — شور (جمال وفایی، پروین)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور • ۱۳۵۰',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['جمال وفایی', 'پروین'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_563.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_564',
    title: 'گل‌های رنگارنگ ۵۶۴ — سه‌گاه (محمودی خوانساری، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه • ۱۳۵۰',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_564.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_543',
    title: 'گل‌های رنگارنگ ۵۴۳ — همایون (ایرج، سیما بینا)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون • ۱۳۴۹',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ایرج', 'سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_543.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_544',
    title: 'گل‌های رنگارنگ ۵۴۴ — ابوعطا (عبدالوهاب شهیدی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا • ۱۳۴۹',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_544.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_545',
    title: 'گل‌های رنگارنگ ۵۴۵ — بیات اصفهان (اکبر گلپایگانی، مهستی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان • ۱۳۴۹',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'مهستی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_545.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_509',
    title: 'گل‌های رنگارنگ ۵۰۹ — همایون (عهدیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون • ۱۳۴۸',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_509.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_510',
    title: 'گل‌های رنگارنگ ۵۱۰ — سه‌گاه (الهه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه • ۱۳۴۸',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_510.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_451',
    title: 'گل‌های رنگارنگ ۴۵۱ — دشتی (الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی • ۱۳۴۶',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_451.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_452',
    title: 'گل‌های رنگارنگ ۴۵۲ — همایون (عهدیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون • ۱۳۴۶',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_452.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_413',
    title: 'گل‌های رنگارنگ ۴۱۳ — افشاری (ناهید دایی‌جواد، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری • ۱۳۴۵',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_413.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_415',
    title: 'گل‌های رنگارنگ ۴۱۵ — بیات ترک (پروین، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک • ۱۳۴۵',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_415.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_416',
    title: 'گل‌های رنگارنگ ۴۱۶ — بیات اصفهان (سیما بینا، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان • ۱۳۴۵',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_416.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_327c',
    title: 'گل‌های رنگارنگ ۳۲۷ث — همایون (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون • ۱۳۴۲',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_327C.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_328',
    title: 'گل‌های رنگارنگ ۳۲۸ — بیات ترک (پروین، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک • ۱۳۴۲',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_328.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_308',
    title: 'گل‌های رنگارنگ ۳۰۸ — بیات ترک (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک • ۱۳۴۱',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_308.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_219b',
    title: 'گل‌های رنگارنگ ۲۱۹ب — شور (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور • ۱۳۳۸',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_219B.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (سری سوم — ۱۴ قطعه یکتا، بدون GR_172 تکراری)
const List<GolhaTrack> _golhaRangarangBatch3Tracks = [
  GolhaTrack(
    id: 'gr_batch3_100',
    title: 'گل‌های رنگارنگ ۱۰۰ — ماهور (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_100.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_102',
    title: 'گل‌های رنگارنگ ۱۰۲ — همایون (خاطره پروانه)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['خاطره پروانه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_102.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_103',
    title: 'گل‌های رنگارنگ ۱۰۳ — دشتی (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_103.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_104',
    title: 'گل‌های رنگارنگ ۱۰۴ — همایون (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_104.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_107',
    title: 'گل‌های رنگارنگ ۱۰۷ — سه‌گاه (عبدالعلی وزیری)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالعلی وزیری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_107.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_109',
    title: 'گل‌های رنگارنگ ۱۰۹ — سه‌گاه (بنان، مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان', 'مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_109.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_185',
    title: 'گل‌های رنگارنگ ۱۸۵ — چهارگاه (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_185.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_190',
    title: 'گل‌های رنگارنگ ۱۹۰ — سه‌گاه (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_190.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_195b',
    title: 'گل‌های رنگارنگ ۱۹۵ب — سه‌گاه (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_195B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_196',
    title: 'گل‌های رنگارنگ ۱۹۶ — ابوعطا (الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_196.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_196b',
    title: 'گل‌های رنگارنگ ۱۹۶ب — ابوعطا (اکبر گلپایگانی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_196B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_197',
    title: 'گل‌های رنگارنگ ۱۹۷ — دشتی (مرضیه، بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_197.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_197b',
    title: 'گل‌های رنگارنگ ۱۹۷ب — دشتی (اکبر گلپایگانی، مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_197B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_200',
    title: 'گل‌های رنگارنگ ۲۰۰ — دشتی (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_200.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (سری چهارم — ۲۲ قطعه یکتا، بدون GR_201 و GR_219B تکراری)
const List<GolhaTrack> _golhaRangarangBatch4Tracks = [
  GolhaTrack(
    id: 'gr_batch4_200b',
    title: 'گل‌های رنگارنگ ۲۰۰ب — دشتی (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_200B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_203',
    title: 'گل‌های رنگارنگ ۲۰۳ — سه‌گاه (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_203.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_204',
    title: 'گل‌های رنگارنگ ۲۰۴ — ابوعطا (سید جواد ذبیحی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سید جواد ذبیحی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_204.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_205',
    title: 'گل‌های رنگارنگ ۲۰۵ — افشاری (بنان، حسین قوامی، مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان', 'حسین قوامی', 'مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_205.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_205b',
    title: 'گل‌های رنگارنگ ۲۰۵ب — افشاری (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_205B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_206',
    title: 'گل‌های رنگارنگ ۲۰۶ — سه‌گاه (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_206.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_209',
    title: 'گل‌های رنگارنگ ۲۰۹ — سه‌گاه (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_209.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_209b',
    title: 'گل‌های رنگارنگ ۲۰۹ب — سه‌گاه (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_209B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_210',
    title: 'گل‌های رنگارنگ ۲۱۰ — نوا (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • نوا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_210.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_210b',
    title: 'گل‌های رنگارنگ ۲۱۰ب — نوا (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • نوا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_210B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_211',
    title: 'گل‌های رنگارنگ ۲۱۱ — سه‌گاه (مرضیه، بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_211.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_212',
    title: 'گل‌های رنگارنگ ۲۱۲ — ماهور (حسین قوامی، بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_212.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_213',
    title: 'گل‌های رنگارنگ ۲۱۳ — همایون (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_213.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_214b',
    title: 'گل‌های رنگارنگ ۲۱۴ب — سه‌گاه (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_214B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_215',
    title: 'گل‌های رنگارنگ ۲۱۵ — ماهور (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_215.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_216',
    title: 'گل‌های رنگارنگ ۲۱۶ — سه‌گاه (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_216.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_216b',
    title: 'گل‌های رنگارنگ ۲۱۶ب — سه‌گاه (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_216B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_217',
    title: 'گل‌های رنگارنگ ۲۱۷ — دشتی (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_217.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_217b',
    title: 'گل‌های رنگارنگ ۲۱۷ب — دشتی (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_217B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_218',
    title: 'گل‌های رنگارنگ ۲۱۸ — ابوعطا (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_218.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_219',
    title: 'گل‌های رنگارنگ ۲۱۹ — شور (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_219.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_220b',
    title: 'گل‌های رنگارنگ ۲۲۰ب — دشتی (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_220B.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (سری پنجم — ۲۲ قطعه یکتا، بدون GR_236 تکراری)
const List<GolhaTrack> _golhaRangarangBatch5Tracks = [
  GolhaTrack(
    id: 'gr_batch5_221',
    title: 'گل‌های رنگارنگ ۲۲۱ — ابوعطا (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_221.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_222',
    title: 'گل‌های رنگارنگ ۲۲۲ — همایون (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_222.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_224b',
    title: 'گل‌های رنگارنگ ۲۲۴ب — بیات اصفهان (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_224B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_224c',
    title: 'گل‌های رنگارنگ ۲۲۴ث — بیات اصفهان (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_224C.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_225',
    title: 'گل‌های رنگارنگ ۲۲۵ — افشاری (مرضیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_225.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_226',
    title: 'گل‌های رنگارنگ ۲۲۶ — سه‌گاه (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_226.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_227',
    title: 'گل‌های رنگارنگ ۲۲۷ — ابوعطا (مرضیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_227.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_227b',
    title: 'گل‌های رنگارنگ ۲۲۷ب — ابوعطا (مرضیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_227B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_228',
    title: 'گل‌های رنگارنگ ۲۲۸ — افشاری (بنان، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_228.mp3',
  ),  GolhaTrack(
    id: 'gr_batch5_228b',
    title: 'گل‌های رنگارنگ ۲۲۸ب — افشاری (بنان، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_228B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_228c',
    title: 'گل‌های رنگارنگ ۲۲۸ث — افشاری (بنان، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_228C.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_229',
    title: 'گل‌های رنگارنگ ۲۲۹ — بیات زند (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات زند',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_229.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_230',
    title: 'گل‌های رنگارنگ ۲۳۰ — دشتی (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_230.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_231',
    title: 'گل‌های رنگارنگ ۲۳۱ — سه‌گاه (مرضیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_231.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_232',
    title: 'گل‌های رنگارنگ ۲۳۲ — دشتی (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_232.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_233',
    title: 'گل‌های رنگارنگ ۲۳۳ — سه‌گاه (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_233.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_234',
    title: 'گل‌های رنگارنگ ۲۳۴ — دشتی (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_234.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_235',
    title: 'گل‌های رنگارنگ ۲۳۵ — بیات اصفهان (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_235.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_236b',
    title: 'گل‌های رنگارنگ ۲۳۶ب — دشتی (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_236B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_237',
    title: 'گل‌های رنگارنگ ۲۳۷ — ماهور (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_237.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_238',
    title: 'گل‌های رنگارنگ ۲۳۸ — بیات اصفهان (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_238.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_239',
    title: 'گل‌های رنگارنگ ۲۳۹ — بیات اصفهان (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_239.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_240',
    title: 'گل‌های رنگارنگ ۲۴۰ — افشاری (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_240.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (سری ششم — ۲۲ قطعه یکتا، بدون GR_256 تکراری)
const List<GolhaTrack> _golhaRangarangBatch6Tracks = [
  GolhaTrack(
    id: 'gr_batch6_241',
    title: 'گل‌های رنگارنگ ۲۴۱ — دشتی (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_241.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_241b',
    title: 'گل‌های رنگارنگ ۲۴۱ب — دشتی (محمودی خوانساری، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_241B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_241c',
    title: 'گل‌های رنگارنگ ۲۴۱ث — دشتی (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_241C.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_242',
    title: 'گل‌های رنگارنگ ۲۴۲ — شور (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_242.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_243',
    title: 'گل‌های رنگارنگ ۲۴۳ — بیات اصفهان (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_243.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_244',
    title: 'گل‌های رنگارنگ ۲۴۴ — همایون (مرضیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_244.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_245',
    title: 'گل‌های رنگارنگ ۲۴۵ — همایون (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_245.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_246',
    title: 'گل‌های رنگارنگ ۲۴۶ — دشتی (اکبر گلپایگانی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_246.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_246b',
    title: 'گل‌های رنگارنگ ۲۴۶ب — دشتی (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_246B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_247',
    title: 'گل‌های رنگارنگ ۲۴۷ — افشاری (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_247.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_248',
    title: 'گل‌های رنگارنگ ۲۴۸ — چهارگاه (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_248.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_249',
    title: 'گل‌های رنگارنگ ۲۴۹ — شور (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_249.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_250',
    title: 'گل‌های رنگارنگ ۲۵۰ — دشتی (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_250.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_251',
    title: 'گل‌های رنگارنگ ۲۵۱ — همایون (بنان، حسین قوامی، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان', 'حسین قوامی', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_251.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_252',
    title: 'گل‌های رنگارنگ ۲۵۲ — همایون (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_252.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_254',
    title: 'گل‌های رنگارنگ ۲۵۴ — بیات اصفهان (مرضیه، بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_254.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_257',
    title: 'گل‌های رنگارنگ ۲۵۷ — بیات اصفهان (مرضیه، بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_257.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_258',
    title: 'گل‌های رنگارنگ ۲۵۸ — افشاری (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_258.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_259',
    title: 'گل‌های رنگارنگ ۲۵۹ — افشاری (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_259.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_260',
    title: 'گل‌های رنگارنگ ۲۶۰ — افشاری (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_260.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_261',
    title: 'گل‌های رنگارنگ ۲۶۱ — دشتی (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_261.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_262',
    title: 'گل‌های رنگارنگ ۲۶۲ — ماهور (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_262.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (سری هفتم — ۲۵ قطعه یکتا)
const List<GolhaTrack> _golhaRangarangBatch7Tracks = [
  GolhaTrack(
    id: 'gr_batch7_263',
    title: 'گل‌های رنگارنگ ۲۶۳ — ماهور (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_263.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_264b',
    title: 'گل‌های رنگارنگ ۲۶۴ب — دشتی (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_264B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_265',
    title: 'گل‌های رنگارنگ ۲۶۵ — بیات اصفهان (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_265.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_266',
    title: 'گل‌های رنگارنگ ۲۶۶ — دشتی (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_266.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_266b',
    title: 'گل‌های رنگارنگ ۲۶۶ب — دشتی (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_266B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_267',
    title: 'گل‌های رنگارنگ ۲۶۷ — بیات اصفهان (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_267.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_269',
    title: 'گل‌های رنگارنگ ۲۶۹ — دشتی (سیما بینا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_269.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_270',
    title: 'گل‌های رنگارنگ ۲۷۰ — همایون (پروین، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_270.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_270b',
    title: 'گل‌های رنگارنگ ۲۷۰ب — همایون (پروین، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_270B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_271',
    title: 'گل‌های رنگارنگ ۲۷۱ — ابوعطا (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_271.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_275',
    title: 'گل‌های رنگارنگ ۲۷۵ — سه‌گاه (حسین قوامی، پروین)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'پروین'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_275.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_275b',
    title: 'گل‌های رنگارنگ ۲۷۵ب — سه‌گاه (پروین، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_275B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_276',
    title: 'گل‌های رنگارنگ ۲۷۶ — همایون (روح‌بخش، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['روح‌بخش', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_276.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_277',
    title: 'گل‌های رنگارنگ ۲۷۷ — سه‌گاه (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_277.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_278',
    title: 'گل‌های رنگارنگ ۲۷۸ — همایون (پروین، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_278.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_280',
    title: 'گل‌های رنگارنگ ۲۸۰ — ماهور (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_280.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_281',
    title: 'گل‌های رنگارنگ ۲۸۱ — بیات ترک (پروین، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_281.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_282',
    title: 'گل‌های رنگارنگ ۲۸۲ — ماهور (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_282.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_283',
    title: 'گل‌های رنگارنگ ۲۸۳ — ماهور (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_283.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_285',
    title: 'گل‌های رنگارنگ ۲۸۵ — ابوعطا (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_285.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_286',
    title: 'گل‌های رنگارنگ ۲۸۶ — افشاری (مرضیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_286.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_286b',
    title: 'گل‌های رنگارنگ ۲۸۶ب — نوا (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • نوا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_286B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_287',
    title: 'گل‌های رنگارنگ ۲۸۷ — ابوعطا (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_287.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_288',
    title: 'گل‌های رنگارنگ ۲۸۸ — ماهور (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_288.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_290',
    title: 'گل‌های رنگارنگ ۲۹۰ — بیات ترک (روح‌بخش، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['روح‌بخش', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_290.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (سری هشتم — ۱۷ قطعه یکتا، بدون GR_308 و GR_309 تکراری)
const List<GolhaTrack> _golhaRangarangBatch8Tracks = [
  GolhaTrack(
    id: 'gr_batch8_291',
    title: 'گل‌های رنگارنگ ۲۹۱ — شور (مرضیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_291.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_293',
    title: 'گل‌های رنگارنگ ۲۹۳ — ماهور (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_293.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_293b',
    title: 'گل‌های رنگارنگ ۲۹۳ب — ماهور (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_293B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_296',
    title: 'گل‌های رنگارنگ ۲۹۶ — شور (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_296.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_297',
    title: 'گل‌های رنگارنگ ۲۹۷ — چهارگاه (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_297.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_298',
    title: 'گل‌های رنگارنگ ۲۹۸ — سه‌گاه (پروین، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_298.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_299',
    title: 'گل‌های رنگارنگ ۲۹۹ — ماهور (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_299.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_300',
    title: 'گل‌های رنگارنگ ۳۰۰ — دشتی (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',    url: '$_golhaProgramBase/GR_300.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_302',
    title: 'گل‌های رنگارنگ ۳۰۲ — ماهور (الهه، عبدالوهاب شهیدی)',    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_302.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_303',
    title: 'گل‌های رنگارنگ ۳۰۳ — همایون (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_303.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_305',
    title: 'گل‌های رنگارنگ ۳۰۵ — افشاری (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_305.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_310',
    title: 'گل‌های رنگارنگ ۳۱۰ — سه‌گاه (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_310.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_311',
    title: 'گل‌های رنگارنگ ۳۱۱ — شور (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_311.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_312',
    title: 'گل‌های رنگارنگ ۳۱۲ — افشاری (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_312.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_314',
    title: 'گل‌های رنگارنگ ۳۱۴ — سه‌گاه (پروین، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_314.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_316',
    title: 'گل‌های رنگارنگ ۳۱۶ — ابوعطا (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_316.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_318',
    title: 'گل‌های رنگارنگ ۳۱۸ — بیات ترک (پروین، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_318.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (سری نهم — ۲۱ قطعه یکتا، بدون GR_327C و GR_328 تکراری)
const List<GolhaTrack> _golhaRangarangBatch9Tracks = [
  GolhaTrack(
    id: 'gr_batch9_319',
    title: 'گل‌های رنگارنگ ۳۱۹ — دشتی (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_319.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_319b',
    title: 'گل‌های رنگارنگ ۳۱۹ب — دشتی (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_319B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_321',
    title: 'گل‌های رنگارنگ ۳۲۱ — ابوعطا (سیما بینا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_321.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_323',
    title: 'گل‌های رنگارنگ ۳۲۳ — ماهور (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_323.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_325',
    title: 'گل‌های رنگارنگ ۳۲۵ — ماهور (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_325.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_326',
    title: 'گل‌های رنگارنگ ۳۲۶ — ماهور (پوران، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_326.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_327',
    title: 'گل‌های رنگارنگ ۳۲۷ — همایون (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_327.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_327b',
    title: 'گل‌های رنگارنگ ۳۲۷ب — همایون (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_327B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_330',
    title: 'گل‌های رنگارنگ ۳۳۰ — افشاری (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_330.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_333',
    title: 'گل‌های رنگارنگ ۳۳۳ — بیات اصفهان (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_333.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_334',
    title: 'گل‌های رنگارنگ ۳۳۴ — بیات اصفهان (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_334.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_337',
    title: 'گل‌های رنگارنگ ۳۳۷ — سه‌گاه (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_337.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_338',
    title: 'گل‌های رنگارنگ ۳۳۸ — ماهور (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_338.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_338b',
    title: 'گل‌های رنگارنگ ۳۳۸ب — ماهور (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_338B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_342',
    title: 'گل‌های رنگارنگ ۳۴۲ — شور (سیما بینا، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_342.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_345',
    title: 'گل‌های رنگارنگ ۳۴۵ — دشتی (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_345.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_345b',
    title: 'گل‌های رنگارنگ ۳۴۵ب — دشتی (الهه، عبدالوهاب شهیدی، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_345B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_346',
    title: 'گل‌های رنگارنگ ۳۴۶ — بیات زند (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات زند',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_346.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_348',
    title: 'گل‌های رنگارنگ ۳۴۸ — چهارگاه (پروین، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_348.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_348b',
    title: 'گل‌های رنگارنگ ۳۴۸ب — چهارگاه (پروین، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_348B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_350',
    title: 'گل‌های رنگارنگ ۳۵۰ — ماهور (پوران، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_350.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (سری دهم — ۳۲ قطعه یکتا، بدون GR_392 و GR_413/415/416/417 تکراری)
const List<GolhaTrack> _golhaRangarangBatch10Tracks = [
  GolhaTrack(
    id: 'gr_batch10_351',
    title: 'گل‌های رنگارنگ ۳۵۱ — نوا (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • نوا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_351.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_354',
    title: 'گل‌های رنگارنگ ۳۵۴ — دشتی (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_354.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_355',
    title: 'گل‌های رنگارنگ ۳۵۵ — افشاری (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_355.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_358',
    title: 'گل‌های رنگارنگ ۳۵۸ — بیات اصفهان (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_358.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_359',
    title: 'گل‌های رنگارنگ ۳۵۹ — ماهور (پوران، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_359.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_363',
    title: 'گل‌های رنگارنگ ۳۶۳ — بیات ترک (پوران، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_363.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_370',
    title: 'گل‌های رنگارنگ ۳۷۰ — ماهور (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_370.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_370b',
    title: 'گل‌های رنگارنگ ۳۷۰ب — ماهور (پوران، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_370B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_371',
    title: 'گل‌های رنگارنگ ۳۷۱ — ابوعطا (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_371.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_373',
    title: 'گل‌های رنگارنگ ۳۷۳ — ابوعطا (پروین، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_373.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_375',
    title: 'گل‌های رنگارنگ ۳۷۵ — همایون (عهدیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_375.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_378',
    title: 'گل‌های رنگارنگ ۳۷۸ — ماهور (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_378.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_379',
    title: 'گل‌های رنگارنگ ۳۷۹ — سه‌گاه (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_379.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_380',
    title: 'گل‌های رنگارنگ ۳۸۰ — دشتی (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_380.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_381',
    title: 'گل‌های رنگارنگ ۳۸۱ — افشاری (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_381.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_381b',
    title: 'گل‌های رنگارنگ ۳۸۱ب — افشاری (الهه، حسین قوامی، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_381B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_383',
    title: 'گل‌های رنگارنگ ۳۸۳ — دشتی (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_383.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_384',
    title: 'گل‌های رنگارنگ ۳۸۴ — سه‌گاه (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_384.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_384b',
    title: 'گل‌های رنگارنگ ۳۸۴ب — سه‌گاه (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_384B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_385',
    title: 'گل‌های رنگارنگ ۳۸۵ — دشتی (پوران، عبدالوهاب شهیدی، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_385.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_387',
    title: 'گل‌های رنگارنگ ۳۸۷ — ماهور (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_387.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_387b',
    title: 'گل‌های رنگارنگ ۳۸۷ب — ماهور (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_387B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_392b',
    title: 'گل‌های رنگارنگ ۳۹۲ب — سه‌گاه (ناهید دایی‌جواد)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_392B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_395',
    title: 'گل‌های رنگارنگ ۳۹۵ — ابوعطا (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_395.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_398',
    title: 'گل‌های رنگارنگ ۳۹۸ — ماهور (سیما بینا، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_398.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_401',
    title: 'گل‌های رنگارنگ ۴۰۱ — سه‌گاه (شهین‌دخت شبیری، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['شهین‌دخت شبیری', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_401.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_403',
    title: 'گل‌های رنگارنگ ۴۰۳ — افشاری (ناهید دایی‌جواد، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_403.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_407',
    title: 'گل‌های رنگارنگ ۴۰۷ — ابوعطا، دشتی (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا، دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_407.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_408',
    title: 'گل‌های رنگارنگ ۴۰۸ — دشتی (ناهید دایی‌جواد، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_408.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_418',
    title: 'گل‌های رنگارنگ ۴۱۸ — بیات اصفهان (عهدیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_418.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_419',
    title: 'گل‌های رنگارنگ ۴۱۹ — دشتی (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_419.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_420',
    title: 'گل‌های رنگارنگ ۴۲۰ — چهارگاه (مهستی، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مهستی', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_420.mp3',
  ),
];

// مجموعه «پنجاه سال موسیقی ایرانی ۳» (50sal — ۱۳ قطعه مطابق تصویر جلد و فهرست)
const List<GolhaTrack> _fiftyYears3Tracks = [
  GolhaTrack(
    id: 'fifty_years_3_01',
    title: 'مرضیه — خدا کنه که خوابم نبره (۰۴:۴۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track1.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_02',
    title: 'حمیرا — به دنبال دل (۰۵:۲۰)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track10.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_03',
    title: 'مهستی — آن که دلم را (۰۳:۱۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['مهستی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track11.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_04',
    title: 'هایده — رفتم (۰۳:۰۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track12.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_05',
    title: 'پوران — کیه کیه در می‌زنه (۰۳:۰۰)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['پوران'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track13.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_06',
    title: 'الهه — کعبه دل‌ها (۰۷:۲۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track2.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_07',
    title: 'پروین — غوغای ستارگان (۰۸:۴۳)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',    singers: ['پروین'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track3.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_08',    title: 'یاسمین — هر که دیدم یاری داره (۰۵:۵۶)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['یاسمین'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track4.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_09',
    title: 'فرح — انتظار (۰۳:۵۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['فرح'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track5.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_10',
    title: 'دلکش — مهمانت کنم (۰۷:۲۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['دلکش'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track6.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_11',
    title: 'شمس — نرگس شیراز (۰۶:۲۶)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['شمس'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track7.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_12',
    title: 'ملوک ضرابی — رعنا (۰۶:۴۸)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['ملوک ضرابی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track8.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_13',
    title: 'روح‌بخش — دم کاراز بودم (۰۷:۰۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['روح‌بخش'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track9.mp3',
  ),
];

// مجموعه «پنجاه سال موسیقی ایرانی ۴» (50sal4 — ۱۲ قطعه مطابق تصویر جلد)
const List<GolhaTrack> _fiftyYears4Tracks = [
  GolhaTrack(
    id: 'fifty_years_4_01',
    title: 'امین‌الله رشیدی — سپیده (۰۴:۱۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['امین‌الله رشیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_02',
    title: 'عبدالوهاب شهیدی — از تو بگذشتم (۰۸:۴۰)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_03',
    title: 'سیاوش شجریان — سایه‌لرزان (۰۶:۰۶)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['سیاوش شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_04',
    title: 'اکبر گلپایگانی — هوس میکده (۰۵:۰۴)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_05',
    title: 'محمودی خوانساری — دعای دل (۰۶:۴۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track05.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_06',
    title: 'حسین قوامی — جوانی (۰۷:۲۷)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track06.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_07',
    title: 'غلامحسین بنان — هستی (۰۷:۲۳)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['غلامحسین بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track07.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_08',
    title: 'عبدالعلی وزیری — بی‌خبر (۰۶:۵۷)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['عبدالعلی وزیری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track08.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_09',
    title: 'داریوش رفیعی — شب انتظار (۰۳:۵۰)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['داریوش رفیعی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track09.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_10',
    title: 'جواد بدیع‌زاده — گل پونه (۰۳:۴۰)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['جواد بدیع‌زاده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track10.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_11',
    title: 'تاج اصفهانی — رنگ‌های طبیعت (۰۶:۱۸)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['تاج اصفهانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track11.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_12',
    title: 'اقبال آذر — چه شورها (۰۳:۵۰)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['اقبال آذر'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track12.mp3',
  ),
];

// مجموعه «پنجاه سال موسیقی ایرانی ۱۰» (50sal.music10_201309 — ۱۹ قطعه مطابق تصویر جلد)
const List<GolhaTrack> _fiftyYears10Tracks = [
  GolhaTrack(
    id: 'fifty_years_10_01',
    title: 'جمال وفایی — تیروم تیروم (۰۵:۳۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['جمال وفایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_02',
    title: 'عهدیه — خاطرخواه (۰۳:۳۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_03',
    title: 'نعمت‌الله آغاسی — مرو با دیگری (۰۳:۴۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['نعمت‌الله آغاسی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_04',
    title: 'سوسن — نمیشه (۰۴:۱۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['سوسن'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_05',
    title: 'علی نظری — نازی (۰۴:۱۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['علی نظری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track05.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_06',
    title: 'روح‌پرور — تنگه دلت (۰۴:۵۸)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['روح‌پرور'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track06.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_07',
    title: 'داوود مقامی — وای عمرم سر اومد (۰۶:۴۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['داوود مقامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track07.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_08',
    title: 'ایرج مهدیان — آسمون کبود (۰۴:۴۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['ایرج مهدیان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track08.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_09',
    title: 'گیتی — گل مریم (۰۴:۳۴)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['گیتی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track09.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_10',
    title: 'امیر رسایی — دستمال دستت (۰۳:۵۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['امیر رسایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track10.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_11',
    title: 'پوران — اشکم دونه دونه (۰۵:۱۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['پوران'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track11.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_12',
    title: 'منوچهر سخایی — کلاغا (۰۳:۳۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['منوچهر سخایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track12.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_13',
    title: 'فیروزه — شاخه سنبل (۰۳:۴۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['فیروزه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track13.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_14',
    title: 'حسن شجاعی — میخانه (۰۳:۱۴)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['حسن شجاعی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track14.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_15',
    title: 'ایرج — الف - ب (۰۲:۵۶)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track15.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_16',
    title: 'الهه — پاشنه طلا (۰۴:۲۴)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track16.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_17',
    title: 'تاجیک — نخلستان (۰۴:۰۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['تاجیک'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track17.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_18',
    title: 'قاسم جبلی — مریم (۰۴:۱۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['قاسم جبلی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track18.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_19',
    title: 'حسین همدانیان — باباکرم (۰۳:۱۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['حسین همدانیان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track19.mp3',
  ),
];

// مجموعه «پنجاه سال موسیقی ایرانی ۵» (50sal5 — ۱۳ قطعه مطابق تصویر جلد)
const List<GolhaTrack> _fiftyYears5Tracks = [
  GolhaTrack(
    id: 'fifty_years_5_01',
    title: 'دلکش — بازگشته (۰۶:۰۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['دلکش'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_02',
    title: 'مرضیه — مینای شکسته (۰۷:۱۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_03',
    title: 'الهه — زمانۀ ما (۰۷:۴۷)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_04',
    title: 'پروین — پیک سحری (۰۶:۳۴)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['پروین'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_05',
    title: 'پوران — دستی نگیرد دست من (۰۶:۰۰)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['پوران'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track05.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_06',
    title: 'رؤیا — دل بی‌گناه (۰۶:۴۴)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['رؤیا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track06.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_07',
    title: 'ناهید — غروب کوهستان (۰۳:۰۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['ناهید'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track07.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_08',
    title: 'فرح — سوز ساز (۰۶:۱۸)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['فرح'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track08.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_09',
    title: 'شمس — می‌ و مینا (۰۴:۳۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['شمس'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track09.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_10',
    title: 'روانبخش — گله از تو (۰۴:۳۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['روانبخش'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track10.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_11',
    title: 'ملوک ضرابی — بیدل (۰۶:۴۳)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['ملوک ضرابی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track11.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_12',
    title: 'روح‌انگیز — چه شود گر فلکی (۰۳:۵۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['روح‌انگیز'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track12.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_13',
    title: 'قمرالملوک وزیری — نرگس مست (۰۳:۳۵)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['قمرالملوک وزیری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track13.mp3',
  ),
];

// مجموعه «پنجاه سال موسیقی ایرانی ۹» (50salmusic9 — ۱۲ قطعه مطابق تصویر جلد)
const List<GolhaTrack> _fiftyYears9Tracks = [
  GolhaTrack(
    id: 'fifty_years_9_01',
    title: 'الهه — فریب (۰۳:۳۶)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track00.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_02',
    title: 'دلکش — عاشقم من (۰۵:۲۴)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['دلکش'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_03',
    title: 'سیمین غانم — از تو تنها شدم (۰۶:۰۸)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['سیمین غانم'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_04',
    title: 'پری زنگنه — پاییز (۰۳:۵۴)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['پری زنگنه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_05',
    title: 'گوگوش — دل تنگم بناله (۰۶:۰۷)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['گوگوش'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_06',
    title: 'هایده — تنها با گل‌ها (۰۵:۰۷)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track05.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_07',
    title: 'عهدیه — عاشق شدم من (۰۵:۳۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track06.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_08',
    title: 'پوران — زندگی (۰۵:۵۶)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['پوران'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track07.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_09',
    title: 'سیما بینا — پرستوی ناز من (۰۴:۵۶)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track09.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_10',
    title: 'گیتی — داره می‌سوزه تنم (۰۶:۱۳)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['گیتی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track10.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_11',
    title: 'رامش — می‌تونی مشت منو وا بکنی (۰۴:۴۵)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['رامش'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track11.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_12',
    title: 'یلی — عروسک شکسته (۰۶:۱۸)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['یلی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track12.mp3',
  ),
];

const List<GolhaTrack> _autoOnlineTraditionalTracks = [
  GolhaTrack(
    id: 'radio_golha_01',
    title: 'گل‌های رنگارنگ ۴۷۰ — هایده و تجویدی',
    modeOrAvaz: 'برنامه گل‌ها • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده', 'تجویدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/golh.hayede/470%20GOLHAYE%20RANGARANG%20HAYDEH%20TAJVIDI.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_02',
    title: 'گل‌های رنگارنگ ۴۹۵ — هایده و تجویدی',
    modeOrAvaz: 'برنامه گل‌ها • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده', 'تجویدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/golh.hayede/495-GOLHAYE%20RANGARANG-HAYDEH%20-%20TAJVIDI.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_03',
    title: 'گل‌های رنگارنگ ۵۰۶ — قوامی و هایده',
    modeOrAvaz: 'برنامه گل‌ها • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://music.golhaprogram.com/GR_506.mp3',
  ),
  ..._golhaRangarangAzarTracks,
  ..._golhaRangarangBatch2Tracks,
  ..._golhaRangarangBatch3Tracks,
  ..._golhaRangarangBatch4Tracks,
  ..._golhaRangarangBatch5Tracks,
  ..._golhaRangarangBatch6Tracks,
  ..._golhaRangarangBatch7Tracks,
  ..._golhaRangarangBatch8Tracks,
  ..._golhaRangarangBatch9Tracks,
  ..._golhaRangarangBatch10Tracks,
  ..._golhaRangarang421To510Tracks,
  ..._golhaRangarang510bTo550Tracks,
  ..._golhaRangarang551To581Tracks,
  GolhaTrack(
    id: 'radio_golha_04',
    title: 'گل‌های تازه — بیات ترک (شجریان)',
    modeOrAvaz: 'برنامه گل‌ها • بیات ترک',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمدرضا شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/GolhayeTaze/GT%20001.mp3',
  ),
  GolhaTrack(    id: 'radio_golha_05',
    title: 'گل‌های تازه — همایون (شجریان)',
    modeOrAvaz: 'برنامه گل‌ها • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمدرضا شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',    url: 'https://archive.org/download/GolhayeTaze/GT%20005.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_06',
    title: 'برگ سبز — شور (بنان)',
    modeOrAvaz: 'برنامه گل‌ها • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['غلامحسین بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/BargeSabz/BS%20001.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_07',
    title: 'برگ سبز — سه‌گاه (قوامی)',
    modeOrAvaz: 'برنامه گل‌ها • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/BargeSabz/BS%20010.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_08',
    title: 'گل‌های صحرایی — دشتی (سیما بینا)',
    modeOrAvaz: 'برنامه گل‌ها • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/GolhayeSahrayi/GS%20001.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_09',
    title: 'یک شاخه گل — افشاری (شهیدی)',
    modeOrAvaz: 'برنامه گل‌ها • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/YekShakheGol/YSG%20001.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_10',
    title: 'گل‌های جاویدان — ماهور (گلپا)',
    modeOrAvaz: 'برنامه گل‌ها • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/GolhayeJavidan/GJ%20001.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_11',
    title: 'گل‌های رنگارنگ — ابوعطا (الهه)',
    modeOrAvaz: 'برنامه گل‌ها • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/GolhayeRangarang/GR%20400.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_12',
    title: 'گل‌های رنگارنگ — بیات اصفهان (مرضیه)',
    modeOrAvaz: 'برنامه گل‌ها • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/GolhayeRangarang/GR%20320.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_01',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۰۱',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_02',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۰۲',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_03',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۰۳',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_04',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۰۴',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_05',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۰۵',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track05.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_06',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۰۶',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track06.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_07',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۰۷',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track07.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_08',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۰۸',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track08.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_09',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۰۹',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track09.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_10',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۱۰',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track10.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_11',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۱۱',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track11.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_12',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۱۲',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track12.mp3',
  ),
  ..._fiftyYears3Tracks,
  ..._fiftyYears4Tracks,
  ..._fiftyYears5Tracks,
  ..._fiftyYears9Tracks,
  ..._fiftyYears10Tracks,
  GolhaTrack(
    id: 'radio_parisa_01',
    title: 'پریسا — آواز و تصنیف سنتی ۰۱',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/01.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_02',
    title: 'پریسا — آواز و تصنیف سنتی ۰۲',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/02.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_03',
    title: 'پریسا — آواز و تصنیف سنتی ۰۳',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/03.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_04',
    title: 'پریسا — آواز و تصنیف سنتی ۰۴',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/04.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_05',
    title: 'پریسا — آواز و تصنیف سنتی ۰۵',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/05.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_06',
    title: 'پریسا — آواز و تصنیف سنتی ۰۶',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/06.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_07',
    title: 'پریسا — آواز و تصنیف سنتی ۰۷',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/07.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_08',
    title: 'پریسا — آواز و تصنیف سنتی ۰۸',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/08.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_09',
    title: 'پریسا — آواز و تصنیف سنتی ۰۹',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/09.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_10',
    title: 'پریسا — آواز و تصنیف سنتی ۱۰',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/10.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_11',
    title: 'پریسا — آواز و تصنیف سنتی ۱۱',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/11.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_12',
    title: 'پریسا — آواز و تصنیف سنتی ۱۲',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/12.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_01',
    title: 'موسیقی فارس رادیو ایران — قطعه ۰۱',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/01.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_02',
    title: 'موسیقی فارس رادیو ایران — قطعه ۰۲',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/02.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_03',
    title: 'موسیقی فارس رادیو ایران — قطعه ۰۳',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/03.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_04',
    title: 'موسیقی فارس رادیو ایران — قطعه ۰۴',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/04.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_05',
    title: 'موسیقی فارس رادیو ایران — قطعه ۰۵',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/05.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_06',
    title: 'موسیقی فارس رادیو ایران — قطعه ۰۶',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/06.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_07',
    title: 'موسیقی فارس رادیو ایران — قطعه ۰۷',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/07.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_08',
    title: 'موسیقی فارس رادیو ایران — قطعه ۰۸',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/08.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_09',
    title: 'موسیقی فارس رادیو ایران — قطعه ۰۹',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/09.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_10',
    title: 'موسیقی فارس رادیو ایران — قطعه ۱۰',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/10.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_11',
    title: 'موسیقی فارس رادیو ایران — قطعه ۱۱',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/11.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_12',
    title: 'موسیقی فارس رادیو ایران — قطعه ۱۲',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/12.mp3',
  ),
  GolhaTrack(
    id: 'radio_marzieh_01',
    title: 'مرضیه — آواز و تصنیف سنتی ۰۱',
    modeOrAvaz: 'آرشیو مرضیه • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/01.mp3',
  ),
  GolhaTrack(
    id: 'radio_marzieh_02',
    title: 'مرضیه — آواز و تصنیف سنتی ۰۲',
    modeOrAvaz: 'آرشیو مرضیه • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/02.mp3',
  ),
  GolhaTrack(
    id: 'radio_marzieh_03',
    title: 'مرضیه — آواز و تصنیف سنتی ۰۳',
    modeOrAvaz: 'آرشیو مرضیه • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/03.mp3',
  ),
  GolhaTrack(
    id: 'radio_marzieh_04',
    title: 'مرضیه — آواز و تصنیف سنتی ۰۴',
    modeOrAvaz: 'آرشیو مرضیه • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/04.mp3',
  ),
  GolhaTrack(
    id: 'radio_marzieh_05',
    title: 'مرضیه — آواز و تصنیف سنتی ۰۵',
    modeOrAvaz: 'آرشیو مرضیه • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/05.mp3',
  ),
  GolhaTrack(
    id: 'radio_marzieh_06',
    title: 'مرضیه — آواز و تصنیف سنتی ۰۶',
    modeOrAvaz: 'آرشیو مرضیه • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/06.mp3',
  ),
  GolhaTrack(
    id: 'radio_marzieh_07',
    title: 'مرضیه — آواز و تصنیف سنتی ۰۷',
    modeOrAvaz: 'آرشیو مرضیه • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/07.mp3',
  ),
  GolhaTrack(
    id: 'radio_marzieh_08',
    title: 'مرضیه — آواز و تصنیف سنتی ۰۸',
    modeOrAvaz: 'آرشیو مرضیه • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/08.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty7_01',
    title: 'پنجاه سال موسیقی ۷ — قطعه ۰۱',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty7_02',
    title: 'پنجاه سال موسیقی ۷ — قطعه ۰۲',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty7_03',
    title: 'پنجاه سال موسیقی ۷ — قطعه ۰۳',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty7_04',
    title: 'پنجاه سال موسیقی ۷ — قطعه ۰۴',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty7_05',
    title: 'پنجاه سال موسیقی ۷ — قطعه ۰۵',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track05.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty7_06',
    title: 'پنجاه سال موسیقی ۷ — قطعه ۰۶',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track06.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty8_01',
    title: 'پنجاه سال موسیقی ۸ — قطعه ۰۱',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty8_02',
    title: 'پنجاه سال موسیقی ۸ — قطعه ۰۲',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty8_03',
    title: 'پنجاه سال موسیقی ۸ — قطعه ۰۳',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty8_04',
    title: 'پنجاه سال موسیقی ۸ — قطعه ۰۴',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty1_01',
    title: 'پنجاه سال موسیقی ۱ — قطعه ۰۱',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears1ArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty1_02',
    title: 'پنجاه سال موسیقی ۱ — قطعه ۰۲',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears1ArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty1_03',
    title: 'پنجاه سال موسیقی ۱ — قطعه ۰۳',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears1ArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty1_04',
    title: 'پنجاه سال موسیقی ۱ — قطعه ۰۴',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears1ArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'radio_hayedeh_satar_01',
    title: 'هایده و ستار — آواز و تصنیف ۰۱',
    modeOrAvaz: 'آرشیو هایده و ستار • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو هایده و ستار',
    singers: ['هایده', 'ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/01.mp3',
  ),
  GolhaTrack(
    id: 'radio_hayedeh_satar_02',
    title: 'هایده و ستار — آواز و تصنیف ۰۲',
    modeOrAvaz: 'آرشیو هایده و ستار • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو هایده و ستار',
    singers: ['هایده', 'ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/02.mp3',
  ),
  GolhaTrack(
    id: 'radio_hayedeh_satar_03',
    title: 'هایده و ستار — آواز و تصنیف ۰۳',
    modeOrAvaz: 'آرشیو هایده و ستار • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو هایده و ستار',
    singers: ['هایده', 'ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/03.mp3',
  ),
  GolhaTrack(
    id: 'radio_hayedeh_satar_04',
    title: 'هایده و ستار — آواز و تصنیف ۰۴',
    modeOrAvaz: 'آرشیو هایده و ستار • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو هایده و ستار',    singers: ['هایده', 'ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/04.mp3',
  ),
];

final List<GolhaTrack> _uniqueAutoOnlineTraditionalTracks =
    _dedupeTracksByUrl(_autoOnlineTraditionalTracks);
typedef LocalPathResolver = String? Function(GolhaTrack track);

class GolhaAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  final AudioPlayer _player = AudioPlayer();
  final List<GolhaTrack> _tracks = List<GolhaTrack>.from(_uniqueAutoOnlineTraditionalTracks);
  LocalPathResolver? localPathResolver;

  int _currentIndex = 0;
  bool _isTransitioning = false;
  bool _completionHandled = false;
  bool _shuffleEnabled = false;
  bool _repeatOne = false;
  bool _repeatAll = false;
  StreamSubscription<PlayerState>? _playerStateSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<Duration>? _positionSub;

  GolhaAudioHandler() {
    queue.add(_tracks.map(_trackToMediaItem).toList());
    _playerStateSub = _player.playerStateStream.listen((state) {
      _broadcastState(state);
      if (state.processingState != ProcessingState.completed) {
        _completionHandled = false;
        return;
      }
      if (!_repeatOne && !_isTransitioning && !_completionHandled) {
        _completionHandled = true;
        if (!_repeatAll && _currentIndex >= _tracks.length - 1) {
          unawaited(_player.pause());
          unawaited(_player.seek(Duration.zero));
        } else {
          unawaited(skipToNext());
        }
      }
    });
    _durationSub = _player.durationStream.listen((duration) {
      if (duration != null && _currentIndex >= 0 && _currentIndex < _tracks.length) {
        final currentItem = mediaItem.value ?? _trackToMediaItem(_tracks[_currentIndex]);
        mediaItem.add(currentItem.copyWith(duration: duration));
      }
    });
    _positionSub = _player.positionStream.listen((_) {
      _broadcastState(_player.playerState);
    });
  }

  MediaItem _trackToMediaItem(GolhaTrack track) {
    return MediaItem(
      id: track.id,
      title: track.title,
      artist: track.singers.isNotEmpty ? track.singers.join('، ') : track.albumName,
      album: track.albumName,
      extras: {'url': track.url},
    );
  }

  void _broadcastState(PlayerState state) {
    final playing = state.playing;
    final processingState = switch (state.processingState) {
      ProcessingState.idle => AudioProcessingState.idle,
      ProcessingState.loading => AudioProcessingState.loading,
      ProcessingState.buffering => AudioProcessingState.buffering,
      ProcessingState.ready => AudioProcessingState.ready,
      ProcessingState.completed => AudioProcessingState.completed,
    };

    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: processingState,
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: _currentIndex,
      ),
    );
  }

  void _publishQueue() {
    queue.add(_tracks.map(_trackToMediaItem).toList());
  }

  static const String _queueIdsPreferenceKey = 'playback_queue_track_ids_v1';
  static const String _queueIndexPreferenceKey = 'playback_queue_current_index_v1';

  Future<void> restorePersistedQueue() async {
    final prefs = await SharedPreferences.getInstance();
    final savedIds = prefs.getStringList(_queueIdsPreferenceKey);
    if (savedIds == null || savedIds.isEmpty) return;

    final availableById = {for (final track in _tracks) track.id: track};
    final restored = <GolhaTrack>[];
    final seen = <String>{};
    for (final id in savedIds) {
      final track = availableById[id];
      if (track != null && seen.add(id)) restored.add(track);
    }
    if (restored.isEmpty) return;

    _tracks
      ..clear()
      ..addAll(restored);
    final savedIndex = prefs.getInt(_queueIndexPreferenceKey) ?? 0;
    _currentIndex = savedIndex.clamp(0, _tracks.length - 1);
    _publishQueue();
    mediaItem.add(_trackToMediaItem(_tracks[_currentIndex]));
  }

  Future<void> _persistQueue() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _queueIdsPreferenceKey,
      _tracks.map((track) => track.id).toList(growable: false),
    );
    await prefs.setInt(_queueIndexPreferenceKey, _currentIndex);
  }

  Future<void> addTrackToQueue(GolhaTrack track) async {
    if (_tracks.any((item) => item.id == track.id)) {
      _showMessage('این قطعه از قبل در صف پخش است');
      return;
    }
    _tracks.add(track);
    _publishQueue();
    await _persistQueue();
    _showMessage('قطعه به انتهای صف پخش اضافه شد');
  }

  Future<void> playTrack(GolhaTrack track, {String? localPath}) async {
    var index = _tracks.indexWhere((item) => item.id == track.id);
    if (index < 0) {
      _tracks.add(track);
      _publishQueue();
      await _persistQueue();
      index = _tracks.length - 1;
    }
    await playTrackAtIndex(index, localPath: localPath);
  }

  Future<void> removeQueueItemAtIndex(int index) async {
    if (index < 0 || index >= _tracks.length) return;
    if (index == _currentIndex) {
      _showMessage('ابتدا قطعه دیگری را پخش کنید، سپس این مورد را حذف کنید');
      return;
    }
    _tracks.removeAt(index);
    if (index < _currentIndex) _currentIndex--;
    _publishQueue();
    await _persistQueue();
    _broadcastState(_player.playerState);
  }

  Future<void> moveQueueItem(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _tracks.length) return;
    if (newIndex > oldIndex) newIndex--;
    if (newIndex < 0 || newIndex >= _tracks.length || newIndex == oldIndex) return;
    final moved = _tracks.removeAt(oldIndex);
    _tracks.insert(newIndex, moved);
    if (_currentIndex == oldIndex) {
      _currentIndex = newIndex;
    } else if (oldIndex < _currentIndex && newIndex >= _currentIndex) {
      _currentIndex--;
    } else if (oldIndex > _currentIndex && newIndex <= _currentIndex) {
      _currentIndex++;
    }
    _publishQueue();
    await _persistQueue();
    _broadcastState(_player.playerState);
  }

  Future<void> _setTrackSourceWithFallback(
    GolhaTrack track, {
    String? localPath,
  }) async {
    final resolvedLocalPath = localPath ?? localPathResolver?.call(track);
    if (resolvedLocalPath != null) {
      try {
        final localUri = Uri.tryParse(resolvedLocalPath);
        if (localUri != null && localUri.scheme == 'content') {
          await _player.setAudioSource(AudioSource.uri(localUri));
          return;
        }
        if (File(resolvedLocalPath).existsSync()) {
          await _player.setAudioSource(AudioSource.file(resolvedLocalPath));
          return;
        }
      } catch (_) {
        // A damaged or unavailable offline copy must not block online playback.
        await _player.stop();
      }
    }

    final resolvedUrl = await _resolveArchiveAudioUrl(track.url);
    final uri = Uri.tryParse(resolvedUrl);
    if (uri == null || !uri.hasScheme || (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const FormatException('Invalid audio URL');
    }

    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        if (attempt > 0) {
          await _player.stop();
          await Future<void>.delayed(const Duration(milliseconds: 700));
        }
        await _player.setAudioSource(AudioSource.uri(uri));
        return;
      } catch (error) {
        lastError = error;
      }
    }
    throw lastError ?? StateError('Unable to load audio source');
  }

  Future<void> playTrackAtIndex(int index, {String? localPath}) async {
    if (index < 0 || index >= _tracks.length) return;
    _isTransitioning = true;
    _completionHandled = false;
    try {
      _currentIndex = index;
      final track = _tracks[index];
      mediaItem.add(_trackToMediaItem(track));
      await _persistQueue();

      await _setTrackSourceWithFallback(track, localPath: localPath);
      await _player.play();
    } catch (e) {
      _showMessage('پخش این قطعه ممکن نشد؛ اتصال اینترنت یا فایل دانلودشده را بررسی کنید.');
    } finally {
      _isTransitioning = false;
      _broadcastState(_player.playerState);
    }
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() async {
    await _player.stop();
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> skipToNext() async {
    if (_tracks.isEmpty) return;
    if (_tracks.length == 1) return;
    var next = (_currentIndex + 1) % _tracks.length;
    if (_shuffleEnabled && _tracks.length > 1) {
      next = Random().nextInt(_tracks.length - 1);
      if (next >= _currentIndex) next++;
    }
    await playTrackAtIndex(next);
  }

  @override
  Future<void> skipToPrevious() async {
    if (_tracks.isEmpty) return;
    final prev = (_currentIndex - 1 + _tracks.length) % _tracks.length;
    await playTrackAtIndex(prev);
  }

  Future<void> setShuffleEnabled(bool enabled) async {
    _shuffleEnabled = enabled;
  }

  Future<void> setRepeatOne(bool enabled) async {
    _repeatOne = enabled;
    await _player.setLoopMode(enabled ? LoopMode.one : LoopMode.off);
  }

  Future<void> setRepeatAll(bool enabled) async {
    _repeatAll = enabled;
  }

  Future<void> setPlaybackSpeed(double speed) => _player.setSpeed(speed);

  Future<void> disposeHandler() async {
    await _playerStateSub?.cancel();
    await _durationSub?.cancel();
    await _positionSub?.cancel();
    await _player.dispose();
  }
}

class GolhaApp extends StatefulWidget {
  const GolhaApp({super.key});

  @override
  State<GolhaApp> createState() => _GolhaAppState();
}

class _GolhaAppState extends State<GolhaApp> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String _selectedAlbum = 'همه برنامه‌ها';
  final Map<String, String> _downloadedPaths = {};
  final Set<String> _downloadingIds = {};
  final Map<String, double> _downloadProgress = {};
  final Set<String> _favoriteIds = {};
  GolhaVisualizerTheme _visualizerTheme = GolhaVisualizerTheme.traditionalGold;
  int _currentIndex = 0;
  Timer? _sleepTimer;
  double _playbackSpeed = 1.0;
  bool _shuffleEnabled = false;
  bool _repeatOne = false;
  bool _repeatAll = false;

  void _startSleepTimer(int minutes) {
    _sleepTimer?.cancel();
    if (minutes <= 0) {
      _sleepTimer = null;
      _showMessage('تایمر خواب لغو شد');
      if (mounted) setState(() {});
      return;
    }
    _sleepTimer = Timer(Duration(minutes: minutes), () {
      unawaited(_audioHandler.pause());
      if (!mounted) return;
      setState(() => _sleepTimer = null);
      _showMessage('تایمر خواب: پخش متوقف شد');
    });
    if (mounted) setState(() {});
    _showMessage('پخش پس از $minutes دقیقه متوقف می‌شود');
  }

  void _showSettingsOptions() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF14251D),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('تنظیمات و ابزارهای پخش',
                style: TextStyle(color: Color(0xFFF2D58E), fontWeight: FontWeight.bold)),
              subtitle: Text('یکی از عملکردها را انتخاب کنید',
                style: TextStyle(color: Color(0xFFB7C7BC))),
            ),
            ListTile(
              leading: const Icon(Icons.queue_music_rounded, color: Color(0xFFE7CB8C)),
              title: const Text('صف پخش', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(sheetContext);
                Future<void>.delayed(Duration.zero, () {
                  if (mounted) _showPlaybackQueue();
                });
              },
            ),
            ListTile(
              leading: const Icon(Icons.bedtime_outlined, color: Color(0xFFE7CB8C)),
              title: const Text('انتخاب زمان تایمر خواب', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(sheetContext);
                Future<void>.delayed(Duration.zero, () {
                  if (mounted) _showSleepTimerOptions();
                });
              },
            ),
            ListTile(
              leading: const Icon(Icons.repeat_rounded, color: Color(0xFFE7CB8C)),
              title: const Text('تغییر حالت پخش: ترتیبی / تصادفی / تکرار صف / تکرار قطعه',
                style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(sheetContext);
                unawaited(_cyclePlaybackMode());
              },
            ),
            ListTile(
              leading: const Icon(Icons.auto_awesome, color: Color(0xFFE7CB8C)),
              title: const Text('جلوه‌های بصری', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(sheetContext);
                Future<void>.delayed(Duration.zero, () {
                  if (mounted) _showVisualizerOptions();
                });
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showVisualizerOptions() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF14251D),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('جلوه‌های بصری',
                style: TextStyle(color: Color(0xFFF2D58E), fontWeight: FontWeight.bold)),
            ),
            for (final theme in GolhaVisualizerTheme.values)
              ListTile(
                leading: const Icon(Icons.palette_outlined, color: Color(0xFFE7CB8C)),
                title: Text(switch (theme) {
                  GolhaVisualizerTheme.traditionalGold => 'طلایی اصیل',
                  GolhaVisualizerTheme.emeraldTurquoise => 'زمرد و فیروزه',
                  GolhaVisualizerTheme.warmNight => 'غروب ایرانی',
                  GolhaVisualizerTheme.off => 'بدون جلوه',
                }, style: const TextStyle(color: Colors.white)),
                trailing: _visualizerTheme == theme
                    ? const Icon(Icons.check_rounded, color: Color(0xFFD9B45D))
                    : null,
                onTap: () async {
                  setState(() => _visualizerTheme = theme);
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setInt('visualizer_theme', theme.index);
                  if (ctx.mounted) Navigator.pop(ctx);
                  _showMessage('جلوهٔ بصری تغییر کرد');
                },
              ),
          ],
        ),
      ),
    );
  }

  void _showSleepTimerOptions() {
    const options = [15, 30, 45, 60, 90, 120];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF14251D),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('زمان تایمر خواب را انتخاب کنید',
                style: TextStyle(color: Color(0xFFF2D58E), fontWeight: FontWeight.bold)),
              subtitle: Text('پس از پایان زمان، پخش موسیقی متوقف می‌شود',
                style: TextStyle(color: Color(0xFFB7C7BC))),
            ),
            for (final minutes in options)
              ListTile(
                leading: const Icon(Icons.bedtime_outlined, color: Color(0xFFE7CB8C)),
                title: Text('$minutes دقیقه',
                  style: const TextStyle(color: Colors.white)),
                onTap: () {
                  Navigator.pop(ctx);
                  _startSleepTimer(minutes);
                },
              ),
            ListTile(
              leading: const Icon(Icons.timer_off_outlined, color: Color(0xFFE7CB8C)),
              title: const Text('لغو تایمر خواب',
                style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(ctx);
                _startSleepTimer(0);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    final handler = _audioHandler;
    if (handler is GolhaAudioHandler) {
      handler.localPathResolver = (track) => _downloadedPaths[track.id];
    }
    unawaited(_loadPrefs());
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    _searchController.dispose();
    final handler = _audioHandler;
    if (handler is GolhaAudioHandler) {
      unawaited(handler.disposeHandler());
    }
    super.dispose();
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    var favs = prefs.getStringList('favorite_tracks') ?? const <String>[];
    try {
      final externalFavorites =
          await _golhaStorage.invokeMethod<List<dynamic>>('loadFavorites');
      if (externalFavorites != null) {
        favs = externalFavorites.map((item) => item.toString()).toSet().toList();
        await prefs.setStringList('favorite_tracks', favs);
      } else {
        // Create the shared backup even when the favorites list is initially empty.
        final saved = await _golhaStorage.invokeMethod<bool>('saveFavorites', {
          'favorites': favs,
        });
        if (saved != true) {
          throw StateError('فایل پشتیبان علاقه‌مندی‌ها ذخیره نشد');
        }
      }
    } catch (_) {
      // Keep the existing local favorites if shared storage is unavailable.
    }
    final themeIndex = prefs.getInt('visualizer_theme') ?? 0;
    final shuffleEnabled = prefs.getBool('shuffle_enabled') ?? false;
    final repeatOne = prefs.getBool('repeat_one') ?? false;
    final repeatAll = prefs.getBool('repeat_all_enabled') ?? false;
    final savedSpeed = prefs.getDouble('playback_speed') ?? 1.0;
    final playbackSpeed = [0.75, 1.0, 1.25, 1.5, 2.0].contains(savedSpeed)
        ? savedSpeed
        : 1.0;
    final safeThemeIndex = themeIndex.clamp(0, GolhaVisualizerTheme.values.length - 1);

    final dir = await getApplicationDocumentsDirectory();
    final loadedPaths = <String, String>{};
    // Scan the public Music/Golha collection first; MediaStore content URIs
    // survive uninstall/reinstall and are playable without broad storage access.
    try {
      final external = await _golhaStorage.invokeMethod<List<dynamic>>('list');
      for (final item in external ?? const []) {
        if (item is Map) {
          final id = item['id']?.toString();
          final uri = item['uri']?.toString();
          if (id != null && uri != null && id.isNotEmpty && uri.isNotEmpty) {
            loadedPaths[id] = uri;
          }
        }
      }
    } catch (_) {
      // Continue with legacy app-private downloads if MediaStore is unavailable.
    }

    // One-time migration of downloads made by older app versions.
    for (final track in _uniqueAutoOnlineTraditionalTracks) {
      if (loadedPaths.containsKey(track.id)) continue;
      final candidate = File('${dir.path}/golha_${track.id}.mp3');
      final backup = File('${candidate.path}.bak');
      final partial = File('${candidate.path}.part');
      if ((!candidate.existsSync() || candidate.lengthSync() == 0) &&
          backup.existsSync() && backup.lengthSync() > 0) {
        if (candidate.existsSync()) await candidate.delete();
        await backup.rename(candidate.path);
      }
      if (partial.existsSync()) {
        try { await partial.delete(); } catch (_) {}
      }
      if (candidate.existsSync() && candidate.lengthSync() > 0) {
        try {
          final uri = await _golhaStorage.invokeMethod<String>('save', {
            'id': track.id,
            'sourcePath': candidate.path,
          });
          if (uri != null && uri.isNotEmpty) {
            loadedPaths[track.id] = uri;
            await candidate.delete();
            if (backup.existsSync()) { try { await backup.delete(); } catch (_) {} }
          } else {
            loadedPaths[track.id] = candidate.path;
          }
        } catch (_) {
          loadedPaths[track.id] = candidate.path;
        }
      }
    }

    if (!mounted) return;
    setState(() {
      _favoriteIds
        ..clear()
        ..addAll(favs);
      _visualizerTheme = GolhaVisualizerTheme.values[safeThemeIndex];
      _shuffleEnabled = shuffleEnabled;
      _repeatOne = repeatOne;
      _repeatAll = repeatAll;
      _playbackSpeed = playbackSpeed;
      _downloadedPaths
        ..clear()
        ..addAll(loadedPaths);
    });
    final handler = _audioHandler;
    if (handler is GolhaAudioHandler) {
      await handler.setShuffleEnabled(shuffleEnabled);
      await handler.setRepeatOne(repeatOne);
      await handler.setRepeatAll(repeatAll);
      await handler.setPlaybackSpeed(playbackSpeed);
    }
  }

  Future<void> _toggleShuffle() async {
    final enabled = !_shuffleEnabled;
    setState(() => _shuffleEnabled = enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('shuffle_enabled', enabled);
    final handler = _audioHandler;
    if (handler is GolhaAudioHandler) await handler.setShuffleEnabled(enabled);
    _showMessage(enabled ? 'پخش تصادفی فعال شد' : 'پخش ترتیبی فعال شد');
  }

  Future<void> _cycleRepeatMode() async {
    final next = _repeatOne ? 0 : (_repeatAll ? 2 : 1);
    final repeatAll = next == 1;
    final repeatOne = next == 2;
    setState(() {
      _repeatAll = repeatAll;
      _repeatOne = repeatOne;
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('repeat_all_enabled', repeatAll);
    await prefs.setBool('repeat_one', repeatOne);
    final handler = _audioHandler;
    if (handler is GolhaAudioHandler) {
      await handler.setRepeatOne(repeatOne);
      await handler.setRepeatAll(repeatAll);
    }
    _showMessage(repeatOne ? 'تکرار همین قطعه فعال شد' : repeatAll ? 'تکرار کل صف فعال شد' : 'پخش بدون تکرار فعال شد');
  }

  int get _playbackMode =>
      _repeatOne ? 3 : (_repeatAll ? 2 : (_shuffleEnabled ? 1 : 0));

  String get _playbackModeLabel => switch (_playbackMode) {
        1 => 'پخش تصادفی',
        2 => 'تکرار کل صف',
        3 => 'تکرار همین قطعه',
        _ => 'پخش ترتیبی',
      };

  IconData get _playbackModeIcon => switch (_playbackMode) {
        1 => Icons.shuffle_rounded,
        2 => Icons.repeat_rounded,
        3 => Icons.repeat_one_rounded,
        _ => Icons.playlist_play_rounded,
      };

  Future<void> _cyclePlaybackMode() async {
    final nextMode = (_playbackMode + 1) % 4;
    final shuffleEnabled = nextMode == 1;
    final repeatAll = nextMode == 2;
    final repeatOne = nextMode == 3;

    setState(() {
      _shuffleEnabled = shuffleEnabled;
      _repeatAll = repeatAll;
      _repeatOne = repeatOne;
    });

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('shuffle_enabled', shuffleEnabled);
    await prefs.setBool('repeat_all_enabled', repeatAll);
    await prefs.setBool('repeat_one', repeatOne);

    final handler = _audioHandler;
    if (handler is GolhaAudioHandler) {
      await handler.setShuffleEnabled(shuffleEnabled);
      await handler.setRepeatOne(repeatOne);
      await handler.setRepeatAll(repeatAll);
    }
    _showMessage('حالت پخش: $_playbackModeLabel');
  }

  Future<void> _setPlaybackSpeed(double speed) async {
    const allowedSpeeds = [0.75, 1.0, 1.25, 1.5, 2.0];
    if (!allowedSpeeds.contains(speed)) return;
    setState(() => _playbackSpeed = speed);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('playback_speed', speed);
    final handler = _audioHandler;
    if (handler is GolhaAudioHandler) {
      await handler.setPlaybackSpeed(speed);
    }
    _showMessage('سرعت پخش روی ${speed}× تنظیم شد');
  }

  Future<void> _toggleFavorite(String trackId) async {
    setState(() {
      if (!_favoriteIds.remove(trackId)) {
        _favoriteIds.add(trackId);
      }
    });
    final prefs = await SharedPreferences.getInstance();
    final favorites = _favoriteIds.toList();
    await prefs.setStringList('favorite_tracks', favorites);
    try {
      final saved = await _golhaStorage.invokeMethod<bool>('saveFavorites', {
        'favorites': favorites,
      });
      if (saved != true) {
        throw StateError('ذخیره فایل پشتیبان تأیید نشد');
      }
    } catch (e) {
      final detail = e.toString().replaceFirst('PlatformException(', '').replaceAll(')', '');
      _showMessage('خطای ذخیره علاقه‌مندی‌ها: $detail');
    }
  }

  Future<void> _downloadTrack(GolhaTrack track) async {
    if (_downloadingIds.contains(track.id)) return;
    setState(() => _downloadingIds.add(track.id));
    final client = http.Client();
    File? tempFile;
    try {
      final dir = await getTemporaryDirectory();
      final targetPath = '${dir.path}/golha_${track.id}.mp3';
      tempFile = File('$targetPath.part');

      final resolvedUrl = await _resolveArchiveAudioUrl(track.url);
      final request = http.Request('GET', Uri.parse(resolvedUrl));
      final response = await client.send(request).timeout(const Duration(seconds: 45));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('HTTP ${response.statusCode}');
      }

      final sink = tempFile.openWrite();
      var receivedBytes = 0;
      var lastReportedBytes = 0;
      try {
        // A stalled response stream must not leave the download hanging forever.
        // The timeout is an idle timeout (time between chunks), not a total download limit,
        // so slow connections can continue as long as data keeps arriving.
        final downloadStream = response.stream.timeout(
          const Duration(seconds: 75),
          onTimeout: (sink) {
            sink.addError(TimeoutException('مهلت دریافت داده تمام شد؛ اتصال را بررسی و دوباره تلاش کنید'));
            sink.close();
          },
        );
        await for (final chunk in downloadStream) {
          sink.add(chunk);
          receivedBytes += chunk.length;
          if (response.contentLength != null && response.contentLength! > 0 &&
              (receivedBytes - lastReportedBytes >= 256 * 1024 || receivedBytes == response.contentLength)) {
            lastReportedBytes = receivedBytes;
            if (mounted) {
              setState(() => _downloadProgress[track.id] =
                  (receivedBytes / response.contentLength!).clamp(0.0, 1.0));
            }
          }
        }
      } finally {
        await sink.close();
      }
      if (response.contentLength != null && response.contentLength! > 0 &&
          receivedBytes != response.contentLength) {
        throw const FileSystemException('دانلود ناقص است؛ دوباره تلاش کنید');
      }

      if (!tempFile.existsSync() || tempFile.lengthSync() == 0) {
        throw const FileSystemException('فایل دانلودشده خالی است');
      }

      // Publish atomically into the shared Music/Golha folder. The previous
      // public copy is retained until MediaStore confirms the new copy.
      final publishedUri = await _golhaStorage.invokeMethod<String>('save', {
        'id': track.id,
        'sourcePath': tempFile.path,
      });
      if (publishedUri == null || publishedUri.isEmpty) {
        throw const FileSystemException('ذخیره قطعه در پوشه عمومی انجام نشد');
      }
      if (!mounted) return;
      setState(() => _downloadedPaths[track.id] = publishedUri);
      _showMessage('دانلود شد و در پوشه Music/Golha ذخیره شد: ${track.title}');
    } catch (e) {
      if (tempFile != null && tempFile.existsSync()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
      _showMessage('خطا در دانلود: $e');
    } finally {
      client.close();
      if (tempFile != null && tempFile.existsSync()) {
        try { await tempFile.delete(); } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _downloadingIds.remove(track.id);
          _downloadProgress.remove(track.id);
        });
      }
    }
  }

  Future<void> _deleteDownloadedTrack(GolhaTrack track) async {
    final path = _downloadedPaths[track.id];
    if (path == null) return;
    if (_audioHandler.mediaItem.value?.id == track.id) {
      _showMessage('برای حذف این قطعه، ابتدا پخش آن را متوقف کنید');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF17251F),
        title: const Text('حذف قطعه دانلودشده', style: TextStyle(color: Color(0xFFF6E9C9))),
        content: Text('این قطعه از حافظه گوشی حذف شود؟', style: const TextStyle(color: Colors.white70)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('انصراف')),
          TextButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('حذف', style: TextStyle(color: Color(0xFFE78A91)))),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final uri = Uri.tryParse(path);
      if (uri != null && uri.scheme == 'content') {
        await _golhaStorage.invokeMethod<bool>('delete', {'uri': path});
      } else {
        final file = File(path);
        if (await file.exists()) await file.delete();
      }
      if (!mounted) return;
      setState(() => _downloadedPaths.remove(track.id));
      _showMessage('فایل آفلاین حذف شد؛ نسخه آنلاین همچنان در آرشیو موجود است');
    } catch (e) {
      _showMessage('حذف فایل انجام نشد: $e');
    }
  }
  Future<void> _playTrack(GolhaTrack track) async {
    final handler = _audioHandler;
    if (handler is GolhaAudioHandler) {
      await handler.playTrack(track, localPath: _downloadedPaths[track.id]);
    } else {
      await handler.play();
    }
  }

  List<GolhaTrack> get _visibleTracks {
    final base = _currentIndex == 1
        ? _uniqueAutoOnlineTraditionalTracks
            .where((t) => _downloadedPaths.containsKey(t.id)).toList()
        : _currentIndex == 2
            ? _uniqueAutoOnlineTraditionalTracks
                .where((t) => _favoriteIds.contains(t.id)).toList()
            : _uniqueAutoOnlineTraditionalTracks;
    final byProgram = _selectedAlbum == 'همه برنامه‌ها'
        ? base
        : base.where((t) => t.albumName == _selectedAlbum).toList();
    final q = _normalizePersian(_query);
    if (q.isEmpty) return byProgram;
    return byProgram.where((t) {
      final haystack = _normalizePersian(
        '${t.title} ${t.albumName} ${t.modeOrAvaz} ${t.singers.join(' ')} ${t.id}',
      );
      return haystack.contains(q);
    }).toList();
  }

  Widget _buildTrackTile(GolhaTrack track, int index) {
    final isFav = _favoriteIds.contains(track.id);
    final isDownloaded = _downloadedPaths.containsKey(track.id);
    final isDownloading = _downloadingIds.contains(track.id);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xFF17251F).withValues(alpha: .88),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFD6B15C).withValues(alpha: .18)),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: .16), blurRadius: 12, offset: const Offset(0, 5)),
        ],
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        leading: Container(
          width: 43, height: 43,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(colors: [Color(0xFFD9B45D), Color(0xFF80602B)]),
          ),
          child: Icon(Icons.music_note_rounded, color: const Color(0xFF15221C)),
        ),
        title: Text(track.title, maxLines: 2, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: Color(0xFFF6E9C9))),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Text('${track.albumName}  •  ${track.modeOrAvaz}',
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Color(0xFFB7C7B9), fontSize: 11)),
        ),
        onTap: () => unawaited(_playTrack(track)),
        trailing: Wrap(
          spacing: 0,
          children: [
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'افزودن به صف پخش',
              icon: const Icon(Icons.playlist_add_rounded, color: Color(0xFFD9B45D), size: 22),
              onPressed: () {
                final handler = _audioHandler;
                if (handler is GolhaAudioHandler) unawaited(handler.addTrackToQueue(track));
              },
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'علاقه‌مندی',
              icon: Icon(isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                color: isFav ? const Color(0xFFE78A91) : Colors.white70, size: 21),
              onPressed: () => unawaited(_toggleFavorite(track.id)),
            ),
            if (isDownloading)
              SizedBox(
                width: 48,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  LinearProgressIndicator(
                    value: _downloadProgress[track.id], minHeight: 3,
                    backgroundColor: Colors.white24,
                    valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFFD9B45D)),
                  ),
                  const SizedBox(height: 4),
                  Text(_downloadProgress.containsKey(track.id)
                      ? '${(_downloadProgress[track.id]! * 100).round()}٪' : 'در حال اتصال',
                    style: const TextStyle(fontSize: 9, color: Colors.white70)),
                ]),
              )
            else
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: isDownloaded ? 'ذخیره شده' : 'دانلود',
                icon: Icon(isDownloaded ? Icons.download_done_rounded : Icons.download_for_offline_outlined,
                  color: isDownloaded ? const Color(0xFF75D6A0) : const Color(0xFFD9B45D), size: 21),
                onPressed: isDownloaded ? null : () => unawaited(_downloadTrack(track)),
              ),
            if (isDownloaded && _currentIndex == 1)
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'حذف از حافظه گوشی',
                icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFE78A91), size: 21),
                onPressed: () => unawaited(_deleteDownloadedTrack(track)),
              ),
          ],
        ),
      ),
    );
  }

  void _showPlaybackQueue() {
    final handler = _audioHandler;
    if (handler is! GolhaAudioHandler) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF102019),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(sheetContext).size.height * 0.72,
          child: StatefulBuilder(
            builder: (context, refreshSheet) {
              final tracks = List<GolhaTrack>.from(handler.queue.value
                  .map((item) => _uniqueAutoOnlineTraditionalTracks.firstWhere(
                        (track) => track.id == item.id,
                        orElse: () => GolhaTrack(
                          id: item.id,
                          title: item.title,
                          modeOrAvaz: item.album ?? 'گل‌ها',
                          categoryTag: 'گل‌ها',
                          albumName: item.album ?? 'آرشیو گل‌ها',
                          description: 'قطعه صف پخش',
                          url: item.extras?['url']?.toString() ?? '',
                        ),
                      )));
              final activeId = handler.mediaItem.value?.id;
              return Column(children: [
                const SizedBox(height: 14),
                Container(width: 42, height: 4, decoration: BoxDecoration(
                  color: Colors.white30, borderRadius: BorderRadius.circular(4))),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 12, 12),
                  child: Row(children: [
                    const Icon(Icons.queue_music_rounded, color: Color(0xFFD9B45D)),
                    const SizedBox(width: 10),
                    const Expanded(child: Text('صف پخش قابل مدیریت',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800,
                        color: Color(0xFFF2D58E)))),
                    Text('${tracks.length} قطعه',
                      style: const TextStyle(color: Colors.white60, fontSize: 11)),
                  ]),
                ),
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text('برای تغییر ترتیب، قطعات را جابه‌جا کنید',
                    style: TextStyle(color: Colors.white54, fontSize: 11)),
                ),
                Expanded(
                  child: tracks.isEmpty
                    ? const Center(child: Text('صف پخش خالی است',
                        style: TextStyle(color: Colors.white60)))
                    : ReorderableListView.builder(
                        buildDefaultDragHandles: false,
                        itemCount: tracks.length,
                        onReorder: (oldIndex, newIndex) async {
                          await handler.moveQueueItem(oldIndex, newIndex);
                          refreshSheet(() {});
                        },
                        itemBuilder: (context, index) {
                          final track = tracks[index];
                          final active = activeId == track.id;
                          return ListTile(
                            key: ValueKey(track.id),
                            leading: Icon(active ? Icons.graphic_eq_rounded
                                : Icons.music_note_rounded,
                              color: active ? const Color(0xFFD9B45D) : Colors.white54),
                            title: Text(track.title, maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: active ? const Color(0xFFF2D58E) : Colors.white,
                                fontWeight: active ? FontWeight.bold : FontWeight.normal)),
                            subtitle: Text(track.albumName, maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white54, fontSize: 11)),
                            onTap: () async {
                              await handler.playTrack(track,
                                localPath: _downloadedPaths[track.id]);
                              refreshSheet(() {});
                            },
                            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                              IconButton(
                                tooltip: 'حذف از صف',
                                onPressed: () async {
                                  await handler.removeQueueItemAtIndex(index);
                                  refreshSheet(() {});
                                },
                                icon: const Icon(Icons.remove_circle_outline_rounded,
                                  color: Color(0xFFE78A91), size: 21)),
                              ReorderableDragStartListener(
                                index: index,
                                child: const Padding(
                                  padding: EdgeInsets.all(8),
                                  child: Icon(Icons.drag_handle_rounded,
                                    color: Colors.white54)),
                              ),
                            ]),
                          );
                        },
                      ),
                ),
              ]);
            },
          ),
        ),
      ),
    );
  }
  Future<void> _showFullScreenPlayer() async {
    // Push the player first; apply immersive mode only after its route is visible.
    // Using the root navigator avoids opening the player inside a nested tab stack.
    final playerNavigator = Navigator.of(context, rootNavigator: true);
    try {
      await playerNavigator.push<void>(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: '/golha-fullscreen-player'),
          fullscreenDialog: true,
          builder: (playerContext) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (playerContext.mounted) {
                SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
              }
            });
            return Scaffold(
          backgroundColor: const Color(0xFF0B1511),
          bottomNavigationBar: SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
              decoration: const BoxDecoration(
                color: Color(0xFF13231B),
                border: Border(top: BorderSide(color: Color(0x55D9B45D))),
              ),
              child: StreamBuilder<PlaybackState>(
                stream: _audioHandler.playbackState,
                builder: (context, controlsSnap) {
                  final playing = controlsSnap.data?.playing ?? false;
                  return Directionality(
                    textDirection: TextDirection.ltr,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        IconButton(
                          tooltip: 'جلوه‌های بصری',
                          onPressed: () {
                            showModalBottomSheet<void>(
                              context: playerContext,
                              backgroundColor: const Color(0xFF14251D),
                              builder: (ctx) => SafeArea(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const ListTile(
                                      title: Text('جلوه‌های بصری',
                                        style: TextStyle(color: Color(0xFFF2D58E))),
                                    ),
                                    for (final t in GolhaVisualizerTheme.values)
                                      ListTile(
                                        title: Text(switch (t) {
                                          GolhaVisualizerTheme.traditionalGold => 'طلایی اصیل',
                                          GolhaVisualizerTheme.emeraldTurquoise => 'زمرد و فیروزه',
                                          GolhaVisualizerTheme.warmNight => 'غروب ایرانی',
                                          GolhaVisualizerTheme.off => 'بدون جلوه',
                                        }),
                                        onTap: () async {
                                          setState(() => _visualizerTheme = t);
                                          final prefs = await SharedPreferences.getInstance();
                                          await prefs.setInt('visualizer_theme', t.index);
                                          if (ctx.mounted) Navigator.pop(ctx);
                                        },
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                          icon: const Icon(Icons.tune_rounded, color: Colors.white, size: 27),
                        ),
                        IconButton(
                          tooltip: 'قطعه قبلی',
                          onPressed: () => unawaited(_audioHandler.skipToPrevious()),
                          icon: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 34),
                        ),
                        Container(
                          width: 64,
                          height: 64,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(colors: [
                              Color(0xFFFFE6A3), Color(0xFFD9B45D),
                            ]),
                          ),
                          child: IconButton(
                            onPressed: () => unawaited(
                              playing ? _audioHandler.pause() : _audioHandler.play(),
                            ),
                            icon: Icon(
                              playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                              color: const Color(0xFF17251F),
                              size: 42,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'قطعه بعدی',
                          onPressed: () => unawaited(_audioHandler.skipToNext()),
                          icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 34),
                        ),
                        IconButton(
                          tooltip: 'حالت پخش: $_playbackModeLabel؛ لمس برای تغییر',
                          onPressed: () => unawaited(_cyclePlaybackMode()),
                          icon: Icon(_playbackModeIcon,
                            color: _playbackMode == 0 ? Colors.white : const Color(0xFFFFD978),
                            size: 26),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
          body: SafeArea(
            child: SizedBox.expand(
              child: StreamBuilder<MediaItem?>(
                stream: _audioHandler.mediaItem,
                builder: (context, mediaSnap) {
                  final item = mediaSnap.data;
                  final matchingTracks = item == null
                      ? <GolhaTrack>[]
                      : _uniqueAutoOnlineTraditionalTracks.where((t) => t.id == item.id).toList();
                  final track = matchingTracks.isEmpty ? null : matchingTracks.first;
                  return StreamBuilder<PlaybackState>(
                    stream: _audioHandler.playbackState,
                    builder: (context, stateSnap) {
                      final playing = stateSnap.data?.playing ?? false;
                      final position = stateSnap.data?.updatePosition ?? Duration.zero;
                      final duration = item?.duration ?? Duration.zero;
                      final maxMs = duration.inMilliseconds > 0
                          ? duration.inMilliseconds.toDouble() : 1.0;
                      final current = position.inMilliseconds
                          .clamp(0, maxMs.toInt()).toDouble();
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(24, 10, 24, 18),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                IconButton(
                                  tooltip: 'بستن',
                                  onPressed: () => Navigator.pop(playerContext),
                                  icon: const Icon(Icons.keyboard_arrow_down_rounded,
                                    color: Color(0xFFF2D58E), size: 32),
                                ),
                                const Spacer(),
                                const Text('اکنون در حال پخش',
                                  style: TextStyle(color: Color(0xFFD9B45D),
                                    fontWeight: FontWeight.w700)),
                                const Spacer(),
                                PopupMenuButton<double>(
                                  tooltip: 'سرعت پخش',
                                  initialValue: _playbackSpeed,
                                  onSelected: (speed) => unawaited(_setPlaybackSpeed(speed)),
                                  itemBuilder: (_) => [
                                    for (final speed in [0.75, 1.0, 1.25, 1.5, 2.0])
                                      PopupMenuItem<double>(
                                        value: speed,
                                        child: Text('${speed}×',
                                          textDirection: TextDirection.ltr),
                                      ),
                                  ],
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                                    child: Text('${_playbackSpeed}×',
                                      style: const TextStyle(
                                        color: Color(0xFFFFD978),
                                        fontWeight: FontWeight.bold,
                                      )),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'صف پخش',
                                  // Keep the full-screen player underneath the queue sheet.
                                  // Popping this route immediately before opening another sheet
                                  // can cancel the second route during the transition.
                                  onPressed: _showPlaybackQueue,
                                  icon: const Icon(Icons.queue_music_rounded,
                                    color: Color(0xFFD9B45D)),
                                ),
                              ],
                            ),
                            const Spacer(),
                            _GolhaVinylRecord(isPlaying: playing),
                            const SizedBox(height: 28),
                            Text(item?.title ?? 'از آرشیو، نوایی انتخاب کنید',
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Color(0xFFF6E9C9),
                                fontSize: 19, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 8),
                            Text(
                              track?.singers.isNotEmpty == true
                                  ? track!.singers.join('، ')
                                  : (track?.albumName ?? 'آرشیو موسیقی گل‌ها'),
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Color(0xFFB8C6B9), fontSize: 13),
                            ),
                            const SizedBox(height: 24),
                            GolhaLightVisualizer(isPlaying: playing,
                              theme: _visualizerTheme, barCount: 48, height: 58),
                            const SizedBox(height: 14),
                            SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 4,
                                activeTrackColor: const Color(0xFFD9B45D),
                                inactiveTrackColor: Colors.white24,
                                thumbColor: const Color(0xFFFFD978),
                                overlayColor: const Color(0xFFD9B45D).withValues(alpha: .15),
                              ),
                              child: Directionality(
                                textDirection: TextDirection.ltr,
                                child: Slider(
                                  value: current.clamp(0, maxMs).toDouble(),
                                  max: maxMs,
                                  onChanged: duration == Duration.zero ? null : (v) =>
                                    unawaited(_audioHandler.seek(
                                      Duration(milliseconds: v.round()))),
                                ),
                              ),
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(_formatDuration(position),
                                  style: const TextStyle(color: Colors.white60, fontSize: 12)),
                                Text(_formatDuration(duration),
                                  style: const TextStyle(color: Colors.white60, fontSize: 12)),
                              ],
                            ),
                            const Spacer(),
                            Text(track?.modeOrAvaz ?? 'موسیقی ایرانی',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Color(0xFF8FA797), fontSize: 11),
                            ),
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ),
            );
          },
        ),
      );
    } finally {
      // Restore system bars after the fullscreen route has been dismissed.
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  Widget _buildPlayer() {
    return StreamBuilder<MediaItem?>(
      stream: _audioHandler.mediaItem,
      builder: (context, mediaSnap) {
        final item = mediaSnap.data;
        return StreamBuilder<PlaybackState>(
          stream: _audioHandler.playbackState,
          builder: (context, stateSnap) {
            final state = stateSnap.data;
            final playing = state?.playing ?? false;
            final pos = state?.updatePosition ?? Duration.zero;
            final dur = item?.duration ?? Duration.zero;
            final maxMs = dur.inMilliseconds > 0 ? dur.inMilliseconds.toDouble() : 1.0;
            final value = pos.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();
            return GestureDetector(
              onTap: _showFullScreenPlayer,
              child: Container(
              margin: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                gradient: const LinearGradient(
                  begin: Alignment.topRight, end: Alignment.bottomLeft,
                  colors: [Color(0xFF294538), Color(0xFF101D19)],
                ),
                border: Border.all(color: const Color(0xFFD9B45D).withValues(alpha: .45)),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .28), blurRadius: 20, offset: const Offset(0, 8))],
              ),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  const Spacer(),
                  Text('پخش‌کنندهٔ گلها', style: TextStyle(
                    color: Color(0xFFD9B45D), fontSize: 10, fontWeight: FontWeight.w700)),
                  IconButton(
                    tooltip: 'باز کردن پخش‌کننده تمام‌صفحه',
                    visualDensity: VisualDensity.compact,
                    onPressed: _showFullScreenPlayer,
                    icon: const Icon(Icons.open_in_full_rounded,
                      color: Color(0xFFFFD978), size: 20),
                  ),
                ]),
                InkWell(
                  onTap: _showFullScreenPlayer,
                  borderRadius: BorderRadius.circular(12),
                  child: GolhaLightVisualizer(isPlaying: playing, theme: _visualizerTheme, barCount: 34, height: 28),
                ),
                const SizedBox(height: 7),
                Text(item?.title ?? 'از آرشیو، نوایی انتخاب کنید',
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Color(0xFFF5E7C4), fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2.5,
                    activeTrackColor: const Color(0xFFD9B45D),
                    inactiveTrackColor: Colors.white24,
                    thumbColor: const Color(0xFFFFD978),
                    overlayColor: const Color(0xFFD9B45D).withValues(alpha: .14),
                  ),
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Slider(
                      value: value.clamp(0, maxMs).toDouble(),
                      max: maxMs,
                      onChanged: dur == Duration.zero ? null : (v) => unawaited(_audioHandler.seek(Duration(milliseconds: v.round()))),
                    ),
                  ),
                ),
                Row(children: [
                  Text(_formatDuration(dur), style: const TextStyle(color: Colors.white60, fontSize: 10)),
                  const Spacer(),
                  IconButton(onPressed: () => unawaited(_audioHandler.skipToPrevious()),
                    icon: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 29)),
                  Container(
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFFD9B45D)),
                    child: IconButton(
                      onPressed: () => unawaited(playing ? _audioHandler.pause() : _audioHandler.play()),
                      icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: const Color(0xFF17251F), size: 29),
                    ),
                  ),
                  IconButton(onPressed: () => unawaited(_audioHandler.skipToNext()),
                    icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 29)),
                  IconButton(
                    tooltip: 'صف پخش',
                    onPressed: _showPlaybackQueue,
                    icon: const Icon(Icons.queue_music_rounded, color: Color(0xFFD9B45D), size: 23),
                  ),
                  const Spacer(),
                  Text(_formatDuration(pos), style: const TextStyle(color: Colors.white60, fontSize: 10)),
                ]),
                const SizedBox(height: 2),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: 'حالت پخش: $_playbackModeLabel؛ لمس برای تغییر',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => unawaited(_cyclePlaybackMode()),
                        icon: Icon(_playbackModeIcon,
                          color: _playbackMode == 0 ? Colors.white60 : const Color(0xFFFFD978),
                          size: 22),
                      ),
                      const SizedBox(width: 8),
                      Text(_playbackModeLabel,
                        style: const TextStyle(color: Color(0xFFB8C6B9), fontSize: 10)),
                    ],
                  ),
                ),
              ]),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildProgramFilters() {
    final programs = <String>[
      'همه برنامه‌ها',
      ..._uniqueAutoOnlineTraditionalTracks.map((t) => t.albumName).toSet(),
    ];
    return SizedBox(
      height: 54,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        scrollDirection: Axis.horizontal,
        itemCount: programs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final program = programs[index];
          final selected = _selectedAlbum == program;
          return InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: () => setState(() => _selectedAlbum = program),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
              decoration: BoxDecoration(
                color: selected ? const Color(0xFFD9B45D).withValues(alpha: .22) : const Color(0xFF14251E),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: selected ? const Color(0xFFD9B45D) : Colors.white.withValues(alpha: .10),
                ),
              ),
              child: Center(
                child: Text(
                  program,
                  style: TextStyle(
                    color: selected ? const Color(0xFFFFE6A8) : const Color(0xFFB7C7BC),
                    fontSize: 10,
                    fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _collectionCard(IconData icon, String title, String count, Color tint, VoidCallback onTap) =>
    Expanded(child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(18),
      child: Container(height: 102, padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), color: const Color(0xFF172A22),
          border: Border.all(color: tint.withValues(alpha: .25))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: tint, size: 25), const Spacer(),
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Color(0xFFF2E5C5), fontSize: 11, fontWeight: FontWeight.bold)),
          const SizedBox(height: 3), Text(count, style: const TextStyle(color: Color(0xFF9DB0A2), fontSize: 9)),
        ]))));

  @override
  Widget build(BuildContext context) {
    final visible = _visibleTracks;
    final total = _uniqueAutoOnlineTraditionalTracks.length;
    final featured = visible.isEmpty ? null : visible.first;
    return MaterialApp(
      scaffoldMessengerKey: _messengerKey, debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFD9B45D), brightness: Brightness.dark),
        fontFamily: 'Vazirmatn'),
      home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(
        backgroundColor: const Color(0xFF09130F),
        appBar: AppBar(elevation: 0, backgroundColor: const Color(0xFF0D1D16), titleSpacing: 17,
          title: Row(children: [
            Container(width: 39, height: 39, decoration: BoxDecoration(shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFFD9B45D)),
              gradient: const LinearGradient(colors: [Color(0xFF294333), Color(0xFF101D17)])),
              child: const Icon(Icons.spa_rounded, color: Color(0xFFF0D18A), size: 22)),
            const SizedBox(width: 10),
            const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('گلــها', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 20, color: Color(0xFFF2D58E))),
              Text('روایت نغمه‌های ماندگار ایران', style: TextStyle(fontSize: 9, color: Color(0xFF9EB2A3))),
            ]),
          ]),
          actions: [
            IconButton(
              tooltip: 'تنظیمات پخش',
              icon: const Icon(Icons.tune_rounded, color: Color(0xFFE7CB8C)),
              onPressed: _showSettingsOptions,
            ),
          ],
        ),
        body: Container(
          decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
            colors: [Color(0xFF14291F), Color(0xFF09130F), Color(0xFF070C09)])),
          child: Column(children: [
            _buildProgramFilters(),
            Expanded(child: CustomScrollView(slivers: [
              SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(15, 13, 15, 0),
                child: Container(padding: const EdgeInsets.all(19),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(25),
                    border: Border.all(color: const Color(0xFFD9B45D).withValues(alpha: .4)),
                    gradient: const LinearGradient(begin: Alignment.topRight, end: Alignment.bottomLeft,
                      colors: [Color(0xFF40543A), Color(0xFF1D3528), Color(0xFF14231C)]),
                    boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .22), blurRadius: 20, offset: const Offset(0, 8))]),
                  child: Stack(children: [
                    Positioned(left: -12, top: -18, child: Icon(Icons.album_rounded, size: 125, color: Colors.white.withValues(alpha: .045))),
                    Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(color: const Color(0xFFD9B45D).withValues(alpha: .16), borderRadius: BorderRadius.circular(30)),
                          child: const Text('گنجینه شنیداری ایران', style: TextStyle(color: Color(0xFFFFE6A8), fontSize: 9, fontWeight: FontWeight.bold))),
                        const Spacer(), const Icon(Icons.auto_awesome, color: Color(0xFFE8C879), size: 19)]),
                      const SizedBox(height: 15),
                      const Text('به جهانِ نغمه‌ها خوش آمدید', style: TextStyle(color: Color(0xFFFFE8B4), fontWeight: FontWeight.w900, fontSize: 19)),
                      const SizedBox(height: 6),
                      const Text('از خاطره‌انگیزترین آوازها تا گوشه‌های ناب موسیقی ایرانی',
                        style: TextStyle(color: Colors.white70, fontSize: 10, height: 1.6)),
                      const SizedBox(height: 16),
                      Row(children: [
                        _homeMetric(total.toString(), 'قطعه آرشیو'), const SizedBox(width: 20),
                        _homeMetric(_favoriteIds.length.toString(), 'علاقه‌مندیها'), const SizedBox(width: 20),
                        _homeMetric(_downloadedPaths.length.toString(), 'دانلودشده'),
                      ]),
                    ]),
                  ])))),
              SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(15, 15, 15, 0),
                child: TextField(controller: _searchController, onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    hintText: 'جست‌وجوی برنامه، هنرمند، آواز یا دستگاه...',
                    hintStyle: const TextStyle(color: Color(0xFF91A99A), fontSize: 11),
                    prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFFD9B45D)),
                    suffixIcon: _query.isEmpty ? null : IconButton(icon: const Icon(Icons.close), onPressed: () {
                      _searchController.clear(); setState(() => _query = '');
                    }),
                    filled: true, fillColor: const Color(0xFF14251E),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(17), borderSide: BorderSide.none),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(17),
                      borderSide: BorderSide(color: Colors.white.withValues(alpha: .07))))))),
              SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(19, 20, 19, 11),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [
                  Text('کتابخانه شما', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: Color(0xFFF3DDAA))),
                  SizedBox(height: 3), Text('مجموعه‌های شنیداری در یک نگاه', style: TextStyle(fontSize: 10, color: Color(0xFF91A99A))),
                ]))),
              SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 15),
                child: Row(children: [
                  _collectionCard(Icons.library_music_rounded, 'آرشیو گلها', '$total قطعه', const Color(0xFFE2B957), () => setState(() => _currentIndex = 0)),
                  const SizedBox(width: 8),
                  _collectionCard(Icons.favorite_rounded, 'علاقه‌مندیها', _favoriteIds.length.toString() + ' قطعه', const Color(0xFFE58D9A), () => setState(() => _currentIndex = 2)),
                  const SizedBox(width: 8),
                  _collectionCard(Icons.download_rounded, 'دانلودها', _downloadedPaths.length.toString() + ' قطعه', const Color(0xFF69C5A2), () => setState(() => _currentIndex = 1)),
                ]))),
              SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(19, 20, 19, 10),
                child: Row(children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(_currentIndex == 0 ? 'از آرشیو گلها' : _currentIndex == 1 ? 'دانلودهای من' : 'قطعه‌های محبوب من',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Color(0xFFF3DDAA))),
                    const SizedBox(height: 3), Text(_query.isEmpty ? 'برای شنیدن، یک نغمه را انتخاب کنید' : 'نتایج جست‌وجوی شما',
                      style: const TextStyle(fontSize: 10, color: Color(0xFF91A99A))),
                  ])),
                  Text(visible.length.toString() + ' قطعه', style: const TextStyle(color: Color(0xFFB5C5B9), fontSize: 10)),
                ]))),
              if (featured != null && _query.isEmpty && _currentIndex == 0)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 15),
                    child: Material(
                      color: const Color(0xFF1A3025),
                      borderRadius: BorderRadius.circular(18),
                      child: ListTile(
                        onTap: () => unawaited(_playTrack(featured)),
                        leading: const CircleAvatar(
                          backgroundColor: Color(0xFFE7C36E),
                          child: Icon(Icons.play_arrow_rounded, color: Color(0xFF13231A)),
                        ),
                        title: const Text('پیشنهاد شنیداری',
                          style: TextStyle(color: Color(0xFFE5C77F), fontSize: 10)),
                        subtitle: Text(featured.title,
                          maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Color(0xFFF6E9C9), fontWeight: FontWeight.bold)),
                        trailing: const Icon(Icons.chevron_left_rounded, color: Color(0xFFD9B45D)),
                      ),
                    ),
                  ),
                ),
              if (visible.isEmpty)
                SliverFillRemaining(hasScrollBody: false, child: Center(child: Text(
                  _currentIndex == 2 ? 'هنوز قطعه‌ای به علاقه‌مندی‌ها اضافه نشده' :
                  _currentIndex == 1 ? 'هنوز قطعه‌ای دانلود نشده است' : 'موردی پیدا نشد',
                  style: const TextStyle(color: Colors.white54))))
              else
                SliverPadding(padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
                  sliver: SliverList(delegate: SliverChildBuilderDelegate(
                    (context, index) => _buildTrackTile(visible[index], index), childCount: visible.length))),
            ])),
            _buildPlayer(),
          ]),
        ),
        bottomNavigationBar: NavigationBar(height: 67, backgroundColor: const Color(0xFF0D1B14),
          indicatorColor: const Color(0xFFD9B45D).withValues(alpha: .16), selectedIndex: _currentIndex,
          onDestinationSelected: (idx) => setState(() => _currentIndex = idx),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.library_music_outlined), selectedIcon: Icon(Icons.library_music), label: 'کتابخانه'),
            NavigationDestination(icon: Icon(Icons.download_for_offline_outlined), selectedIcon: Icon(Icons.download_done), label: 'دانلودها'),
            NavigationDestination(icon: Icon(Icons.favorite_border), selectedIcon: Icon(Icons.favorite), label: 'علاقه‌مندیها'),
          ]),
      )),
    );
  }

  Widget _homeMetric(String value, String label) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(value, style: const TextStyle(color: Color(0xFFFFE4A1), fontWeight: FontWeight.w900, fontSize: 17)),
    Text(label, style: const TextStyle(color: Colors.white70, fontSize: 9)),
  ]);
}
, caseSensitive: false)
          .firstMatch(requestedName);
      final ordinal = match == null ? null : int.tryParse(match.group(1)!);
      if (ordinal == null || ordinal < 1 || ordinal > names.length) {
        return originalUrl;
      }
      selected = names[ordinal - 1];
    }
    final encodedPath = selected.split('/').map(Uri.encodeComponent).join('/');
    return 'https://archive.org/download/$identifier/$encodedPath';
  } catch (_) {
    _archiveAudioFilesCache.remove(identifier);
    return originalUrl;
  }
}


// برنامه‌های گل‌های رنگارنگ (آذر — ۱۴ قطعه یکتا)
const List<GolhaTrack> _golhaRangarangAzarTracks = [
  GolhaTrack(
    id: 'gr_564',
    title: 'گل‌های رنگارنگ ۵۶۴ — سه‌گاه (محمودی خوانساری، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه • ۱۳۵۰',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_564.mp3',
  ),
  GolhaTrack(
    id: 'gr_545',
    title: 'گل‌های رنگارنگ ۵۴۵ — بیات اصفهان (اکبر گلپایگانی، مهستی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان • ۱۳۴۹',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'مهستی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_545.mp3',
  ),
  GolhaTrack(
    id: 'gr_510',
    title: 'گل‌های رنگارنگ ۵۱۰ — سه‌گاه (الهه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه • ۱۳۴۸',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_510.mp3',
  ),
  GolhaTrack(
    id: 'gr_488',
    title: 'گل‌های رنگارنگ ۴۸۸ — شور (رویا، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور • ۱۳۴۷',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['رویا', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_488.mp3',
  ),
  GolhaTrack(
    id: 'gr_453',
    title: 'گل‌های رنگارنگ ۴۵۳ — ماهور (سیما بینا، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور • ۱۳۴۶',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_453.mp3',
  ),
  GolhaTrack(
    id: 'gr_417',
    title: 'گل‌های رنگارنگ ۴۱۷ — شور (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور • ۱۳۴۵',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_417.mp3',
  ),
  GolhaTrack(
    id: 'gr_392',
    title: 'گل‌های رنگارنگ ۳۹۲ — سه‌گاه (ناهید دایی‌جواد، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه • ۱۳۴۴',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_392.mp3',
  ),
  GolhaTrack(
    id: 'gr_329',
    title: 'گل‌های رنگارنگ ۳۲۹ — افشاری (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری • ۱۳۴۲',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_329.mp3',
  ),
  GolhaTrack(
    id: 'gr_309',
    title: 'گل‌های رنگارنگ ۳۰۹ — شور (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور • ۱۳۴۱',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_309.mp3',
  ),
  GolhaTrack(
    id: 'gr_256',
    title: 'گل‌های رنگارنگ ۲۵۶ — شور (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور • ۱۳۴۰',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_256.mp3',
  ),
  GolhaTrack(
    id: 'gr_236',
    title: 'گل‌های رنگارنگ ۲۳۶ — دشتی (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی • ۱۳۳۹',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_236.mp3',
  ),
  GolhaTrack(
    id: 'gr_219b',
    title: 'گل‌های رنگارنگ ۲۱۹ب — شور (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور • ۱۳۳۸',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_219B.mp3',
  ),
  GolhaTrack(
    id: 'gr_201',
    title: 'گل‌های رنگارنگ ۲۰۱ — ابوعطا (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا • ۱۳۳۷',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_201.mp3',
  ),
  GolhaTrack(
    id: 'gr_172',
    title: 'گل‌های رنگارنگ ۱۷۲ — شور (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور • ۱۳۳۶',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_172.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (۴۲۱ تا ۵۱۰ — مطابق سه تصویر ارسالی)
const List<GolhaTrack> _golhaRangarang421To510Tracks = [
  GolhaTrack(
    id: 'gr_421',
    title: 'گل‌های رنگارنگ ۴۲۱ — سه‌گاه (ناهید دایی‌جواد، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_421.mp3',
  ),
  GolhaTrack(
    id: 'gr_422',
    title: 'گل‌های رنگارنگ ۴۲۲ — دشتی (رویا، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['رویا', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_422.mp3',
  ),
  GolhaTrack(
    id: 'gr_423',
    title: 'گل‌های رنگارنگ ۴۲۳ — دشتی (پوران، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_423.mp3',
  ),
  GolhaTrack(
    id: 'gr_424',
    title: 'گل‌های رنگارنگ ۴۲۴ — سه‌گاه (ناهید دایی‌جواد، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_424.mp3',
  ),
  GolhaTrack(
    id: 'gr_425',
    title: 'گل‌های رنگارنگ ۴۲۵ — ماهور (پوران، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_425.mp3',
  ),
  GolhaTrack(
    id: 'gr_426',
    title: 'گل‌های رنگارنگ ۴۲۶ — دشتی (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_426.mp3',
  ),
  GolhaTrack(
    id: 'gr_427',
    title: 'گل‌های رنگارنگ ۴۲۷ — همایون (مرضیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_427.mp3',
  ),
  GolhaTrack(
    id: 'gr_428',
    title: 'گل‌های رنگارنگ ۴۲۸ — سه‌گاه (مهستی، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مهستی', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_428.mp3',
  ),
  GolhaTrack(
    id: 'gr_429',
    title: 'گل‌های رنگارنگ ۴۲۹ — بیات اصفهان (الهه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_429.mp3',
  ),
  GolhaTrack(
    id: 'gr_430',
    title: 'گل‌های رنگارنگ ۴۳۰ — دشتی (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_430.mp3',
  ),
  GolhaTrack(
    id: 'gr_431',
    title: 'گل‌های رنگارنگ ۴۳۱ — ماهور (عهدیه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_431.mp3',
  ),
  GolhaTrack(
    id: 'gr_432',
    title: 'گل‌های رنگارنگ ۴۳۲ — افشاری (عهدیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_432.mp3',
  ),
  GolhaTrack(
    id: 'gr_433',
    title: 'گل‌های رنگارنگ ۴۳۳ — همایون (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_433.mp3',
  ),
  GolhaTrack(
    id: 'gr_434',
    title: 'گل‌های رنگارنگ ۴۳۴ — دشتی (رویا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['رویا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_434.mp3',
  ),
  GolhaTrack(
    id: 'gr_435',
    title: 'گل‌های رنگارنگ ۴۳۵ — سه‌گاه (عهدیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_435.mp3',
  ),
  GolhaTrack(
    id: 'gr_436',
    title: 'گل‌های رنگارنگ ۴۳۶ — دشتی (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_436.mp3',
  ),
  GolhaTrack(
    id: 'gr_437',
    title: 'گل‌های رنگارنگ ۴۳۷ — دشتی (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_437.mp3',
  ),
  GolhaTrack(
    id: 'gr_437b',
    title: 'گل‌های رنگارنگ ۴۳۷ب — دشتی (الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_437B.mp3',
  ),
  GolhaTrack(
    id: 'gr_438',
    title: 'گل‌های رنگارنگ ۴۳۸ — چهارگاه (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_438.mp3',
  ),
  GolhaTrack(
    id: 'gr_439',
    title: 'گل‌های رنگارنگ ۴۳۹ — ماهور (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_439.mp3',
  ),
  GolhaTrack(
    id: 'gr_440',
    title: 'گل‌های رنگارنگ ۴۴۰ — همایون (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_440.mp3',
  ),
  GolhaTrack(
    id: 'gr_441',
    title: 'گل‌های رنگارنگ ۴۴۱ — دشتی (سیما بینا، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_441.mp3',
  ),
  GolhaTrack(
    id: 'gr_442',
    title: 'گل‌های رنگارنگ ۴۴۲ — ابوعطا (عهدیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_442.mp3',
  ),
  GolhaTrack(
    id: 'gr_443',
    title: 'گل‌های رنگارنگ ۴۴۳ — ابوعطا (عهدیه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_443.mp3',
  ),
  GolhaTrack(
    id: 'gr_444',
    title: 'گل‌های رنگارنگ ۴۴۴ — همایون (پوران، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_444.mp3',
  ),
  GolhaTrack(
    id: 'gr_445',
    title: 'گل‌های رنگارنگ ۴۴۵ — بیات اصفهان (عهدیه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_445.mp3',
  ),
  GolhaTrack(
    id: 'gr_446',
    title: 'گل‌های رنگارنگ ۴۴۶ — ماهور (سیما بینا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_446.mp3',
  ),
  GolhaTrack(
    id: 'gr_447',
    title: 'گل‌های رنگارنگ ۴۴۷ — شور (عهدیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_447.mp3',
  ),
  GolhaTrack(
    id: 'gr_448',
    title: 'گل‌های رنگارنگ ۴۴۸ — ماهور (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',    categoryTag: 'گل‌ها',    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_448.mp3',
  ),
  GolhaTrack(
    id: 'gr_449',
    title: 'گل‌های رنگارنگ ۴۴۹ — بیات اصفهان (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_449.mp3',
  ),
  GolhaTrack(
    id: 'gr_450',
    title: 'گل‌های رنگارنگ ۴۵۰ — بیات اصفهان (عهدیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_450.mp3',
  ),
  GolhaTrack(
    id: 'gr_451',
    title: 'گل‌های رنگارنگ ۴۵۱ — دشتی (الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_451.mp3',
  ),
  GolhaTrack(
    id: 'gr_452',
    title: 'گل‌های رنگارنگ ۴۵۲ — همایون (عهدیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_452.mp3',
  ),
  GolhaTrack(
    id: 'gr_453',
    title: 'گل‌های رنگارنگ ۴۵۳ — ماهور (سیما بینا، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_453.mp3',
  ),
  GolhaTrack(
    id: 'gr_454',
    title: 'گل‌های رنگارنگ ۴۵۴ — بیات اصفهان (ناهید دایی‌جواد، ایرج، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'ایرج', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_454.mp3',
  ),
  GolhaTrack(
    id: 'gr_455',
    title: 'گل‌های رنگارنگ ۴۵۵ — همایون (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_455.mp3',
  ),
  GolhaTrack(
    id: 'gr_456',
    title: 'گل‌های رنگارنگ ۴۵۶ — بیات اصفهان (محمودی خوانساری، جمال وفایی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'جمال وفایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_456.mp3',
  ),
  GolhaTrack(
    id: 'gr_457',
    title: 'گل‌های رنگارنگ ۴۵۷ — همایون (ناهید دایی‌جواد، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_457.mp3',
  ),
  GolhaTrack(
    id: 'gr_458',
    title: 'گل‌های رنگارنگ ۴۵۸ — ماهور (عهدیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_458.mp3',
  ),
  GolhaTrack(
    id: 'gr_459',
    title: 'گل‌های رنگارنگ ۴۵۹ — دشتی (سیما بینا، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_459.mp3',
  ),
  GolhaTrack(
    id: 'gr_460',
    title: 'گل‌های رنگارنگ ۴۶۰ — افشاری (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_460.mp3',
  ),
  GolhaTrack(
    id: 'gr_461',
    title: 'گل‌های رنگارنگ ۴۶۱ — بیات اصفهان (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_461.mp3',
  ),
  GolhaTrack(
    id: 'gr_462',
    title: 'گل‌های رنگارنگ ۴۶۲ — بیات اصفهان (ناهید، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_462.mp3',
  ),
  GolhaTrack(
    id: 'gr_463',
    title: 'گل‌های رنگارنگ ۴۶۳ — بیات اصفهان (رویا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['رویا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_463.mp3',
  ),
  GolhaTrack(
    id: 'gr_464',
    title: 'گل‌های رنگارنگ ۴۶۴ — چهارگاه (ایرج، سیما بینا)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ایرج', 'سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_464.mp3',
  ),
  GolhaTrack(
    id: 'gr_465',
    title: 'گل‌های رنگارنگ ۴۶۵ — شور (حسین قوامی، جمال وفایی)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'جمال وفایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_465.mp3',
  ),
  GolhaTrack(
    id: 'gr_466',
    title: 'گل‌های رنگارنگ ۴۶۶ — دشتی (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_466.mp3',
  ),
  GolhaTrack(
    id: 'gr_467',
    title: 'گل‌های رنگارنگ ۴۶۷ — ماهور (سیما بینا، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_467.mp3',
  ),
  GolhaTrack(
    id: 'gr_468',
    title: 'گل‌های رنگارنگ ۴۶۸ — ماهور (عهدیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_468.mp3',
  ),
  GolhaTrack(
    id: 'gr_469',
    title: 'گل‌های رنگارنگ ۴۶۹ — افشاری (سیما بینا، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_469.mp3',
  ),
  GolhaTrack(
    id: 'gr_470',
    title: 'گل‌های رنگارنگ ۴۷۰ — سه‌گاه (هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_470.mp3',
  ),
  GolhaTrack(
    id: 'gr_471',
    title: 'گل‌های رنگارنگ ۴۷۱ — سه‌گاه (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_471.mp3',
  ),
  GolhaTrack(
    id: 'gr_472',
    title: 'گل‌های رنگارنگ ۴۷۲ — همایون (مرضیه، محمدرضا شجریان)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'محمدرضا شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_472.mp3',
  ),
  GolhaTrack(
    id: 'gr_473',
    title: 'گل‌های رنگارنگ ۴۷۳ — شور (رویا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['رویا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_473.mp3',
  ),
  GolhaTrack(
    id: 'gr_474',
    title: 'گل‌های رنگارنگ ۴۷۴ — چهارگاه (پوران)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_474.mp3',
  ),
  GolhaTrack(
    id: 'gr_475',
    title: 'گل‌های رنگارنگ ۴۷۵ — نوا (عهدیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • نوا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_475.mp3',
  ),
  GolhaTrack(
    id: 'gr_476',
    title: 'گل‌های رنگارنگ ۴۷۶ — دشتی (عهدیه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_476.mp3',
  ),
  GolhaTrack(
    id: 'gr_477',
    title: 'گل‌های رنگارنگ ۴۷۷ — چهارگاه (ناهید دایی‌جواد، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_477.mp3',
  ),
  GolhaTrack(
    id: 'gr_478',
    title: 'گل‌های رنگارنگ ۴۷۸ — افشاری (ناهید دایی‌جواد، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_478.mp3',
  ),
  GolhaTrack(
    id: 'gr_479',
    title: 'گل‌های رنگارنگ ۴۷۹ — بیات اصفهان (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_479.mp3',
  ),
  GolhaTrack(
    id: 'gr_480',
    title: 'گل‌های رنگارنگ ۴۸۰ — همایون (سیما بینا، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_480.mp3',
  ),
  GolhaTrack(
    id: 'gr_481',
    title: 'گل‌های رنگارنگ ۴۸۱ — ماهور (عهدیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_481.mp3',
  ),
  GolhaTrack(
    id: 'gr_482',
    title: 'گل‌های رنگارنگ ۴۸۲ — ماهور (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_482.mp3',
  ),
  GolhaTrack(
    id: 'gr_483',
    title: 'گل‌های رنگارنگ ۴۸۳ — همایون (سیما بینا، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_483.mp3',
  ),
  GolhaTrack(
    id: 'gr_484',
    title: 'گل‌های رنگارنگ ۴۸۴ — سه‌گاه (مهستی، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مهستی', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_484.mp3',
  ),
  GolhaTrack(
    id: 'gr_485',
    title: 'گل‌های رنگارنگ ۴۸۵ — ماهور (هایده، بنان، الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده', 'بنان', 'الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_485.mp3',
  ),
  GolhaTrack(
    id: 'gr_486',
    title: 'گل‌های رنگارنگ ۴۸۶ — شور (عهدیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_486.mp3',
  ),
  GolhaTrack(
    id: 'gr_487',
    title: 'گل‌های رنگارنگ ۴۸۷ — شور (هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_487.mp3',
  ),
  GolhaTrack(
    id: 'gr_488',
    title: 'گل‌های رنگارنگ ۴۸۸ — شور (رویا، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['رویا', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_488.mp3',
  ),
  GolhaTrack(
    id: 'gr_489',
    title: 'گل‌های رنگارنگ ۴۸۹ — سه‌گاه (سیما بینا، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_489.mp3',
  ),
  GolhaTrack(
    id: 'gr_490',
    title: 'گل‌های رنگارنگ ۴۹۰ — شور (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_490.mp3',
  ),
  GolhaTrack(
    id: 'gr_491',
    title: 'گل‌های رنگارنگ ۴۹۱ — ماهور (سیما بینا، ایرج، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'ایرج', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_491.mp3',
  ),
  GolhaTrack(
    id: 'gr_492',
    title: 'گل‌های رنگارنگ ۴۹۲ — همایون (عهدیه، محمودی خوانساری، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'محمودی خوانساری', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_492.mp3',
  ),
  GolhaTrack(
    id: 'gr_492b',
    title: 'گل‌های رنگارنگ ۴۹۲ب — همایون (عهدیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_492B.mp3',
  ),
  GolhaTrack(
    id: 'gr_493',
    title: 'گل‌های رنگارنگ ۴۹۳ — بیات ترک (سیما بینا، اکبر گلپایگانی، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'اکبر گلپایگانی', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_493.mp3',
  ),
  GolhaTrack(
    id: 'gr_493b',
    title: 'گل‌های رنگارنگ ۴۹۳ب — بیات ترک (سیما بینا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_493B.mp3',
  ),
  GolhaTrack(
    id: 'gr_494',
    title: 'گل‌های رنگارنگ ۴۹۴ — بیات اصفهان (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_494.mp3',
  ),
  GolhaTrack(
    id: 'gr_495',
    title: 'گل‌های رنگارنگ ۴۹۵ — همایون (هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_495.mp3',
  ),
  GolhaTrack(
    id: 'gr_496',
    title: 'گل‌های رنگارنگ ۴۹۶ — بیات زند (ایرج، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات زند',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ایرج', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_496.mp3',
  ),
  GolhaTrack(
    id: 'gr_497',
    title: 'گل‌های رنگارنگ ۴۹۷ — شور (سیما بینا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_497.mp3',
  ),
  GolhaTrack(
    id: 'gr_498',
    title: 'گل‌های رنگارنگ ۴۹۸ — ماهور (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_498.mp3',
  ),
  GolhaTrack(
    id: 'gr_498b',
    title: 'گل‌های رنگارنگ ۴۹۸ب — ماهور (مرضیه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_498B.mp3',
  ),
  GolhaTrack(
    id: 'gr_499',
    title: 'گل‌های رنگارنگ ۴۹۹ — افشاری (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_499.mp3',
  ),
  GolhaTrack(
    id: 'gr_500',
    title: 'گل‌های رنگارنگ ۵۰۰ — همایون (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_500.mp3',
  ),
  GolhaTrack(
    id: 'gr_501',
    title: 'گل‌های رنگارنگ ۵۰۱ — سه‌گاه (سیما بینا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_501.mp3',
  ),
  GolhaTrack(
    id: 'gr_502',
    title: 'گل‌های رنگارنگ ۵۰۲ — سه‌گاه (مرضیه، عبدالوهاب شهیدی، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'عبدالوهاب شهیدی', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_502.mp3',
  ),
  GolhaTrack(
    id: 'gr_503',
    title: 'گل‌های رنگارنگ ۵۰۳ — شور (پروین، حسین قوامی، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'حسین قوامی', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_503.mp3',
  ),
  GolhaTrack(
    id: 'gr_504',
    title: 'گل‌های رنگارنگ ۵۰۴ — سه‌گاه (مرضیه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_504.mp3',
  ),
  GolhaTrack(
    id: 'gr_505',
    title: 'گل‌های رنگارنگ ۵۰۵ — ابوعطا (پوران، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_505.mp3',
  ),
  GolhaTrack(
    id: 'gr_506',
    title: 'گل‌های رنگارنگ ۵۰۶ — همایون (هایده، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_506.mp3',
  ),
  GolhaTrack(
    id: 'gr_507',
    title: 'گل‌های رنگارنگ ۵۰۷ — ابوعطا (عهدیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_507.mp3',
  ),
  GolhaTrack(
    id: 'gr_508',
    title: 'گل‌های رنگارنگ ۵۰۸ — ماهور (سیما بینا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_508.mp3',
  ),
  GolhaTrack(
    id: 'gr_509',
    title: 'گل‌های رنگارنگ ۵۰۹ — همایون (عهدیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_509.mp3',
  ),
  GolhaTrack(
    id: 'gr_510',
    title: 'گل‌های رنگارنگ ۵۱۰ — سه‌گاه (الهه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_510.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (۵۱۰ب تا ۵۵۰ — بدون ۵۲۱ب و ۵۳۰ب به دلیل نداشتن لینک)
const List<GolhaTrack> _golhaRangarang510bTo550Tracks = [
  GolhaTrack(
    id: 'gr_510b',
    title: 'گل‌های رنگارنگ ۵۱۰ب — سه‌گاه (الهه، ایرج، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'ایرج', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_510B.mp3',
  ),
  GolhaTrack(
    id: 'gr_511',
    title: 'گل‌های رنگارنگ ۵۱۱ — ابوعطا (سیما بینا، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_511.mp3',
  ),
  GolhaTrack(
    id: 'gr_512',
    title: 'گل‌های رنگارنگ ۵۱۲ — افشاری (پوران، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_512.mp3',
  ),
  GolhaTrack(
    id: 'gr_512b',
    title: 'گل‌های رنگارنگ ۵۱۲ب — افشاری (پوران، اکبر گلپایگانی، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'اکبر گلپایگانی', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_512B.mp3',
  ),  GolhaTrack(
    id: 'gr_514',    title: 'گل‌های رنگارنگ ۵۱۴ — ماهور (عهدیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_514.mp3',
  ),
  GolhaTrack(
    id: 'gr_515',
    title: 'گل‌های رنگارنگ ۵۱۵ — همایون (هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_515.mp3',
  ),
  GolhaTrack(
    id: 'gr_516',
    title: 'گل‌های رنگارنگ ۵۱۶ — بیات اصفهان (مهستی، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مهستی', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_516.mp3',
  ),
  GolhaTrack(
    id: 'gr_517',
    title: 'گل‌های رنگارنگ ۵۱۷ — بیات اصفهان (جمال وفایی، سیما بینا)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['جمال وفایی', 'سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_517.mp3',
  ),
  GolhaTrack(
    id: 'gr_518',
    title: 'گل‌های رنگارنگ ۵۱۸ — سه‌گاه (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_518.mp3',
  ),
  GolhaTrack(
    id: 'gr_519',
    title: 'گل‌های رنگارنگ ۵۱۹ — ماهور (محمدرضا شجریان، سیما بینا)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمدرضا شجریان', 'سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_519.mp3',
  ),
  GolhaTrack(
    id: 'gr_520',
    title: 'گل‌های رنگارنگ ۵۲۰ — سه‌گاه (هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_520.mp3',
  ),
  GolhaTrack(
    id: 'gr_521',
    title: 'گل‌های رنگارنگ ۵۲۱ — دشتی (حسین قوامی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_521.mp3',
  ),
  GolhaTrack(
    id: 'gr_522',
    title: 'گل‌های رنگارنگ ۵۲۲ — ابوعطا (پوران، ایرج، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'ایرج', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_522.mp3',
  ),
  GolhaTrack(
    id: 'gr_523',
    title: 'گل‌های رنگارنگ ۵۲۳ — بیات اصفهان (عبدالوهاب شهیدی، مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی', 'مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_523.mp3',
  ),
  GolhaTrack(
    id: 'gr_524',
    title: 'گل‌های رنگارنگ ۵۲۴ — ماهور (سیما بینا، محمدرضا شجریان، عهدیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'محمدرضا شجریان', 'عهدیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_524.mp3',
  ),
  GolhaTrack(
    id: 'gr_525',
    title: 'گل‌های رنگارنگ ۵۲۵ — سه‌گاه (رویا، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['رویا', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_525.mp3',
  ),
  GolhaTrack(
    id: 'gr_526',
    title: 'گل‌های رنگارنگ ۵۲۶ — بیات اصفهان (ایرج، مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ایرج', 'مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_526.mp3',
  ),
  GolhaTrack(
    id: 'gr_527',
    title: 'گل‌های رنگارنگ ۵۲۷ — ماهور (محمودی خوانساری، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_527.mp3',
  ),
  GolhaTrack(
    id: 'gr_528',
    title: 'گل‌های رنگارنگ ۵۲۸ — بیات اصفهان (عبدالوهاب شهیدی، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_528.mp3',
  ),
  GolhaTrack(
    id: 'gr_529',
    title: 'گل‌های رنگارنگ ۵۲۹ — بیات اصفهان (محمودی خوانساری، مهستی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'مهستی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_529.mp3',
  ),
  GolhaTrack(
    id: 'gr_529b',
    title: 'گل‌های رنگارنگ ۵۲۹ب — بیات اصفهان (محمودی خوانساری، مهستی، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'مهستی', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_529B.mp3',
  ),
  GolhaTrack(
    id: 'gr_530',
    title: 'گل‌های رنگارنگ ۵۳۰ — همایون (اکبر گلپایگانی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_530.mp3',
  ),
  GolhaTrack(
    id: 'gr_531',
    title: 'گل‌های رنگارنگ ۵۳۱ — دشتی (مرضیه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_531.mp3',
  ),
  GolhaTrack(
    id: 'gr_532',
    title: 'گل‌های رنگارنگ ۵۳۲ — ماهور (عهدیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_532.mp3',
  ),
  GolhaTrack(
    id: 'gr_533',
    title: 'گل‌های رنگارنگ ۵۳۳ — شور (الهه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_533.mp3',
  ),
  GolhaTrack(
    id: 'gr_534',
    title: 'گل‌های رنگارنگ ۵۳۴ — دشتی (عهدیه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_534.mp3',
  ),
  GolhaTrack(
    id: 'gr_535',
    title: 'گل‌های رنگارنگ ۵۳۵ — همایون (عهدیه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_535.mp3',
  ),
  GolhaTrack(
    id: 'gr_536',
    title: 'گل‌های رنگارنگ ۵۳۶ — همایون (عهدیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_536.mp3',
  ),
  GolhaTrack(
    id: 'gr_537',
    title: 'گل‌های رنگارنگ ۵۳۷ — سه‌گاه (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_537.mp3',
  ),
  GolhaTrack(
    id: 'gr_538',
    title: 'گل‌های رنگارنگ ۵۳۸ — همایون (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_538.mp3',
  ),
  GolhaTrack(
    id: 'gr_539',
    title: 'گل‌های رنگارنگ ۵۳۹ — شور (اکبر گلپایگانی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_539.mp3',
  ),
  GolhaTrack(
    id: 'gr_540',
    title: 'گل‌های رنگارنگ ۵۴۰ — نوا (محمودی خوانساری، هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • نوا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_540.mp3',
  ),
  GolhaTrack(
    id: 'gr_541',
    title: 'گل‌های رنگارنگ ۵۴۱ — افشاری (جمال وفایی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['جمال وفایی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_541.mp3',
  ),
  GolhaTrack(
    id: 'gr_541b',
    title: 'گل‌های رنگارنگ ۵۴۱ب — افشاری (جمال وفایی، الهه، محمدرضا شجریان)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['جمال وفایی', 'الهه', 'محمدرضا شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_541B.mp3',
  ),
  GolhaTrack(
    id: 'gr_542',
    title: 'گل‌های رنگارنگ ۵۴۲ — ماهور (ایرج، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ایرج', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_542.mp3',
  ),
  GolhaTrack(
    id: 'gr_543',
    title: 'گل‌های رنگارنگ ۵۴۳ — همایون (ایرج، سیما بینا)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ایرج', 'سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_543.mp3',
  ),
  GolhaTrack(
    id: 'gr_544',
    title: 'گل‌های رنگارنگ ۵۴۴ — ابوعطا (عبدالوهاب شهیدی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_544.mp3',
  ),
  GolhaTrack(
    id: 'gr_545',
    title: 'گل‌های رنگارنگ ۵۴۵ — بیات اصفهان (اکبر گلپایگانی، مهستی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'مهستی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_545.mp3',
  ),
  GolhaTrack(
    id: 'gr_545b',
    title: 'گل‌های رنگارنگ ۵۴۵ب — بیات اصفهان (اکبر گلپایگانی، مهستی، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'مهستی', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_545B.mp3',
  ),
  GolhaTrack(
    id: 'gr_546',
    title: 'گل‌های رنگارنگ ۵۴۶ — ماهور (محمودی خوانساری، سیما بینا)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_546.mp3',
  ),
  GolhaTrack(
    id: 'gr_547',
    title: 'گل‌های رنگارنگ ۵۴۷ — افشاری (جمال وفایی، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['جمال وفایی', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_547.mp3',
  ),
  GolhaTrack(
    id: 'gr_548',
    title: 'گل‌های رنگارنگ ۵۴۸ — دشتی (هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_548.mp3',
  ),
  GolhaTrack(
    id: 'gr_549',
    title: 'گل‌های رنگارنگ ۵۴۹ — چهارگاه (مرضیه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_549.mp3',
  ),
  GolhaTrack(
    id: 'gr_550',
    title: 'گل‌های رنگارنگ ۵۵۰ — افشاری (رویا، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['رویا', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_550.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (۵۵۱ تا ۵۸۱ — مطابق تصویر و لینک‌های ارسالی)
const List<GolhaTrack> _golhaRangarang551To581Tracks = [
  GolhaTrack(
    id: 'gr_551',
    title: 'گل‌های رنگارنگ ۵۵۱ — بیات ترک (عهدیه، جمال وفایی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'جمال وفایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_551.mp3',
  ),
  GolhaTrack(
    id: 'gr_552',
    title: 'گل‌های رنگارنگ ۵۵۲ — چهارگاه (حسین قوامی، سیما بینا)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_552.mp3',
  ),
  GolhaTrack(
    id: 'gr_553',
    title: 'گل‌های رنگارنگ ۵۵۳ — همایون (ایرج، هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ایرج', 'هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_553.mp3',
  ),
  GolhaTrack(
    id: 'gr_554',
    title: 'گل‌های رنگارنگ ۵۵۴ — دشتی (محمودی خوانساری، سیما بینا)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_554.mp3',
  ),
  GolhaTrack(
    id: 'gr_556',
    title: 'گل‌های رنگارنگ ۵۵۶ — بیات اصفهان (اکبر گلپایگانی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_556.mp3',
  ),
  GolhaTrack(
    id: 'gr_557',
    title: 'گل‌های رنگارنگ ۵۵۷ — ماهور (محمودی خوانساری، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_557.mp3',
  ),
  GolhaTrack(
    id: 'gr_557b',
    title: 'گل‌های رنگارنگ ۵۵۷ب — ماهور (محمودی خوانساری، الهه، جمال وفایی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'الهه', 'جمال وفایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_557B.mp3',
  ),
  GolhaTrack(
    id: 'gr_558',
    title: 'گل‌های رنگارنگ ۵۵۸ — چهارگاه (عبدالوهاب شهیدی، مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی', 'مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_558.mp3',
  ),
  GolhaTrack(
    id: 'gr_559',
    title: 'گل‌های رنگارنگ ۵۵۹ — ماهور (جمال وفایی، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['جمال وفایی', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_559.mp3',
  ),
  GolhaTrack(
    id: 'gr_559b',
    title: 'گل‌های رنگارنگ ۵۵۹ب — ماهور (جمال وفایی، عهدیه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['جمال وفایی', 'عهدیه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_559B.mp3',
  ),
  GolhaTrack(
    id: 'gr_560',
    title: 'گل‌های رنگارنگ ۵۶۰ — چهارگاه (محمودی خوانساری، مهستی)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'مهستی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_560.mp3',
  ),
  GolhaTrack(
    id: 'gr_561',
    title: 'گل‌های رنگارنگ ۵۶۱ — ماهور (هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_561.mp3',
  ),
  GolhaTrack(
    id: 'gr_562',
    title: 'گل‌های رنگارنگ ۵۶۲ — دشتی (عبدالوهاب شهیدی، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_562.mp3',
  ),
  GolhaTrack(
    id: 'gr_562b',
    title: 'گل‌های رنگارنگ ۵۶۲ب — دشتی (عبدالوهاب شهیدی، عهدیه، محمدرضا شجریان)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی', 'عهدیه', 'محمدرضا شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_562B.mp3',
  ),
  GolhaTrack(
    id: 'gr_563',
    title: 'گل‌های رنگارنگ ۵۶۳ — شور (جمال وفایی، پروین)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['جمال وفایی', 'پروین'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_563.mp3',
  ),
  GolhaTrack(
    id: 'gr_564',
    title: 'گل‌های رنگارنگ ۵۶۴ — سه‌گاه (محمودی خوانساری، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_564.mp3',
  ),
  GolhaTrack(
    id: 'gr_565',
    title: 'گل‌های رنگارنگ ۵۶۵ — بیات اصفهان (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_565.mp3',
  ),
  GolhaTrack(
    id: 'gr_566',
    title: 'گل‌های رنگارنگ ۵۶۶ — دشتی (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_566.mp3',
  ),
  GolhaTrack(
    id: 'gr_567',
    title: 'گل‌های رنگارنگ ۵۶۷ — دشتی (محمدرضا شجریان، سیما بینا)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمدرضا شجریان', 'سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_567.mp3',
  ),
  GolhaTrack(
    id: 'gr_568',
    title: 'گل‌های رنگارنگ ۵۶۸ — دشتی (حسین قوامی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_568.mp3',
  ),
  GolhaTrack(
    id: 'gr_569',
    title: 'گل‌های رنگارنگ ۵۶۹ — ابوعطا (ایرج، مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ایرج', 'مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_569.mp3',
  ),
  GolhaTrack(
    id: 'gr_569b',
    title: 'گل‌های رنگارنگ ۵۶۹ب — ابوعطا (ایرج، مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ایرج', 'مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_569B.mp3',
  ),
  GolhaTrack(
    id: 'gr_570',
    title: 'گل‌های رنگارنگ ۵۷۰ — شور (حمیرا)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_570.mp3',
  ),
  GolhaTrack(
    id: 'gr_571',
    title: 'گل‌های رنگارنگ ۵۷۱ — بیات اصفهان (عبدالوهاب شهیدی، رویا)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی', 'رویا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_571.mp3',
  ),
  GolhaTrack(
    id: 'gr_572',
    title: 'گل‌های رنگارنگ ۵۷۲ — ابوعطا (حسین قوامی، پروین)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'پروین'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_572.mp3',
  ),
  GolhaTrack(
    id: 'gr_572b',
    title: 'گل‌های رنگارنگ ۵۷۲ب — ابوعطا (حسین قوامی، محمدرضا شجریان، پروین)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'محمدرضا شجریان', 'پروین'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_572B.mp3',
  ),
  GolhaTrack(
    id: 'gr_573',
    title: 'گل‌های رنگارنگ ۵۷۳ — ابوعطا (حسین قوامی، مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_573.mp3',
  ),
  GolhaTrack(
    id: 'gr_574',
    title: 'گل‌های رنگارنگ ۵۷۴ — دشتی (عبدالوهاب شهیدی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_574.mp3',
  ),
  GolhaTrack(
    id: 'gr_574b',
    title: 'گل‌های رنگارنگ ۵۷۴ب — دشتی (محمدرضا شجریان، اکبر گلپایگانی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمدرضا شجریان', 'اکبر گلپایگانی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_574B.mp3',
  ),
  GolhaTrack(
    id: 'gr_575',
    title: 'گل‌های رنگارنگ ۵۷۵ — بیات اصفهان (سیمین غانم، محمدرضا شجریان)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',    singers: ['سیمین غانم', 'محمدرضا شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_575.mp3',  ),
  GolhaTrack(
    id: 'gr_576',
    title: 'گل‌های رنگارنگ ۵۷۶ — سه‌گاه (مهستی، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مهستی', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_576.mp3',
  ),
  GolhaTrack(
    id: 'gr_577',
    title: 'گل‌های رنگارنگ ۵۷۷ — بیات اصفهان (سیما بینا، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_577.mp3',
  ),
  GolhaTrack(
    id: 'gr_578',
    title: 'گل‌های رنگارنگ ۵۷۸ — سه‌گاه (مرضیه، محمدرضا شجریان)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'محمدرضا شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_578.mp3',
  ),
  GolhaTrack(
    id: 'gr_579',
    title: 'گل‌های رنگارنگ ۵۷۹ — نوا (هایده)',
    modeOrAvaz: 'گل‌های رنگارنگ • نوا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_579.mp3',
  ),
  GolhaTrack(
    id: 'gr_580',
    title: 'گل‌های رنگارنگ ۵۸۰ — افشاری (هایده، محمدرضا شجریان)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده', 'محمدرضا شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_580.mp3',
  ),
  GolhaTrack(
    id: 'gr_580b',
    title: 'گل‌های رنگارنگ ۵۸۰ب — افشاری (هایده، محمدرضا شجریان)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده', 'محمدرضا شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_580B.mp3',
  ),
  GolhaTrack(
    id: 'gr_581',
    title: 'گل‌های رنگارنگ ۵۸۱ — ابوعطا (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_581.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (سری دوم — ۱۶ قطعه جدید)
const List<GolhaTrack> _golhaRangarangBatch2Tracks = [
  GolhaTrack(
    id: 'gr_batch2_563',
    title: 'گل‌های رنگارنگ ۵۶۳ — شور (جمال وفایی، پروین)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور • ۱۳۵۰',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['جمال وفایی', 'پروین'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_563.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_564',
    title: 'گل‌های رنگارنگ ۵۶۴ — سه‌گاه (محمودی خوانساری، عهدیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه • ۱۳۵۰',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_564.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_543',
    title: 'گل‌های رنگارنگ ۵۴۳ — همایون (ایرج، سیما بینا)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون • ۱۳۴۹',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ایرج', 'سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_543.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_544',
    title: 'گل‌های رنگارنگ ۵۴۴ — ابوعطا (عبدالوهاب شهیدی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا • ۱۳۴۹',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_544.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_545',
    title: 'گل‌های رنگارنگ ۵۴۵ — بیات اصفهان (اکبر گلپایگانی، مهستی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان • ۱۳۴۹',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'مهستی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_545.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_509',
    title: 'گل‌های رنگارنگ ۵۰۹ — همایون (عهدیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون • ۱۳۴۸',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_509.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_510',
    title: 'گل‌های رنگارنگ ۵۱۰ — سه‌گاه (الهه، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه • ۱۳۴۸',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_510.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_451',
    title: 'گل‌های رنگارنگ ۴۵۱ — دشتی (الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی • ۱۳۴۶',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_451.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_452',
    title: 'گل‌های رنگارنگ ۴۵۲ — همایون (عهدیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون • ۱۳۴۶',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_452.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_413',
    title: 'گل‌های رنگارنگ ۴۱۳ — افشاری (ناهید دایی‌جواد، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری • ۱۳۴۵',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_413.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_415',
    title: 'گل‌های رنگارنگ ۴۱۵ — بیات ترک (پروین، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک • ۱۳۴۵',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_415.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_416',
    title: 'گل‌های رنگارنگ ۴۱۶ — بیات اصفهان (سیما بینا، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان • ۱۳۴۵',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_416.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_327c',
    title: 'گل‌های رنگارنگ ۳۲۷ث — همایون (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون • ۱۳۴۲',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_327C.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_328',
    title: 'گل‌های رنگارنگ ۳۲۸ — بیات ترک (پروین، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک • ۱۳۴۲',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_328.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_308',
    title: 'گل‌های رنگارنگ ۳۰۸ — بیات ترک (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک • ۱۳۴۱',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_308.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch2_219b',
    title: 'گل‌های رنگارنگ ۲۱۹ب — شور (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور • ۱۳۳۸',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_219B.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (سری سوم — ۱۴ قطعه یکتا، بدون GR_172 تکراری)
const List<GolhaTrack> _golhaRangarangBatch3Tracks = [
  GolhaTrack(
    id: 'gr_batch3_100',
    title: 'گل‌های رنگارنگ ۱۰۰ — ماهور (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_100.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_102',
    title: 'گل‌های رنگارنگ ۱۰۲ — همایون (خاطره پروانه)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['خاطره پروانه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_102.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_103',
    title: 'گل‌های رنگارنگ ۱۰۳ — دشتی (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_103.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_104',
    title: 'گل‌های رنگارنگ ۱۰۴ — همایون (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_104.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_107',
    title: 'گل‌های رنگارنگ ۱۰۷ — سه‌گاه (عبدالعلی وزیری)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالعلی وزیری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_107.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_109',
    title: 'گل‌های رنگارنگ ۱۰۹ — سه‌گاه (بنان، مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان', 'مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_109.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_185',
    title: 'گل‌های رنگارنگ ۱۸۵ — چهارگاه (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_185.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_190',
    title: 'گل‌های رنگارنگ ۱۹۰ — سه‌گاه (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_190.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_195b',
    title: 'گل‌های رنگارنگ ۱۹۵ب — سه‌گاه (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_195B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_196',
    title: 'گل‌های رنگارنگ ۱۹۶ — ابوعطا (الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_196.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_196b',
    title: 'گل‌های رنگارنگ ۱۹۶ب — ابوعطا (اکبر گلپایگانی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_196B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_197',
    title: 'گل‌های رنگارنگ ۱۹۷ — دشتی (مرضیه، بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_197.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_197b',
    title: 'گل‌های رنگارنگ ۱۹۷ب — دشتی (اکبر گلپایگانی، مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_197B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch3_200',
    title: 'گل‌های رنگارنگ ۲۰۰ — دشتی (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_200.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (سری چهارم — ۲۲ قطعه یکتا، بدون GR_201 و GR_219B تکراری)
const List<GolhaTrack> _golhaRangarangBatch4Tracks = [
  GolhaTrack(
    id: 'gr_batch4_200b',
    title: 'گل‌های رنگارنگ ۲۰۰ب — دشتی (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_200B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_203',
    title: 'گل‌های رنگارنگ ۲۰۳ — سه‌گاه (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_203.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_204',
    title: 'گل‌های رنگارنگ ۲۰۴ — ابوعطا (سید جواد ذبیحی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سید جواد ذبیحی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_204.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_205',
    title: 'گل‌های رنگارنگ ۲۰۵ — افشاری (بنان، حسین قوامی، مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان', 'حسین قوامی', 'مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_205.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_205b',
    title: 'گل‌های رنگارنگ ۲۰۵ب — افشاری (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_205B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_206',
    title: 'گل‌های رنگارنگ ۲۰۶ — سه‌گاه (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_206.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_209',
    title: 'گل‌های رنگارنگ ۲۰۹ — سه‌گاه (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_209.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_209b',
    title: 'گل‌های رنگارنگ ۲۰۹ب — سه‌گاه (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_209B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_210',
    title: 'گل‌های رنگارنگ ۲۱۰ — نوا (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • نوا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_210.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_210b',
    title: 'گل‌های رنگارنگ ۲۱۰ب — نوا (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • نوا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_210B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_211',
    title: 'گل‌های رنگارنگ ۲۱۱ — سه‌گاه (مرضیه، بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_211.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_212',
    title: 'گل‌های رنگارنگ ۲۱۲ — ماهور (حسین قوامی، بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_212.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_213',
    title: 'گل‌های رنگارنگ ۲۱۳ — همایون (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_213.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_214b',
    title: 'گل‌های رنگارنگ ۲۱۴ب — سه‌گاه (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_214B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_215',
    title: 'گل‌های رنگارنگ ۲۱۵ — ماهور (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_215.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_216',
    title: 'گل‌های رنگارنگ ۲۱۶ — سه‌گاه (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_216.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_216b',
    title: 'گل‌های رنگارنگ ۲۱۶ب — سه‌گاه (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_216B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_217',
    title: 'گل‌های رنگارنگ ۲۱۷ — دشتی (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_217.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_217b',
    title: 'گل‌های رنگارنگ ۲۱۷ب — دشتی (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_217B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_218',
    title: 'گل‌های رنگارنگ ۲۱۸ — ابوعطا (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_218.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_219',
    title: 'گل‌های رنگارنگ ۲۱۹ — شور (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_219.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch4_220b',
    title: 'گل‌های رنگارنگ ۲۲۰ب — دشتی (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_220B.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (سری پنجم — ۲۲ قطعه یکتا، بدون GR_236 تکراری)
const List<GolhaTrack> _golhaRangarangBatch5Tracks = [
  GolhaTrack(
    id: 'gr_batch5_221',
    title: 'گل‌های رنگارنگ ۲۲۱ — ابوعطا (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_221.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_222',
    title: 'گل‌های رنگارنگ ۲۲۲ — همایون (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_222.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_224b',
    title: 'گل‌های رنگارنگ ۲۲۴ب — بیات اصفهان (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_224B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_224c',
    title: 'گل‌های رنگارنگ ۲۲۴ث — بیات اصفهان (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_224C.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_225',
    title: 'گل‌های رنگارنگ ۲۲۵ — افشاری (مرضیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_225.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_226',
    title: 'گل‌های رنگارنگ ۲۲۶ — سه‌گاه (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_226.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_227',
    title: 'گل‌های رنگارنگ ۲۲۷ — ابوعطا (مرضیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_227.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_227b',
    title: 'گل‌های رنگارنگ ۲۲۷ب — ابوعطا (مرضیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_227B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_228',
    title: 'گل‌های رنگارنگ ۲۲۸ — افشاری (بنان، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_228.mp3',
  ),  GolhaTrack(
    id: 'gr_batch5_228b',
    title: 'گل‌های رنگارنگ ۲۲۸ب — افشاری (بنان، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_228B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_228c',
    title: 'گل‌های رنگارنگ ۲۲۸ث — افشاری (بنان، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_228C.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_229',
    title: 'گل‌های رنگارنگ ۲۲۹ — بیات زند (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات زند',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_229.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_230',
    title: 'گل‌های رنگارنگ ۲۳۰ — دشتی (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_230.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_231',
    title: 'گل‌های رنگارنگ ۲۳۱ — سه‌گاه (مرضیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_231.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_232',
    title: 'گل‌های رنگارنگ ۲۳۲ — دشتی (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_232.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_233',
    title: 'گل‌های رنگارنگ ۲۳۳ — سه‌گاه (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_233.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_234',
    title: 'گل‌های رنگارنگ ۲۳۴ — دشتی (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_234.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_235',
    title: 'گل‌های رنگارنگ ۲۳۵ — بیات اصفهان (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_235.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_236b',
    title: 'گل‌های رنگارنگ ۲۳۶ب — دشتی (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_236B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_237',
    title: 'گل‌های رنگارنگ ۲۳۷ — ماهور (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_237.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_238',
    title: 'گل‌های رنگارنگ ۲۳۸ — بیات اصفهان (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_238.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_239',
    title: 'گل‌های رنگارنگ ۲۳۹ — بیات اصفهان (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_239.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch5_240',
    title: 'گل‌های رنگارنگ ۲۴۰ — افشاری (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_240.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (سری ششم — ۲۲ قطعه یکتا، بدون GR_256 تکراری)
const List<GolhaTrack> _golhaRangarangBatch6Tracks = [
  GolhaTrack(
    id: 'gr_batch6_241',
    title: 'گل‌های رنگارنگ ۲۴۱ — دشتی (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_241.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_241b',
    title: 'گل‌های رنگارنگ ۲۴۱ب — دشتی (محمودی خوانساری، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمودی خوانساری', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_241B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_241c',
    title: 'گل‌های رنگارنگ ۲۴۱ث — دشتی (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_241C.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_242',
    title: 'گل‌های رنگارنگ ۲۴۲ — شور (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_242.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_243',
    title: 'گل‌های رنگارنگ ۲۴۳ — بیات اصفهان (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_243.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_244',
    title: 'گل‌های رنگارنگ ۲۴۴ — همایون (مرضیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_244.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_245',
    title: 'گل‌های رنگارنگ ۲۴۵ — همایون (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_245.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_246',
    title: 'گل‌های رنگارنگ ۲۴۶ — دشتی (اکبر گلپایگانی، الهه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_246.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_246b',
    title: 'گل‌های رنگارنگ ۲۴۶ب — دشتی (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_246B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_247',
    title: 'گل‌های رنگارنگ ۲۴۷ — افشاری (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_247.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_248',
    title: 'گل‌های رنگارنگ ۲۴۸ — چهارگاه (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_248.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_249',
    title: 'گل‌های رنگارنگ ۲۴۹ — شور (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_249.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_250',
    title: 'گل‌های رنگارنگ ۲۵۰ — دشتی (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_250.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_251',
    title: 'گل‌های رنگارنگ ۲۵۱ — همایون (بنان، حسین قوامی، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان', 'حسین قوامی', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_251.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_252',
    title: 'گل‌های رنگارنگ ۲۵۲ — همایون (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_252.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_254',
    title: 'گل‌های رنگارنگ ۲۵۴ — بیات اصفهان (مرضیه، بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_254.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_257',
    title: 'گل‌های رنگارنگ ۲۵۷ — بیات اصفهان (مرضیه، بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_257.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_258',
    title: 'گل‌های رنگارنگ ۲۵۸ — افشاری (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_258.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_259',
    title: 'گل‌های رنگارنگ ۲۵۹ — افشاری (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_259.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_260',
    title: 'گل‌های رنگارنگ ۲۶۰ — افشاری (الهه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_260.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_261',
    title: 'گل‌های رنگارنگ ۲۶۱ — دشتی (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_261.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch6_262',
    title: 'گل‌های رنگارنگ ۲۶۲ — ماهور (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_262.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (سری هفتم — ۲۵ قطعه یکتا)
const List<GolhaTrack> _golhaRangarangBatch7Tracks = [
  GolhaTrack(
    id: 'gr_batch7_263',
    title: 'گل‌های رنگارنگ ۲۶۳ — ماهور (حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_263.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_264b',
    title: 'گل‌های رنگارنگ ۲۶۴ب — دشتی (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_264B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_265',
    title: 'گل‌های رنگارنگ ۲۶۵ — بیات اصفهان (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_265.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_266',
    title: 'گل‌های رنگارنگ ۲۶۶ — دشتی (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_266.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_266b',
    title: 'گل‌های رنگارنگ ۲۶۶ب — دشتی (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_266B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_267',
    title: 'گل‌های رنگارنگ ۲۶۷ — بیات اصفهان (بنان)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_267.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_269',
    title: 'گل‌های رنگارنگ ۲۶۹ — دشتی (سیما بینا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_269.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_270',
    title: 'گل‌های رنگارنگ ۲۷۰ — همایون (پروین، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_270.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_270b',
    title: 'گل‌های رنگارنگ ۲۷۰ب — همایون (پروین، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_270B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_271',
    title: 'گل‌های رنگارنگ ۲۷۱ — ابوعطا (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_271.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_275',
    title: 'گل‌های رنگارنگ ۲۷۵ — سه‌گاه (حسین قوامی، پروین)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'پروین'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_275.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_275b',
    title: 'گل‌های رنگارنگ ۲۷۵ب — سه‌گاه (پروین، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_275B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_276',
    title: 'گل‌های رنگارنگ ۲۷۶ — همایون (روح‌بخش، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['روح‌بخش', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_276.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_277',
    title: 'گل‌های رنگارنگ ۲۷۷ — سه‌گاه (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_277.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_278',
    title: 'گل‌های رنگارنگ ۲۷۸ — همایون (پروین، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_278.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_280',
    title: 'گل‌های رنگارنگ ۲۸۰ — ماهور (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_280.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_281',
    title: 'گل‌های رنگارنگ ۲۸۱ — بیات ترک (پروین، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_281.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_282',
    title: 'گل‌های رنگارنگ ۲۸۲ — ماهور (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_282.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_283',
    title: 'گل‌های رنگارنگ ۲۸۳ — ماهور (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_283.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_285',
    title: 'گل‌های رنگارنگ ۲۸۵ — ابوعطا (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_285.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_286',
    title: 'گل‌های رنگارنگ ۲۸۶ — افشاری (مرضیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_286.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_286b',
    title: 'گل‌های رنگارنگ ۲۸۶ب — نوا (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • نوا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_286B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_287',
    title: 'گل‌های رنگارنگ ۲۸۷ — ابوعطا (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_287.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_288',
    title: 'گل‌های رنگارنگ ۲۸۸ — ماهور (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_288.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch7_290',
    title: 'گل‌های رنگارنگ ۲۹۰ — بیات ترک (روح‌بخش، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['روح‌بخش', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_290.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (سری هشتم — ۱۷ قطعه یکتا، بدون GR_308 و GR_309 تکراری)
const List<GolhaTrack> _golhaRangarangBatch8Tracks = [
  GolhaTrack(
    id: 'gr_batch8_291',
    title: 'گل‌های رنگارنگ ۲۹۱ — شور (مرضیه، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_291.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_293',
    title: 'گل‌های رنگارنگ ۲۹۳ — ماهور (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_293.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_293b',
    title: 'گل‌های رنگارنگ ۲۹۳ب — ماهور (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_293B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_296',
    title: 'گل‌های رنگارنگ ۲۹۶ — شور (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_296.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_297',
    title: 'گل‌های رنگارنگ ۲۹۷ — چهارگاه (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_297.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_298',
    title: 'گل‌های رنگارنگ ۲۹۸ — سه‌گاه (پروین، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_298.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_299',
    title: 'گل‌های رنگارنگ ۲۹۹ — ماهور (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_299.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_300',
    title: 'گل‌های رنگارنگ ۳۰۰ — دشتی (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',    url: '$_golhaProgramBase/GR_300.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_302',
    title: 'گل‌های رنگارنگ ۳۰۲ — ماهور (الهه، عبدالوهاب شهیدی)',    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_302.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_303',
    title: 'گل‌های رنگارنگ ۳۰۳ — همایون (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_303.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_305',
    title: 'گل‌های رنگارنگ ۳۰۵ — افشاری (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_305.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_310',
    title: 'گل‌های رنگارنگ ۳۱۰ — سه‌گاه (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_310.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_311',
    title: 'گل‌های رنگارنگ ۳۱۱ — شور (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_311.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_312',
    title: 'گل‌های رنگارنگ ۳۱۲ — افشاری (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_312.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_314',
    title: 'گل‌های رنگارنگ ۳۱۴ — سه‌گاه (پروین، محمودی خوانساری)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_314.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_316',
    title: 'گل‌های رنگارنگ ۳۱۶ — ابوعطا (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_316.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_318',
    title: 'گل‌های رنگارنگ ۳۱۸ — بیات ترک (پروین، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_318.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (سری نهم — ۲۱ قطعه یکتا، بدون GR_327C و GR_328 تکراری)
const List<GolhaTrack> _golhaRangarangBatch9Tracks = [
  GolhaTrack(
    id: 'gr_batch9_319',
    title: 'گل‌های رنگارنگ ۳۱۹ — دشتی (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_319.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_319b',
    title: 'گل‌های رنگارنگ ۳۱۹ب — دشتی (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_319B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_321',
    title: 'گل‌های رنگارنگ ۳۲۱ — ابوعطا (سیما بینا، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_321.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_323',
    title: 'گل‌های رنگارنگ ۳۲۳ — ماهور (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_323.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_325',
    title: 'گل‌های رنگارنگ ۳۲۵ — ماهور (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_325.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_326',
    title: 'گل‌های رنگارنگ ۳۲۶ — ماهور (پوران، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_326.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_327',
    title: 'گل‌های رنگارنگ ۳۲۷ — همایون (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_327.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_327b',
    title: 'گل‌های رنگارنگ ۳۲۷ب — همایون (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_327B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_330',
    title: 'گل‌های رنگارنگ ۳۳۰ — افشاری (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_330.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_333',
    title: 'گل‌های رنگارنگ ۳۳۳ — بیات اصفهان (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_333.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_334',
    title: 'گل‌های رنگارنگ ۳۳۴ — بیات اصفهان (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_334.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_337',
    title: 'گل‌های رنگارنگ ۳۳۷ — سه‌گاه (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_337.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_338',
    title: 'گل‌های رنگارنگ ۳۳۸ — ماهور (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_338.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_338b',
    title: 'گل‌های رنگارنگ ۳۳۸ب — ماهور (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_338B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_342',
    title: 'گل‌های رنگارنگ ۳۴۲ — شور (سیما بینا، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_342.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_345',
    title: 'گل‌های رنگارنگ ۳۴۵ — دشتی (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_345.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_345b',
    title: 'گل‌های رنگارنگ ۳۴۵ب — دشتی (الهه، عبدالوهاب شهیدی، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_345B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_346',
    title: 'گل‌های رنگارنگ ۳۴۶ — بیات زند (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات زند',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_346.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_348',
    title: 'گل‌های رنگارنگ ۳۴۸ — چهارگاه (پروین، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_348.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_348b',
    title: 'گل‌های رنگارنگ ۳۴۸ب — چهارگاه (پروین، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_348B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch9_350',
    title: 'گل‌های رنگارنگ ۳۵۰ — ماهور (پوران، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_350.mp3',
  ),
];

// برنامه‌های گل‌های رنگارنگ (سری دهم — ۳۲ قطعه یکتا، بدون GR_392 و GR_413/415/416/417 تکراری)
const List<GolhaTrack> _golhaRangarangBatch10Tracks = [
  GolhaTrack(
    id: 'gr_batch10_351',
    title: 'گل‌های رنگارنگ ۳۵۱ — نوا (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • نوا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_351.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_354',
    title: 'گل‌های رنگارنگ ۳۵۴ — دشتی (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_354.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_355',
    title: 'گل‌های رنگارنگ ۳۵۵ — افشاری (مرضیه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_355.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_358',
    title: 'گل‌های رنگارنگ ۳۵۸ — بیات اصفهان (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_358.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_359',
    title: 'گل‌های رنگارنگ ۳۵۹ — ماهور (پوران، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_359.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_363',
    title: 'گل‌های رنگارنگ ۳۶۳ — بیات ترک (پوران، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات ترک',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_363.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_370',
    title: 'گل‌های رنگارنگ ۳۷۰ — ماهور (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_370.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_370b',
    title: 'گل‌های رنگارنگ ۳۷۰ب — ماهور (پوران، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_370B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_371',
    title: 'گل‌های رنگارنگ ۳۷۱ — ابوعطا (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_371.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_373',
    title: 'گل‌های رنگارنگ ۳۷۳ — ابوعطا (پروین، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پروین', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_373.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_375',
    title: 'گل‌های رنگارنگ ۳۷۵ — همایون (عهدیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_375.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_378',
    title: 'گل‌های رنگارنگ ۳۷۸ — ماهور (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_378.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_379',
    title: 'گل‌های رنگارنگ ۳۷۹ — سه‌گاه (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_379.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_380',
    title: 'گل‌های رنگارنگ ۳۸۰ — دشتی (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_380.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_381',
    title: 'گل‌های رنگارنگ ۳۸۱ — افشاری (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_381.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_381b',
    title: 'گل‌های رنگارنگ ۳۸۱ب — افشاری (الهه، حسین قوامی، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_381B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_383',
    title: 'گل‌های رنگارنگ ۳۸۳ — دشتی (پوران، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_383.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_384',
    title: 'گل‌های رنگارنگ ۳۸۴ — سه‌گاه (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_384.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_384b',
    title: 'گل‌های رنگارنگ ۳۸۴ب — سه‌گاه (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_384B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_385',
    title: 'گل‌های رنگارنگ ۳۸۵ — دشتی (پوران، عبدالوهاب شهیدی، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['پوران', 'عبدالوهاب شهیدی', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_385.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_387',
    title: 'گل‌های رنگارنگ ۳۸۷ — ماهور (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_387.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_387b',
    title: 'گل‌های رنگارنگ ۳۸۷ب — ماهور (الهه، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_387B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_392b',
    title: 'گل‌های رنگارنگ ۳۹۲ب — سه‌گاه (ناهید دایی‌جواد)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_392B.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_395',
    title: 'گل‌های رنگارنگ ۳۹۵ — ابوعطا (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_395.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_398',
    title: 'گل‌های رنگارنگ ۳۹۸ — ماهور (سیما بینا، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_398.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_401',
    title: 'گل‌های رنگارنگ ۴۰۱ — سه‌گاه (شهین‌دخت شبیری، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['شهین‌دخت شبیری', 'حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_401.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_403',
    title: 'گل‌های رنگارنگ ۴۰۳ — افشاری (ناهید دایی‌جواد، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_403.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_407',
    title: 'گل‌های رنگارنگ ۴۰۷ — ابوعطا، دشتی (عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ابوعطا، دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_407.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_408',
    title: 'گل‌های رنگارنگ ۴۰۸ — دشتی (ناهید دایی‌جواد، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ناهید دایی‌جواد', 'عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_408.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_418',
    title: 'گل‌های رنگارنگ ۴۱۸ — بیات اصفهان (عهدیه، اکبر گلپایگانی)',
    modeOrAvaz: 'گل‌های رنگارنگ • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عهدیه', 'اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_418.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_419',
    title: 'گل‌های رنگارنگ ۴۱۹ — دشتی (مرضیه)',
    modeOrAvaz: 'گل‌های رنگارنگ • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_419.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch10_420',
    title: 'گل‌های رنگارنگ ۴۲۰ — چهارگاه (مهستی، ایرج)',
    modeOrAvaz: 'گل‌های رنگارنگ • چهارگاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مهستی', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_420.mp3',
  ),
];

// مجموعه «پنجاه سال موسیقی ایرانی ۳» (50sal — ۱۳ قطعه مطابق تصویر جلد و فهرست)
const List<GolhaTrack> _fiftyYears3Tracks = [
  GolhaTrack(
    id: 'fifty_years_3_01',
    title: 'مرضیه — خدا کنه که خوابم نبره (۰۴:۴۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track1.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_02',
    title: 'حمیرا — به دنبال دل (۰۵:۲۰)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track10.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_03',
    title: 'مهستی — آن که دلم را (۰۳:۱۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['مهستی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track11.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_04',
    title: 'هایده — رفتم (۰۳:۰۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track12.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_05',
    title: 'پوران — کیه کیه در می‌زنه (۰۳:۰۰)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['پوران'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track13.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_06',
    title: 'الهه — کعبه دل‌ها (۰۷:۲۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track2.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_07',
    title: 'پروین — غوغای ستارگان (۰۸:۴۳)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',    singers: ['پروین'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track3.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_08',    title: 'یاسمین — هر که دیدم یاری داره (۰۵:۵۶)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['یاسمین'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track4.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_09',
    title: 'فرح — انتظار (۰۳:۵۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['فرح'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track5.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_10',
    title: 'دلکش — مهمانت کنم (۰۷:۲۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['دلکش'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track6.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_11',
    title: 'شمس — نرگس شیراز (۰۶:۲۶)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['شمس'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track7.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_12',
    title: 'ملوک ضرابی — رعنا (۰۶:۴۸)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['ملوک ضرابی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track8.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_13',
    title: 'روح‌بخش — دم کاراز بودم (۰۷:۰۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۳ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['روح‌بخش'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track9.mp3',
  ),
];

// مجموعه «پنجاه سال موسیقی ایرانی ۴» (50sal4 — ۱۲ قطعه مطابق تصویر جلد)
const List<GolhaTrack> _fiftyYears4Tracks = [
  GolhaTrack(
    id: 'fifty_years_4_01',
    title: 'امین‌الله رشیدی — سپیده (۰۴:۱۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['امین‌الله رشیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_02',
    title: 'عبدالوهاب شهیدی — از تو بگذشتم (۰۸:۴۰)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_03',
    title: 'سیاوش شجریان — سایه‌لرزان (۰۶:۰۶)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['سیاوش شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_04',
    title: 'اکبر گلپایگانی — هوس میکده (۰۵:۰۴)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_05',
    title: 'محمودی خوانساری — دعای دل (۰۶:۴۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track05.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_06',
    title: 'حسین قوامی — جوانی (۰۷:۲۷)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track06.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_07',
    title: 'غلامحسین بنان — هستی (۰۷:۲۳)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['غلامحسین بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track07.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_08',
    title: 'عبدالعلی وزیری — بی‌خبر (۰۶:۵۷)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['عبدالعلی وزیری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track08.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_09',
    title: 'داریوش رفیعی — شب انتظار (۰۳:۵۰)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['داریوش رفیعی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track09.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_10',
    title: 'جواد بدیع‌زاده — گل پونه (۰۳:۴۰)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['جواد بدیع‌زاده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track10.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_11',
    title: 'تاج اصفهانی — رنگ‌های طبیعت (۰۶:۱۸)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['تاج اصفهانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track11.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_4_12',
    title: 'اقبال آذر — چه شورها (۰۳:۵۰)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۴ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۴',
    singers: ['اقبال آذر'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears4ArchiveBase/Track12.mp3',
  ),
];

// مجموعه «پنجاه سال موسیقی ایرانی ۱۰» (50sal.music10_201309 — ۱۹ قطعه مطابق تصویر جلد)
const List<GolhaTrack> _fiftyYears10Tracks = [
  GolhaTrack(
    id: 'fifty_years_10_01',
    title: 'جمال وفایی — تیروم تیروم (۰۵:۳۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['جمال وفایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_02',
    title: 'عهدیه — خاطرخواه (۰۳:۳۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_03',
    title: 'نعمت‌الله آغاسی — مرو با دیگری (۰۳:۴۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['نعمت‌الله آغاسی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_04',
    title: 'سوسن — نمیشه (۰۴:۱۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['سوسن'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_05',
    title: 'علی نظری — نازی (۰۴:۱۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['علی نظری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track05.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_06',
    title: 'روح‌پرور — تنگه دلت (۰۴:۵۸)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['روح‌پرور'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track06.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_07',
    title: 'داوود مقامی — وای عمرم سر اومد (۰۶:۴۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['داوود مقامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track07.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_08',
    title: 'ایرج مهدیان — آسمون کبود (۰۴:۴۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['ایرج مهدیان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track08.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_09',
    title: 'گیتی — گل مریم (۰۴:۳۴)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['گیتی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track09.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_10',
    title: 'امیر رسایی — دستمال دستت (۰۳:۵۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['امیر رسایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track10.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_11',
    title: 'پوران — اشکم دونه دونه (۰۵:۱۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['پوران'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track11.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_12',
    title: 'منوچهر سخایی — کلاغا (۰۳:۳۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['منوچهر سخایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track12.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_13',
    title: 'فیروزه — شاخه سنبل (۰۳:۴۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['فیروزه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track13.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_14',
    title: 'حسن شجاعی — میخانه (۰۳:۱۴)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['حسن شجاعی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track14.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_15',
    title: 'ایرج — الف - ب (۰۲:۵۶)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track15.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_16',
    title: 'الهه — پاشنه طلا (۰۴:۲۴)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track16.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_17',
    title: 'تاجیک — نخلستان (۰۴:۰۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['تاجیک'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track17.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_18',
    title: 'قاسم جبلی — مریم (۰۴:۱۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['قاسم جبلی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track18.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_19',
    title: 'حسین همدانیان — باباکرم (۰۳:۱۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['حسین همدانیان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track19.mp3',
  ),
];

// مجموعه «پنجاه سال موسیقی ایرانی ۵» (50sal5 — ۱۳ قطعه مطابق تصویر جلد)
const List<GolhaTrack> _fiftyYears5Tracks = [
  GolhaTrack(
    id: 'fifty_years_5_01',
    title: 'دلکش — بازگشته (۰۶:۰۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['دلکش'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_02',
    title: 'مرضیه — مینای شکسته (۰۷:۱۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_03',
    title: 'الهه — زمانۀ ما (۰۷:۴۷)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_04',
    title: 'پروین — پیک سحری (۰۶:۳۴)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['پروین'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_05',
    title: 'پوران — دستی نگیرد دست من (۰۶:۰۰)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['پوران'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track05.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_06',
    title: 'رؤیا — دل بی‌گناه (۰۶:۴۴)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['رؤیا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track06.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_07',
    title: 'ناهید — غروب کوهستان (۰۳:۰۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['ناهید'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track07.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_08',
    title: 'فرح — سوز ساز (۰۶:۱۸)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['فرح'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track08.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_09',
    title: 'شمس — می‌ و مینا (۰۴:۳۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['شمس'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track09.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_10',
    title: 'روانبخش — گله از تو (۰۴:۳۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['روانبخش'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track10.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_11',
    title: 'ملوک ضرابی — بیدل (۰۶:۴۳)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['ملوک ضرابی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track11.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_12',
    title: 'روح‌انگیز — چه شود گر فلکی (۰۳:۵۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['روح‌انگیز'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track12.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_5_13',
    title: 'قمرالملوک وزیری — نرگس مست (۰۳:۳۵)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۵ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۵',
    singers: ['قمرالملوک وزیری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears5ArchiveBase/Track13.mp3',
  ),
];

// مجموعه «پنجاه سال موسیقی ایرانی ۹» (50salmusic9 — ۱۲ قطعه مطابق تصویر جلد)
const List<GolhaTrack> _fiftyYears9Tracks = [
  GolhaTrack(
    id: 'fifty_years_9_01',
    title: 'الهه — فریب (۰۳:۳۶)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track00.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_02',
    title: 'دلکش — عاشقم من (۰۵:۲۴)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['دلکش'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_03',
    title: 'سیمین غانم — از تو تنها شدم (۰۶:۰۸)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['سیمین غانم'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_04',
    title: 'پری زنگنه — پاییز (۰۳:۵۴)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['پری زنگنه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_05',
    title: 'گوگوش — دل تنگم بناله (۰۶:۰۷)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['گوگوش'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_06',
    title: 'هایده — تنها با گل‌ها (۰۵:۰۷)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track05.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_07',
    title: 'عهدیه — عاشق شدم من (۰۵:۳۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track06.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_08',
    title: 'پوران — زندگی (۰۵:۵۶)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['پوران'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track07.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_09',
    title: 'سیما بینا — پرستوی ناز من (۰۴:۵۶)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track09.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_10',
    title: 'گیتی — داره می‌سوزه تنم (۰۶:۱۳)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['گیتی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track10.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_11',
    title: 'رامش — می‌تونی مشت منو وا بکنی (۰۴:۴۵)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['رامش'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track11.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_9_12',
    title: 'یلی — عروسک شکسته (۰۶:۱۸)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۹ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۹',
    singers: ['یلی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears9ArchiveBase/Track12.mp3',
  ),
];

const List<GolhaTrack> _autoOnlineTraditionalTracks = [
  GolhaTrack(
    id: 'radio_golha_01',
    title: 'گل‌های رنگارنگ ۴۷۰ — هایده و تجویدی',
    modeOrAvaz: 'برنامه گل‌ها • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده', 'تجویدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/golh.hayede/470%20GOLHAYE%20RANGARANG%20HAYDEH%20TAJVIDI.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_02',
    title: 'گل‌های رنگارنگ ۴۹۵ — هایده و تجویدی',
    modeOrAvaz: 'برنامه گل‌ها • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده', 'تجویدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/golh.hayede/495-GOLHAYE%20RANGARANG-HAYDEH%20-%20TAJVIDI.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_03',
    title: 'گل‌های رنگارنگ ۵۰۶ — قوامی و هایده',
    modeOrAvaz: 'برنامه گل‌ها • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی', 'هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://music.golhaprogram.com/GR_506.mp3',
  ),
  ..._golhaRangarangAzarTracks,
  ..._golhaRangarangBatch2Tracks,
  ..._golhaRangarangBatch3Tracks,
  ..._golhaRangarangBatch4Tracks,
  ..._golhaRangarangBatch5Tracks,
  ..._golhaRangarangBatch6Tracks,
  ..._golhaRangarangBatch7Tracks,
  ..._golhaRangarangBatch8Tracks,
  ..._golhaRangarangBatch9Tracks,
  ..._golhaRangarangBatch10Tracks,
  ..._golhaRangarang421To510Tracks,
  ..._golhaRangarang510bTo550Tracks,
  ..._golhaRangarang551To581Tracks,
  GolhaTrack(
    id: 'radio_golha_04',
    title: 'گل‌های تازه — بیات ترک (شجریان)',
    modeOrAvaz: 'برنامه گل‌ها • بیات ترک',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمدرضا شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/GolhayeTaze/GT%20001.mp3',
  ),
  GolhaTrack(    id: 'radio_golha_05',
    title: 'گل‌های تازه — همایون (شجریان)',
    modeOrAvaz: 'برنامه گل‌ها • همایون',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['محمدرضا شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',    url: 'https://archive.org/download/GolhayeTaze/GT%20005.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_06',
    title: 'برگ سبز — شور (بنان)',
    modeOrAvaz: 'برنامه گل‌ها • شور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['غلامحسین بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/BargeSabz/BS%20001.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_07',
    title: 'برگ سبز — سه‌گاه (قوامی)',
    modeOrAvaz: 'برنامه گل‌ها • سه‌گاه',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/BargeSabz/BS%20010.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_08',
    title: 'گل‌های صحرایی — دشتی (سیما بینا)',
    modeOrAvaz: 'برنامه گل‌ها • دشتی',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/GolhayeSahrayi/GS%20001.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_09',
    title: 'یک شاخه گل — افشاری (شهیدی)',
    modeOrAvaz: 'برنامه گل‌ها • افشاری',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/YekShakheGol/YSG%20001.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_10',
    title: 'گل‌های جاویدان — ماهور (گلپا)',
    modeOrAvaz: 'برنامه گل‌ها • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['اکبر گلپایگانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/GolhayeJavidan/GJ%20001.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_11',
    title: 'گل‌های رنگارنگ — ابوعطا (الهه)',
    modeOrAvaz: 'برنامه گل‌ها • ابوعطا',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/GolhayeRangarang/GR%20400.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_12',
    title: 'گل‌های رنگارنگ — بیات اصفهان (مرضیه)',
    modeOrAvaz: 'برنامه گل‌ها • بیات اصفهان',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/GolhayeRangarang/GR%20320.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_01',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۰۱',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_02',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۰۲',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_03',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۰۳',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_04',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۰۴',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_05',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۰۵',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track05.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_06',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۰۶',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track06.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_07',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۰۷',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track07.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_08',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۰۸',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track08.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_09',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۰۹',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track09.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_10',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۱۰',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track10.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_11',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۱۱',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track11.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty_12',
    title: 'پنجاه سال موسیقی ۶ — قطعه ۱۲',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۶ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track12.mp3',
  ),
  ..._fiftyYears3Tracks,
  ..._fiftyYears4Tracks,
  ..._fiftyYears5Tracks,
  ..._fiftyYears9Tracks,
  ..._fiftyYears10Tracks,
  GolhaTrack(
    id: 'radio_parisa_01',
    title: 'پریسا — آواز و تصنیف سنتی ۰۱',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/01.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_02',
    title: 'پریسا — آواز و تصنیف سنتی ۰۲',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/02.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_03',
    title: 'پریسا — آواز و تصنیف سنتی ۰۳',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/03.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_04',
    title: 'پریسا — آواز و تصنیف سنتی ۰۴',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/04.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_05',
    title: 'پریسا — آواز و تصنیف سنتی ۰۵',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/05.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_06',
    title: 'پریسا — آواز و تصنیف سنتی ۰۶',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/06.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_07',
    title: 'پریسا — آواز و تصنیف سنتی ۰۷',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/07.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_08',
    title: 'پریسا — آواز و تصنیف سنتی ۰۸',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/08.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_09',
    title: 'پریسا — آواز و تصنیف سنتی ۰۹',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/09.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_10',
    title: 'پریسا — آواز و تصنیف سنتی ۱۰',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/10.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_11',
    title: 'پریسا — آواز و تصنیف سنتی ۱۱',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/11.mp3',
  ),
  GolhaTrack(
    id: 'radio_parisa_12',
    title: 'پریسا — آواز و تصنیف سنتی ۱۲',
    modeOrAvaz: 'آرشیو پریسا • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/12.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_01',
    title: 'موسیقی فارس رادیو ایران — قطعه ۰۱',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/01.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_02',
    title: 'موسیقی فارس رادیو ایران — قطعه ۰۲',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/02.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_03',
    title: 'موسیقی فارس رادیو ایران — قطعه ۰۳',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/03.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_04',
    title: 'موسیقی فارس رادیو ایران — قطعه ۰۴',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/04.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_05',
    title: 'موسیقی فارس رادیو ایران — قطعه ۰۵',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/05.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_06',
    title: 'موسیقی فارس رادیو ایران — قطعه ۰۶',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/06.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_07',
    title: 'موسیقی فارس رادیو ایران — قطعه ۰۷',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/07.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_08',
    title: 'موسیقی فارس رادیو ایران — قطعه ۰۸',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/08.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_09',
    title: 'موسیقی فارس رادیو ایران — قطعه ۰۹',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/09.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_10',
    title: 'موسیقی فارس رادیو ایران — قطعه ۱۰',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/10.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_11',
    title: 'موسیقی فارس رادیو ایران — قطعه ۱۱',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/11.mp3',
  ),
  GolhaTrack(
    id: 'radio_fars_37_12',
    title: 'موسیقی فارس رادیو ایران — قطعه ۱۲',
    modeOrAvaz: '۳۷ سال رادیو ایران • موسیقی فارس',
    categoryTag: 'فارس',
    albumName: '۳۷ سال رادیو ایران (فارس)',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/12.mp3',
  ),
  GolhaTrack(
    id: 'radio_marzieh_01',
    title: 'مرضیه — آواز و تصنیف سنتی ۰۱',
    modeOrAvaz: 'آرشیو مرضیه • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/01.mp3',
  ),
  GolhaTrack(
    id: 'radio_marzieh_02',
    title: 'مرضیه — آواز و تصنیف سنتی ۰۲',
    modeOrAvaz: 'آرشیو مرضیه • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/02.mp3',
  ),
  GolhaTrack(
    id: 'radio_marzieh_03',
    title: 'مرضیه — آواز و تصنیف سنتی ۰۳',
    modeOrAvaz: 'آرشیو مرضیه • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/03.mp3',
  ),
  GolhaTrack(
    id: 'radio_marzieh_04',
    title: 'مرضیه — آواز و تصنیف سنتی ۰۴',
    modeOrAvaz: 'آرشیو مرضیه • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/04.mp3',
  ),
  GolhaTrack(
    id: 'radio_marzieh_05',
    title: 'مرضیه — آواز و تصنیف سنتی ۰۵',
    modeOrAvaz: 'آرشیو مرضیه • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/05.mp3',
  ),
  GolhaTrack(
    id: 'radio_marzieh_06',
    title: 'مرضیه — آواز و تصنیف سنتی ۰۶',
    modeOrAvaz: 'آرشیو مرضیه • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/06.mp3',
  ),
  GolhaTrack(
    id: 'radio_marzieh_07',
    title: 'مرضیه — آواز و تصنیف سنتی ۰۷',
    modeOrAvaz: 'آرشیو مرضیه • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/07.mp3',
  ),
  GolhaTrack(
    id: 'radio_marzieh_08',
    title: 'مرضیه — آواز و تصنیف سنتی ۰۸',
    modeOrAvaz: 'آرشیو مرضیه • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/08.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty7_01',
    title: 'پنجاه سال موسیقی ۷ — قطعه ۰۱',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty7_02',
    title: 'پنجاه سال موسیقی ۷ — قطعه ۰۲',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty7_03',
    title: 'پنجاه سال موسیقی ۷ — قطعه ۰۳',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty7_04',
    title: 'پنجاه سال موسیقی ۷ — قطعه ۰۴',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty7_05',
    title: 'پنجاه سال موسیقی ۷ — قطعه ۰۵',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track05.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty7_06',
    title: 'پنجاه سال موسیقی ۷ — قطعه ۰۶',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track06.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty8_01',
    title: 'پنجاه سال موسیقی ۸ — قطعه ۰۱',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty8_02',
    title: 'پنجاه سال موسیقی ۸ — قطعه ۰۲',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty8_03',
    title: 'پنجاه سال موسیقی ۸ — قطعه ۰۳',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty8_04',
    title: 'پنجاه سال موسیقی ۸ — قطعه ۰۴',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty1_01',
    title: 'پنجاه سال موسیقی ۱ — قطعه ۰۱',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears1ArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty1_02',
    title: 'پنجاه سال موسیقی ۱ — قطعه ۰۲',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears1ArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty1_03',
    title: 'پنجاه سال موسیقی ۱ — قطعه ۰۳',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears1ArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'radio_fifty1_04',
    title: 'پنجاه سال موسیقی ۱ — قطعه ۰۴',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱',
    singers: ['آرشیو رادیو'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears1ArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'radio_hayedeh_satar_01',
    title: 'هایده و ستار — آواز و تصنیف ۰۱',
    modeOrAvaz: 'آرشیو هایده و ستار • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو هایده و ستار',
    singers: ['هایده', 'ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/01.mp3',
  ),
  GolhaTrack(
    id: 'radio_hayedeh_satar_02',
    title: 'هایده و ستار — آواز و تصنیف ۰۲',
    modeOrAvaz: 'آرشیو هایده و ستار • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو هایده و ستار',
    singers: ['هایده', 'ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/02.mp3',
  ),
  GolhaTrack(
    id: 'radio_hayedeh_satar_03',
    title: 'هایده و ستار — آواز و تصنیف ۰۳',
    modeOrAvaz: 'آرشیو هایده و ستار • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو هایده و ستار',
    singers: ['هایده', 'ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/03.mp3',
  ),
  GolhaTrack(
    id: 'radio_hayedeh_satar_04',
    title: 'هایده و ستار — آواز و تصنیف ۰۴',
    modeOrAvaz: 'آرشیو هایده و ستار • آواز',
    categoryTag: 'آواز',
    albumName: 'آرشیو هایده و ستار',    singers: ['هایده', 'ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/04.mp3',
  ),
];

final List<GolhaTrack> _uniqueAutoOnlineTraditionalTracks =
    _dedupeTracksByUrl(_autoOnlineTraditionalTracks);
typedef LocalPathResolver = String? Function(GolhaTrack track);

class GolhaAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  final AudioPlayer _player = AudioPlayer();
  final List<GolhaTrack> _tracks = List<GolhaTrack>.from(_uniqueAutoOnlineTraditionalTracks);
  LocalPathResolver? localPathResolver;

  int _currentIndex = 0;
  bool _isTransitioning = false;
  bool _completionHandled = false;
  bool _shuffleEnabled = false;
  bool _repeatOne = false;
  bool _repeatAll = false;
  StreamSubscription<PlayerState>? _playerStateSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<Duration>? _positionSub;

  GolhaAudioHandler() {
    queue.add(_tracks.map(_trackToMediaItem).toList());
    _playerStateSub = _player.playerStateStream.listen((state) {
      _broadcastState(state);
      if (state.processingState != ProcessingState.completed) {
        _completionHandled = false;
        return;
      }
      if (!_repeatOne && !_isTransitioning && !_completionHandled) {
        _completionHandled = true;
        if (!_repeatAll && _currentIndex >= _tracks.length - 1) {
          unawaited(_player.pause());
          unawaited(_player.seek(Duration.zero));
        } else {
          unawaited(skipToNext());
        }
      }
    });
    _durationSub = _player.durationStream.listen((duration) {
      if (duration != null && _currentIndex >= 0 && _currentIndex < _tracks.length) {
        final currentItem = mediaItem.value ?? _trackToMediaItem(_tracks[_currentIndex]);
        mediaItem.add(currentItem.copyWith(duration: duration));
      }
    });
    _positionSub = _player.positionStream.listen((_) {
      _broadcastState(_player.playerState);
    });
  }

  MediaItem _trackToMediaItem(GolhaTrack track) {
    return MediaItem(
      id: track.id,
      title: track.title,
      artist: track.singers.isNotEmpty ? track.singers.join('، ') : track.albumName,
      album: track.albumName,
      extras: {'url': track.url},
    );
  }

  void _broadcastState(PlayerState state) {
    final playing = state.playing;
    final processingState = switch (state.processingState) {
      ProcessingState.idle => AudioProcessingState.idle,
      ProcessingState.loading => AudioProcessingState.loading,
      ProcessingState.buffering => AudioProcessingState.buffering,
      ProcessingState.ready => AudioProcessingState.ready,
      ProcessingState.completed => AudioProcessingState.completed,
    };

    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: processingState,
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: _currentIndex,
      ),
    );
  }

  void _publishQueue() {
    queue.add(_tracks.map(_trackToMediaItem).toList());
  }

  static const String _queueIdsPreferenceKey = 'playback_queue_track_ids_v1';
  static const String _queueIndexPreferenceKey = 'playback_queue_current_index_v1';

  Future<void> restorePersistedQueue() async {
    final prefs = await SharedPreferences.getInstance();
    final savedIds = prefs.getStringList(_queueIdsPreferenceKey);
    if (savedIds == null || savedIds.isEmpty) return;

    final availableById = {for (final track in _tracks) track.id: track};
    final restored = <GolhaTrack>[];
    final seen = <String>{};
    for (final id in savedIds) {
      final track = availableById[id];
      if (track != null && seen.add(id)) restored.add(track);
    }
    if (restored.isEmpty) return;

    _tracks
      ..clear()
      ..addAll(restored);
    final savedIndex = prefs.getInt(_queueIndexPreferenceKey) ?? 0;
    _currentIndex = savedIndex.clamp(0, _tracks.length - 1);
    _publishQueue();
    mediaItem.add(_trackToMediaItem(_tracks[_currentIndex]));
  }

  Future<void> _persistQueue() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _queueIdsPreferenceKey,
      _tracks.map((track) => track.id).toList(growable: false),
    );
    await prefs.setInt(_queueIndexPreferenceKey, _currentIndex);
  }

  Future<void> addTrackToQueue(GolhaTrack track) async {
    if (_tracks.any((item) => item.id == track.id)) {
      _showMessage('این قطعه از قبل در صف پخش است');
      return;
    }
    _tracks.add(track);
    _publishQueue();
    await _persistQueue();
    _showMessage('قطعه به انتهای صف پخش اضافه شد');
  }

  Future<void> playTrack(GolhaTrack track, {String? localPath}) async {
    var index = _tracks.indexWhere((item) => item.id == track.id);
    if (index < 0) {
      _tracks.add(track);
      _publishQueue();
      await _persistQueue();
      index = _tracks.length - 1;
    }
    await playTrackAtIndex(index, localPath: localPath);
  }

  Future<void> removeQueueItemAtIndex(int index) async {
    if (index < 0 || index >= _tracks.length) return;
    if (index == _currentIndex) {
      _showMessage('ابتدا قطعه دیگری را پخش کنید، سپس این مورد را حذف کنید');
      return;
    }
    _tracks.removeAt(index);
    if (index < _currentIndex) _currentIndex--;
    _publishQueue();
    await _persistQueue();
    _broadcastState(_player.playerState);
  }

  Future<void> moveQueueItem(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _tracks.length) return;
    if (newIndex > oldIndex) newIndex--;
    if (newIndex < 0 || newIndex >= _tracks.length || newIndex == oldIndex) return;
    final moved = _tracks.removeAt(oldIndex);
    _tracks.insert(newIndex, moved);
    if (_currentIndex == oldIndex) {
      _currentIndex = newIndex;
    } else if (oldIndex < _currentIndex && newIndex >= _currentIndex) {
      _currentIndex--;
    } else if (oldIndex > _currentIndex && newIndex <= _currentIndex) {
      _currentIndex++;
    }
    _publishQueue();
    await _persistQueue();
    _broadcastState(_player.playerState);
  }

  Future<void> _setTrackSourceWithFallback(
    GolhaTrack track, {
    String? localPath,
  }) async {
    final resolvedLocalPath = localPath ?? localPathResolver?.call(track);
    if (resolvedLocalPath != null) {
      try {
        final localUri = Uri.tryParse(resolvedLocalPath);
        if (localUri != null && localUri.scheme == 'content') {
          await _player.setAudioSource(AudioSource.uri(localUri));
          return;
        }
        if (File(resolvedLocalPath).existsSync()) {
          await _player.setAudioSource(AudioSource.file(resolvedLocalPath));
          return;
        }
      } catch (_) {
        // A damaged or unavailable offline copy must not block online playback.
        await _player.stop();
      }
    }

    final uri = Uri.tryParse(track.url);
    if (uri == null || !uri.hasScheme || (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const FormatException('Invalid audio URL');
    }

    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        if (attempt > 0) {
          await _player.stop();
          await Future<void>.delayed(const Duration(milliseconds: 700));
        }
        await _player.setAudioSource(AudioSource.uri(uri));
        return;
      } catch (error) {
        lastError = error;
      }
    }
    throw lastError ?? StateError('Unable to load audio source');
  }

  Future<void> playTrackAtIndex(int index, {String? localPath}) async {
    if (index < 0 || index >= _tracks.length) return;
    _isTransitioning = true;
    _completionHandled = false;
    try {
      _currentIndex = index;
      final track = _tracks[index];
      mediaItem.add(_trackToMediaItem(track));
      await _persistQueue();

      await _setTrackSourceWithFallback(track, localPath: localPath);
      await _player.play();
    } catch (e) {
      _showMessage('پخش این قطعه ممکن نشد؛ اتصال اینترنت یا فایل دانلودشده را بررسی کنید.');
    } finally {
      _isTransitioning = false;
      _broadcastState(_player.playerState);
    }
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() async {
    await _player.stop();
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> skipToNext() async {
    if (_tracks.isEmpty) return;
    if (_tracks.length == 1) return;
    var next = (_currentIndex + 1) % _tracks.length;
    if (_shuffleEnabled && _tracks.length > 1) {
      next = Random().nextInt(_tracks.length - 1);
      if (next >= _currentIndex) next++;
    }
    await playTrackAtIndex(next);
  }

  @override
  Future<void> skipToPrevious() async {
    if (_tracks.isEmpty) return;
    final prev = (_currentIndex - 1 + _tracks.length) % _tracks.length;
    await playTrackAtIndex(prev);
  }

  Future<void> setShuffleEnabled(bool enabled) async {
    _shuffleEnabled = enabled;
  }

  Future<void> setRepeatOne(bool enabled) async {
    _repeatOne = enabled;
    await _player.setLoopMode(enabled ? LoopMode.one : LoopMode.off);
  }

  Future<void> setRepeatAll(bool enabled) async {
    _repeatAll = enabled;
  }

  Future<void> setPlaybackSpeed(double speed) => _player.setSpeed(speed);

  Future<void> disposeHandler() async {
    await _playerStateSub?.cancel();
    await _durationSub?.cancel();
    await _positionSub?.cancel();
    await _player.dispose();
  }
}

class GolhaApp extends StatefulWidget {
  const GolhaApp({super.key});

  @override
  State<GolhaApp> createState() => _GolhaAppState();
}

class _GolhaAppState extends State<GolhaApp> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String _selectedAlbum = 'همه برنامه‌ها';
  final Map<String, String> _downloadedPaths = {};
  final Set<String> _downloadingIds = {};
  final Map<String, double> _downloadProgress = {};
  final Set<String> _favoriteIds = {};
  GolhaVisualizerTheme _visualizerTheme = GolhaVisualizerTheme.traditionalGold;
  int _currentIndex = 0;
  Timer? _sleepTimer;
  double _playbackSpeed = 1.0;
  bool _shuffleEnabled = false;
  bool _repeatOne = false;
  bool _repeatAll = false;

  void _startSleepTimer(int minutes) {
    _sleepTimer?.cancel();
    if (minutes <= 0) {
      _sleepTimer = null;
      _showMessage('تایمر خواب لغو شد');
      if (mounted) setState(() {});
      return;
    }
    _sleepTimer = Timer(Duration(minutes: minutes), () {
      unawaited(_audioHandler.pause());
      if (!mounted) return;
      setState(() => _sleepTimer = null);
      _showMessage('تایمر خواب: پخش متوقف شد');
    });
    if (mounted) setState(() {});
    _showMessage('پخش پس از $minutes دقیقه متوقف می‌شود');
  }

  void _showSettingsOptions() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF14251D),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('تنظیمات و ابزارهای پخش',
                style: TextStyle(color: Color(0xFFF2D58E), fontWeight: FontWeight.bold)),
              subtitle: Text('یکی از عملکردها را انتخاب کنید',
                style: TextStyle(color: Color(0xFFB7C7BC))),
            ),
            ListTile(
              leading: const Icon(Icons.queue_music_rounded, color: Color(0xFFE7CB8C)),
              title: const Text('صف پخش', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(sheetContext);
                Future<void>.delayed(Duration.zero, () {
                  if (mounted) _showPlaybackQueue();
                });
              },
            ),
            ListTile(
              leading: const Icon(Icons.bedtime_outlined, color: Color(0xFFE7CB8C)),
              title: const Text('انتخاب زمان تایمر خواب', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(sheetContext);
                Future<void>.delayed(Duration.zero, () {
                  if (mounted) _showSleepTimerOptions();
                });
              },
            ),
            ListTile(
              leading: const Icon(Icons.repeat_rounded, color: Color(0xFFE7CB8C)),
              title: const Text('تغییر حالت پخش: ترتیبی / تصادفی / تکرار صف / تکرار قطعه',
                style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(sheetContext);
                unawaited(_cyclePlaybackMode());
              },
            ),
            ListTile(
              leading: const Icon(Icons.auto_awesome, color: Color(0xFFE7CB8C)),
              title: const Text('جلوه‌های بصری', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(sheetContext);
                Future<void>.delayed(Duration.zero, () {
                  if (mounted) _showVisualizerOptions();
                });
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showVisualizerOptions() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF14251D),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('جلوه‌های بصری',
                style: TextStyle(color: Color(0xFFF2D58E), fontWeight: FontWeight.bold)),
            ),
            for (final theme in GolhaVisualizerTheme.values)
              ListTile(
                leading: const Icon(Icons.palette_outlined, color: Color(0xFFE7CB8C)),
                title: Text(switch (theme) {
                  GolhaVisualizerTheme.traditionalGold => 'طلایی اصیل',
                  GolhaVisualizerTheme.emeraldTurquoise => 'زمرد و فیروزه',
                  GolhaVisualizerTheme.warmNight => 'غروب ایرانی',
                  GolhaVisualizerTheme.off => 'بدون جلوه',
                }, style: const TextStyle(color: Colors.white)),
                trailing: _visualizerTheme == theme
                    ? const Icon(Icons.check_rounded, color: Color(0xFFD9B45D))
                    : null,
                onTap: () async {
                  setState(() => _visualizerTheme = theme);
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setInt('visualizer_theme', theme.index);
                  if (ctx.mounted) Navigator.pop(ctx);
                  _showMessage('جلوهٔ بصری تغییر کرد');
                },
              ),
          ],
        ),
      ),
    );
  }

  void _showSleepTimerOptions() {
    const options = [15, 30, 45, 60, 90, 120];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF14251D),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text('زمان تایمر خواب را انتخاب کنید',
                style: TextStyle(color: Color(0xFFF2D58E), fontWeight: FontWeight.bold)),
              subtitle: Text('پس از پایان زمان، پخش موسیقی متوقف می‌شود',
                style: TextStyle(color: Color(0xFFB7C7BC))),
            ),
            for (final minutes in options)
              ListTile(
                leading: const Icon(Icons.bedtime_outlined, color: Color(0xFFE7CB8C)),
                title: Text('$minutes دقیقه',
                  style: const TextStyle(color: Colors.white)),
                onTap: () {
                  Navigator.pop(ctx);
                  _startSleepTimer(minutes);
                },
              ),
            ListTile(
              leading: const Icon(Icons.timer_off_outlined, color: Color(0xFFE7CB8C)),
              title: const Text('لغو تایمر خواب',
                style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(ctx);
                _startSleepTimer(0);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    final handler = _audioHandler;
    if (handler is GolhaAudioHandler) {
      handler.localPathResolver = (track) => _downloadedPaths[track.id];
    }
    unawaited(_loadPrefs());
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    _searchController.dispose();
    final handler = _audioHandler;
    if (handler is GolhaAudioHandler) {
      unawaited(handler.disposeHandler());
    }
    super.dispose();
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    var favs = prefs.getStringList('favorite_tracks') ?? const <String>[];
    try {
      final externalFavorites =
          await _golhaStorage.invokeMethod<List<dynamic>>('loadFavorites');
      if (externalFavorites != null) {
        favs = externalFavorites.map((item) => item.toString()).toSet().toList();
        await prefs.setStringList('favorite_tracks', favs);
      } else {
        // Create the shared backup even when the favorites list is initially empty.
        final saved = await _golhaStorage.invokeMethod<bool>('saveFavorites', {
          'favorites': favs,
        });
        if (saved != true) {
          throw StateError('فایل پشتیبان علاقه‌مندی‌ها ذخیره نشد');
        }
      }
    } catch (_) {
      // Keep the existing local favorites if shared storage is unavailable.
    }
    final themeIndex = prefs.getInt('visualizer_theme') ?? 0;
    final shuffleEnabled = prefs.getBool('shuffle_enabled') ?? false;
    final repeatOne = prefs.getBool('repeat_one') ?? false;
    final repeatAll = prefs.getBool('repeat_all_enabled') ?? false;
    final savedSpeed = prefs.getDouble('playback_speed') ?? 1.0;
    final playbackSpeed = [0.75, 1.0, 1.25, 1.5, 2.0].contains(savedSpeed)
        ? savedSpeed
        : 1.0;
    final safeThemeIndex = themeIndex.clamp(0, GolhaVisualizerTheme.values.length - 1);

    final dir = await getApplicationDocumentsDirectory();
    final loadedPaths = <String, String>{};
    // Scan the public Music/Golha collection first; MediaStore content URIs
    // survive uninstall/reinstall and are playable without broad storage access.
    try {
      final external = await _golhaStorage.invokeMethod<List<dynamic>>('list');
      for (final item in external ?? const []) {
        if (item is Map) {
          final id = item['id']?.toString();
          final uri = item['uri']?.toString();
          if (id != null && uri != null && id.isNotEmpty && uri.isNotEmpty) {
            loadedPaths[id] = uri;
          }
        }
      }
    } catch (_) {
      // Continue with legacy app-private downloads if MediaStore is unavailable.
    }

    // One-time migration of downloads made by older app versions.
    for (final track in _uniqueAutoOnlineTraditionalTracks) {
      if (loadedPaths.containsKey(track.id)) continue;
      final candidate = File('${dir.path}/golha_${track.id}.mp3');
      final backup = File('${candidate.path}.bak');
      final partial = File('${candidate.path}.part');
      if ((!candidate.existsSync() || candidate.lengthSync() == 0) &&
          backup.existsSync() && backup.lengthSync() > 0) {
        if (candidate.existsSync()) await candidate.delete();
        await backup.rename(candidate.path);
      }
      if (partial.existsSync()) {
        try { await partial.delete(); } catch (_) {}
      }
      if (candidate.existsSync() && candidate.lengthSync() > 0) {
        try {
          final uri = await _golhaStorage.invokeMethod<String>('save', {
            'id': track.id,
            'sourcePath': candidate.path,
          });
          if (uri != null && uri.isNotEmpty) {
            loadedPaths[track.id] = uri;
            await candidate.delete();
            if (backup.existsSync()) { try { await backup.delete(); } catch (_) {} }
          } else {
            loadedPaths[track.id] = candidate.path;
          }
        } catch (_) {
          loadedPaths[track.id] = candidate.path;
        }
      }
    }

    if (!mounted) return;
    setState(() {
      _favoriteIds
        ..clear()
        ..addAll(favs);
      _visualizerTheme = GolhaVisualizerTheme.values[safeThemeIndex];
      _shuffleEnabled = shuffleEnabled;
      _repeatOne = repeatOne;
      _repeatAll = repeatAll;
      _playbackSpeed = playbackSpeed;
      _downloadedPaths
        ..clear()
        ..addAll(loadedPaths);
    });
    final handler = _audioHandler;
    if (handler is GolhaAudioHandler) {
      await handler.setShuffleEnabled(shuffleEnabled);
      await handler.setRepeatOne(repeatOne);
      await handler.setRepeatAll(repeatAll);
      await handler.setPlaybackSpeed(playbackSpeed);
    }
  }

  Future<void> _toggleShuffle() async {
    final enabled = !_shuffleEnabled;
    setState(() => _shuffleEnabled = enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('shuffle_enabled', enabled);
    final handler = _audioHandler;
    if (handler is GolhaAudioHandler) await handler.setShuffleEnabled(enabled);
    _showMessage(enabled ? 'پخش تصادفی فعال شد' : 'پخش ترتیبی فعال شد');
  }

  Future<void> _cycleRepeatMode() async {
    final next = _repeatOne ? 0 : (_repeatAll ? 2 : 1);
    final repeatAll = next == 1;
    final repeatOne = next == 2;
    setState(() {
      _repeatAll = repeatAll;
      _repeatOne = repeatOne;
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('repeat_all_enabled', repeatAll);
    await prefs.setBool('repeat_one', repeatOne);
    final handler = _audioHandler;
    if (handler is GolhaAudioHandler) {
      await handler.setRepeatOne(repeatOne);
      await handler.setRepeatAll(repeatAll);
    }
    _showMessage(repeatOne ? 'تکرار همین قطعه فعال شد' : repeatAll ? 'تکرار کل صف فعال شد' : 'پخش بدون تکرار فعال شد');
  }

  int get _playbackMode =>
      _repeatOne ? 3 : (_repeatAll ? 2 : (_shuffleEnabled ? 1 : 0));

  String get _playbackModeLabel => switch (_playbackMode) {
        1 => 'پخش تصادفی',
        2 => 'تکرار کل صف',
        3 => 'تکرار همین قطعه',
        _ => 'پخش ترتیبی',
      };

  IconData get _playbackModeIcon => switch (_playbackMode) {
        1 => Icons.shuffle_rounded,
        2 => Icons.repeat_rounded,
        3 => Icons.repeat_one_rounded,
        _ => Icons.playlist_play_rounded,
      };

  Future<void> _cyclePlaybackMode() async {
    final nextMode = (_playbackMode + 1) % 4;
    final shuffleEnabled = nextMode == 1;
    final repeatAll = nextMode == 2;
    final repeatOne = nextMode == 3;

    setState(() {
      _shuffleEnabled = shuffleEnabled;
      _repeatAll = repeatAll;
      _repeatOne = repeatOne;
    });

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('shuffle_enabled', shuffleEnabled);
    await prefs.setBool('repeat_all_enabled', repeatAll);
    await prefs.setBool('repeat_one', repeatOne);

    final handler = _audioHandler;
    if (handler is GolhaAudioHandler) {
      await handler.setShuffleEnabled(shuffleEnabled);
      await handler.setRepeatOne(repeatOne);
      await handler.setRepeatAll(repeatAll);
    }
    _showMessage('حالت پخش: $_playbackModeLabel');
  }

  Future<void> _setPlaybackSpeed(double speed) async {
    const allowedSpeeds = [0.75, 1.0, 1.25, 1.5, 2.0];
    if (!allowedSpeeds.contains(speed)) return;
    setState(() => _playbackSpeed = speed);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('playback_speed', speed);
    final handler = _audioHandler;
    if (handler is GolhaAudioHandler) {
      await handler.setPlaybackSpeed(speed);
    }
    _showMessage('سرعت پخش روی ${speed}× تنظیم شد');
  }

  Future<void> _toggleFavorite(String trackId) async {
    setState(() {
      if (!_favoriteIds.remove(trackId)) {
        _favoriteIds.add(trackId);
      }
    });
    final prefs = await SharedPreferences.getInstance();
    final favorites = _favoriteIds.toList();
    await prefs.setStringList('favorite_tracks', favorites);
    try {
      final saved = await _golhaStorage.invokeMethod<bool>('saveFavorites', {
        'favorites': favorites,
      });
      if (saved != true) {
        throw StateError('ذخیره فایل پشتیبان تأیید نشد');
      }
    } catch (e) {
      final detail = e.toString().replaceFirst('PlatformException(', '').replaceAll(')', '');
      _showMessage('خطای ذخیره علاقه‌مندی‌ها: $detail');
    }
  }

  Future<void> _downloadTrack(GolhaTrack track) async {
    if (_downloadingIds.contains(track.id)) return;
    setState(() => _downloadingIds.add(track.id));
    final client = http.Client();
    File? tempFile;
    try {
      final dir = await getTemporaryDirectory();
      final targetPath = '${dir.path}/golha_${track.id}.mp3';
      tempFile = File('$targetPath.part');

      final request = http.Request('GET', Uri.parse(track.url));
      final response = await client.send(request).timeout(const Duration(seconds: 45));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('HTTP ${response.statusCode}');
      }

      final sink = tempFile.openWrite();
      var receivedBytes = 0;
      var lastReportedBytes = 0;
      try {
        // A stalled response stream must not leave the download hanging forever.
        // The timeout is an idle timeout (time between chunks), not a total download limit,
        // so slow connections can continue as long as data keeps arriving.
        final downloadStream = response.stream.timeout(
          const Duration(seconds: 75),
          onTimeout: (sink) {
            sink.addError(TimeoutException('مهلت دریافت داده تمام شد؛ اتصال را بررسی و دوباره تلاش کنید'));
            sink.close();
          },
        );
        await for (final chunk in downloadStream) {
          sink.add(chunk);
          receivedBytes += chunk.length;
          if (response.contentLength != null && response.contentLength! > 0 &&
              (receivedBytes - lastReportedBytes >= 256 * 1024 || receivedBytes == response.contentLength)) {
            lastReportedBytes = receivedBytes;
            if (mounted) {
              setState(() => _downloadProgress[track.id] =
                  (receivedBytes / response.contentLength!).clamp(0.0, 1.0));
            }
          }
        }
      } finally {
        await sink.close();
      }
      if (response.contentLength != null && response.contentLength! > 0 &&
          receivedBytes != response.contentLength) {
        throw const FileSystemException('دانلود ناقص است؛ دوباره تلاش کنید');
      }

      if (!tempFile.existsSync() || tempFile.lengthSync() == 0) {
        throw const FileSystemException('فایل دانلودشده خالی است');
      }

      // Publish atomically into the shared Music/Golha folder. The previous
      // public copy is retained until MediaStore confirms the new copy.
      final publishedUri = await _golhaStorage.invokeMethod<String>('save', {
        'id': track.id,
        'sourcePath': tempFile.path,
      });
      if (publishedUri == null || publishedUri.isEmpty) {
        throw const FileSystemException('ذخیره قطعه در پوشه عمومی انجام نشد');
      }
      if (!mounted) return;
      setState(() => _downloadedPaths[track.id] = publishedUri);
      _showMessage('دانلود شد و در پوشه Music/Golha ذخیره شد: ${track.title}');
    } catch (e) {
      if (tempFile != null && tempFile.existsSync()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
      _showMessage('خطا در دانلود: $e');
    } finally {
      client.close();
      if (tempFile != null && tempFile.existsSync()) {
        try { await tempFile.delete(); } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _downloadingIds.remove(track.id);
          _downloadProgress.remove(track.id);
        });
      }
    }
  }

  Future<void> _deleteDownloadedTrack(GolhaTrack track) async {
    final path = _downloadedPaths[track.id];
    if (path == null) return;
    if (_audioHandler.mediaItem.value?.id == track.id) {
      _showMessage('برای حذف این قطعه، ابتدا پخش آن را متوقف کنید');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF17251F),
        title: const Text('حذف قطعه دانلودشده', style: TextStyle(color: Color(0xFFF6E9C9))),
        content: Text('این قطعه از حافظه گوشی حذف شود؟', style: const TextStyle(color: Colors.white70)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('انصراف')),
          TextButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('حذف', style: TextStyle(color: Color(0xFFE78A91)))),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final uri = Uri.tryParse(path);
      if (uri != null && uri.scheme == 'content') {
        await _golhaStorage.invokeMethod<bool>('delete', {'uri': path});
      } else {
        final file = File(path);
        if (await file.exists()) await file.delete();
      }
      if (!mounted) return;
      setState(() => _downloadedPaths.remove(track.id));
      _showMessage('فایل آفلاین حذف شد؛ نسخه آنلاین همچنان در آرشیو موجود است');
    } catch (e) {
      _showMessage('حذف فایل انجام نشد: $e');
    }
  }
  Future<void> _playTrack(GolhaTrack track) async {
    final handler = _audioHandler;
    if (handler is GolhaAudioHandler) {
      await handler.playTrack(track, localPath: _downloadedPaths[track.id]);
    } else {
      await handler.play();
    }
  }

  List<GolhaTrack> get _visibleTracks {
    final base = _currentIndex == 1
        ? _uniqueAutoOnlineTraditionalTracks
            .where((t) => _downloadedPaths.containsKey(t.id)).toList()
        : _currentIndex == 2
            ? _uniqueAutoOnlineTraditionalTracks
                .where((t) => _favoriteIds.contains(t.id)).toList()
            : _uniqueAutoOnlineTraditionalTracks;
    final byProgram = _selectedAlbum == 'همه برنامه‌ها'
        ? base
        : base.where((t) => t.albumName == _selectedAlbum).toList();
    final q = _normalizePersian(_query);
    if (q.isEmpty) return byProgram;
    return byProgram.where((t) {
      final haystack = _normalizePersian(
        '${t.title} ${t.albumName} ${t.modeOrAvaz} ${t.singers.join(' ')} ${t.id}',
      );
      return haystack.contains(q);
    }).toList();
  }

  Widget _buildTrackTile(GolhaTrack track, int index) {
    final isFav = _favoriteIds.contains(track.id);
    final isDownloaded = _downloadedPaths.containsKey(track.id);
    final isDownloading = _downloadingIds.contains(track.id);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xFF17251F).withValues(alpha: .88),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFD6B15C).withValues(alpha: .18)),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: .16), blurRadius: 12, offset: const Offset(0, 5)),
        ],
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        leading: Container(
          width: 43, height: 43,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(colors: [Color(0xFFD9B45D), Color(0xFF80602B)]),
          ),
          child: Icon(Icons.music_note_rounded, color: const Color(0xFF15221C)),
        ),
        title: Text(track.title, maxLines: 2, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: Color(0xFFF6E9C9))),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Text('${track.albumName}  •  ${track.modeOrAvaz}',
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Color(0xFFB7C7B9), fontSize: 11)),
        ),
        onTap: () => unawaited(_playTrack(track)),
        trailing: Wrap(
          spacing: 0,
          children: [
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'افزودن به صف پخش',
              icon: const Icon(Icons.playlist_add_rounded, color: Color(0xFFD9B45D), size: 22),
              onPressed: () {
                final handler = _audioHandler;
                if (handler is GolhaAudioHandler) unawaited(handler.addTrackToQueue(track));
              },
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'علاقه‌مندی',
              icon: Icon(isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                color: isFav ? const Color(0xFFE78A91) : Colors.white70, size: 21),
              onPressed: () => unawaited(_toggleFavorite(track.id)),
            ),
            if (isDownloading)
              SizedBox(
                width: 48,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  LinearProgressIndicator(
                    value: _downloadProgress[track.id], minHeight: 3,
                    backgroundColor: Colors.white24,
                    valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFFD9B45D)),
                  ),
                  const SizedBox(height: 4),
                  Text(_downloadProgress.containsKey(track.id)
                      ? '${(_downloadProgress[track.id]! * 100).round()}٪' : 'در حال اتصال',
                    style: const TextStyle(fontSize: 9, color: Colors.white70)),
                ]),
              )
            else
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: isDownloaded ? 'ذخیره شده' : 'دانلود',
                icon: Icon(isDownloaded ? Icons.download_done_rounded : Icons.download_for_offline_outlined,
                  color: isDownloaded ? const Color(0xFF75D6A0) : const Color(0xFFD9B45D), size: 21),
                onPressed: isDownloaded ? null : () => unawaited(_downloadTrack(track)),
              ),
            if (isDownloaded && _currentIndex == 1)
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'حذف از حافظه گوشی',
                icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFE78A91), size: 21),
                onPressed: () => unawaited(_deleteDownloadedTrack(track)),
              ),
          ],
        ),
      ),
    );
  }

  void _showPlaybackQueue() {
    final handler = _audioHandler;
    if (handler is! GolhaAudioHandler) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF102019),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(sheetContext).size.height * 0.72,
          child: StatefulBuilder(
            builder: (context, refreshSheet) {
              final tracks = List<GolhaTrack>.from(handler.queue.value
                  .map((item) => _uniqueAutoOnlineTraditionalTracks.firstWhere(
                        (track) => track.id == item.id,
                        orElse: () => GolhaTrack(
                          id: item.id,
                          title: item.title,
                          modeOrAvaz: item.album ?? 'گل‌ها',
                          categoryTag: 'گل‌ها',
                          albumName: item.album ?? 'آرشیو گل‌ها',
                          description: 'قطعه صف پخش',
                          url: item.extras?['url']?.toString() ?? '',
                        ),
                      )));
              final activeId = handler.mediaItem.value?.id;
              return Column(children: [
                const SizedBox(height: 14),
                Container(width: 42, height: 4, decoration: BoxDecoration(
                  color: Colors.white30, borderRadius: BorderRadius.circular(4))),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 12, 12),
                  child: Row(children: [
                    const Icon(Icons.queue_music_rounded, color: Color(0xFFD9B45D)),
                    const SizedBox(width: 10),
                    const Expanded(child: Text('صف پخش قابل مدیریت',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800,
                        color: Color(0xFFF2D58E)))),
                    Text('${tracks.length} قطعه',
                      style: const TextStyle(color: Colors.white60, fontSize: 11)),
                  ]),
                ),
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text('برای تغییر ترتیب، قطعات را جابه‌جا کنید',
                    style: TextStyle(color: Colors.white54, fontSize: 11)),
                ),
                Expanded(
                  child: tracks.isEmpty
                    ? const Center(child: Text('صف پخش خالی است',
                        style: TextStyle(color: Colors.white60)))
                    : ReorderableListView.builder(
                        buildDefaultDragHandles: false,
                        itemCount: tracks.length,
                        onReorder: (oldIndex, newIndex) async {
                          await handler.moveQueueItem(oldIndex, newIndex);
                          refreshSheet(() {});
                        },
                        itemBuilder: (context, index) {
                          final track = tracks[index];
                          final active = activeId == track.id;
                          return ListTile(
                            key: ValueKey(track.id),
                            leading: Icon(active ? Icons.graphic_eq_rounded
                                : Icons.music_note_rounded,
                              color: active ? const Color(0xFFD9B45D) : Colors.white54),
                            title: Text(track.title, maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: active ? const Color(0xFFF2D58E) : Colors.white,
                                fontWeight: active ? FontWeight.bold : FontWeight.normal)),
                            subtitle: Text(track.albumName, maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white54, fontSize: 11)),
                            onTap: () async {
                              await handler.playTrack(track,
                                localPath: _downloadedPaths[track.id]);
                              refreshSheet(() {});
                            },
                            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                              IconButton(
                                tooltip: 'حذف از صف',
                                onPressed: () async {
                                  await handler.removeQueueItemAtIndex(index);
                                  refreshSheet(() {});
                                },
                                icon: const Icon(Icons.remove_circle_outline_rounded,
                                  color: Color(0xFFE78A91), size: 21)),
                              ReorderableDragStartListener(
                                index: index,
                                child: const Padding(
                                  padding: EdgeInsets.all(8),
                                  child: Icon(Icons.drag_handle_rounded,
                                    color: Colors.white54)),
                              ),
                            ]),
                          );
                        },
                      ),
                ),
              ]);
            },
          ),
        ),
      ),
    );
  }
  Future<void> _showFullScreenPlayer() async {
    // Push the player first; apply immersive mode only after its route is visible.
    // Using the root navigator avoids opening the player inside a nested tab stack.
    final playerNavigator = Navigator.of(context, rootNavigator: true);
    try {
      await playerNavigator.push<void>(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: '/golha-fullscreen-player'),
          fullscreenDialog: true,
          builder: (playerContext) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (playerContext.mounted) {
                SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
              }
            });
            return Scaffold(
          backgroundColor: const Color(0xFF0B1511),
          bottomNavigationBar: SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
              decoration: const BoxDecoration(
                color: Color(0xFF13231B),
                border: Border(top: BorderSide(color: Color(0x55D9B45D))),
              ),
              child: StreamBuilder<PlaybackState>(
                stream: _audioHandler.playbackState,
                builder: (context, controlsSnap) {
                  final playing = controlsSnap.data?.playing ?? false;
                  return Directionality(
                    textDirection: TextDirection.ltr,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        IconButton(
                          tooltip: 'جلوه‌های بصری',
                          onPressed: () {
                            showModalBottomSheet<void>(
                              context: playerContext,
                              backgroundColor: const Color(0xFF14251D),
                              builder: (ctx) => SafeArea(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const ListTile(
                                      title: Text('جلوه‌های بصری',
                                        style: TextStyle(color: Color(0xFFF2D58E))),
                                    ),
                                    for (final t in GolhaVisualizerTheme.values)
                                      ListTile(
                                        title: Text(switch (t) {
                                          GolhaVisualizerTheme.traditionalGold => 'طلایی اصیل',
                                          GolhaVisualizerTheme.emeraldTurquoise => 'زمرد و فیروزه',
                                          GolhaVisualizerTheme.warmNight => 'غروب ایرانی',
                                          GolhaVisualizerTheme.off => 'بدون جلوه',
                                        }),
                                        onTap: () async {
                                          setState(() => _visualizerTheme = t);
                                          final prefs = await SharedPreferences.getInstance();
                                          await prefs.setInt('visualizer_theme', t.index);
                                          if (ctx.mounted) Navigator.pop(ctx);
                                        },
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                          icon: const Icon(Icons.tune_rounded, color: Colors.white, size: 27),
                        ),
                        IconButton(
                          tooltip: 'قطعه قبلی',
                          onPressed: () => unawaited(_audioHandler.skipToPrevious()),
                          icon: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 34),
                        ),
                        Container(
                          width: 64,
                          height: 64,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(colors: [
                              Color(0xFFFFE6A3), Color(0xFFD9B45D),
                            ]),
                          ),
                          child: IconButton(
                            onPressed: () => unawaited(
                              playing ? _audioHandler.pause() : _audioHandler.play(),
                            ),
                            icon: Icon(
                              playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                              color: const Color(0xFF17251F),
                              size: 42,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'قطعه بعدی',
                          onPressed: () => unawaited(_audioHandler.skipToNext()),
                          icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 34),
                        ),
                        IconButton(
                          tooltip: 'حالت پخش: $_playbackModeLabel؛ لمس برای تغییر',
                          onPressed: () => unawaited(_cyclePlaybackMode()),
                          icon: Icon(_playbackModeIcon,
                            color: _playbackMode == 0 ? Colors.white : const Color(0xFFFFD978),
                            size: 26),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
          body: SafeArea(
            child: SizedBox.expand(
              child: StreamBuilder<MediaItem?>(
                stream: _audioHandler.mediaItem,
                builder: (context, mediaSnap) {
                  final item = mediaSnap.data;
                  final matchingTracks = item == null
                      ? <GolhaTrack>[]
                      : _uniqueAutoOnlineTraditionalTracks.where((t) => t.id == item.id).toList();
                  final track = matchingTracks.isEmpty ? null : matchingTracks.first;
                  return StreamBuilder<PlaybackState>(
                    stream: _audioHandler.playbackState,
                    builder: (context, stateSnap) {
                      final playing = stateSnap.data?.playing ?? false;
                      final position = stateSnap.data?.updatePosition ?? Duration.zero;
                      final duration = item?.duration ?? Duration.zero;
                      final maxMs = duration.inMilliseconds > 0
                          ? duration.inMilliseconds.toDouble() : 1.0;
                      final current = position.inMilliseconds
                          .clamp(0, maxMs.toInt()).toDouble();
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(24, 10, 24, 18),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                IconButton(
                                  tooltip: 'بستن',
                                  onPressed: () => Navigator.pop(playerContext),
                                  icon: const Icon(Icons.keyboard_arrow_down_rounded,
                                    color: Color(0xFFF2D58E), size: 32),
                                ),
                                const Spacer(),
                                const Text('اکنون در حال پخش',
                                  style: TextStyle(color: Color(0xFFD9B45D),
                                    fontWeight: FontWeight.w700)),
                                const Spacer(),
                                PopupMenuButton<double>(
                                  tooltip: 'سرعت پخش',
                                  initialValue: _playbackSpeed,
                                  onSelected: (speed) => unawaited(_setPlaybackSpeed(speed)),
                                  itemBuilder: (_) => [
                                    for (final speed in [0.75, 1.0, 1.25, 1.5, 2.0])
                                      PopupMenuItem<double>(
                                        value: speed,
                                        child: Text('${speed}×',
                                          textDirection: TextDirection.ltr),
                                      ),
                                  ],
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                                    child: Text('${_playbackSpeed}×',
                                      style: const TextStyle(
                                        color: Color(0xFFFFD978),
                                        fontWeight: FontWeight.bold,
                                      )),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'صف پخش',
                                  // Keep the full-screen player underneath the queue sheet.
                                  // Popping this route immediately before opening another sheet
                                  // can cancel the second route during the transition.
                                  onPressed: _showPlaybackQueue,
                                  icon: const Icon(Icons.queue_music_rounded,
                                    color: Color(0xFFD9B45D)),
                                ),
                              ],
                            ),
                            const Spacer(),
                            _GolhaVinylRecord(isPlaying: playing),
                            const SizedBox(height: 28),
                            Text(item?.title ?? 'از آرشیو، نوایی انتخاب کنید',
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Color(0xFFF6E9C9),
                                fontSize: 19, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 8),
                            Text(
                              track?.singers.isNotEmpty == true
                                  ? track!.singers.join('، ')
                                  : (track?.albumName ?? 'آرشیو موسیقی گل‌ها'),
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Color(0xFFB8C6B9), fontSize: 13),
                            ),
                            const SizedBox(height: 24),
                            GolhaLightVisualizer(isPlaying: playing,
                              theme: _visualizerTheme, barCount: 48, height: 58),
                            const SizedBox(height: 14),
                            SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 4,
                                activeTrackColor: const Color(0xFFD9B45D),
                                inactiveTrackColor: Colors.white24,
                                thumbColor: const Color(0xFFFFD978),
                                overlayColor: const Color(0xFFD9B45D).withValues(alpha: .15),
                              ),
                              child: Directionality(
                                textDirection: TextDirection.ltr,
                                child: Slider(
                                  value: current.clamp(0, maxMs).toDouble(),
                                  max: maxMs,
                                  onChanged: duration == Duration.zero ? null : (v) =>
                                    unawaited(_audioHandler.seek(
                                      Duration(milliseconds: v.round()))),
                                ),
                              ),
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(_formatDuration(position),
                                  style: const TextStyle(color: Colors.white60, fontSize: 12)),
                                Text(_formatDuration(duration),
                                  style: const TextStyle(color: Colors.white60, fontSize: 12)),
                              ],
                            ),
                            const Spacer(),
                            Text(track?.modeOrAvaz ?? 'موسیقی ایرانی',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Color(0xFF8FA797), fontSize: 11),
                            ),
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ),
            );
          },
        ),
      );
    } finally {
      // Restore system bars after the fullscreen route has been dismissed.
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  Widget _buildPlayer() {
    return StreamBuilder<MediaItem?>(
      stream: _audioHandler.mediaItem,
      builder: (context, mediaSnap) {
        final item = mediaSnap.data;
        return StreamBuilder<PlaybackState>(
          stream: _audioHandler.playbackState,
          builder: (context, stateSnap) {
            final state = stateSnap.data;
            final playing = state?.playing ?? false;
            final pos = state?.updatePosition ?? Duration.zero;
            final dur = item?.duration ?? Duration.zero;
            final maxMs = dur.inMilliseconds > 0 ? dur.inMilliseconds.toDouble() : 1.0;
            final value = pos.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();
            return GestureDetector(
              onTap: _showFullScreenPlayer,
              child: Container(
              margin: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                gradient: const LinearGradient(
                  begin: Alignment.topRight, end: Alignment.bottomLeft,
                  colors: [Color(0xFF294538), Color(0xFF101D19)],
                ),
                border: Border.all(color: const Color(0xFFD9B45D).withValues(alpha: .45)),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .28), blurRadius: 20, offset: const Offset(0, 8))],
              ),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  const Spacer(),
                  Text('پخش‌کنندهٔ گلها', style: TextStyle(
                    color: Color(0xFFD9B45D), fontSize: 10, fontWeight: FontWeight.w700)),
                  IconButton(
                    tooltip: 'باز کردن پخش‌کننده تمام‌صفحه',
                    visualDensity: VisualDensity.compact,
                    onPressed: _showFullScreenPlayer,
                    icon: const Icon(Icons.open_in_full_rounded,
                      color: Color(0xFFFFD978), size: 20),
                  ),
                ]),
                InkWell(
                  onTap: _showFullScreenPlayer,
                  borderRadius: BorderRadius.circular(12),
                  child: GolhaLightVisualizer(isPlaying: playing, theme: _visualizerTheme, barCount: 34, height: 28),
                ),
                const SizedBox(height: 7),
                Text(item?.title ?? 'از آرشیو، نوایی انتخاب کنید',
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Color(0xFFF5E7C4), fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2.5,
                    activeTrackColor: const Color(0xFFD9B45D),
                    inactiveTrackColor: Colors.white24,
                    thumbColor: const Color(0xFFFFD978),
                    overlayColor: const Color(0xFFD9B45D).withValues(alpha: .14),
                  ),
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Slider(
                      value: value.clamp(0, maxMs).toDouble(),
                      max: maxMs,
                      onChanged: dur == Duration.zero ? null : (v) => unawaited(_audioHandler.seek(Duration(milliseconds: v.round()))),
                    ),
                  ),
                ),
                Row(children: [
                  Text(_formatDuration(dur), style: const TextStyle(color: Colors.white60, fontSize: 10)),
                  const Spacer(),
                  IconButton(onPressed: () => unawaited(_audioHandler.skipToPrevious()),
                    icon: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 29)),
                  Container(
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFFD9B45D)),
                    child: IconButton(
                      onPressed: () => unawaited(playing ? _audioHandler.pause() : _audioHandler.play()),
                      icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: const Color(0xFF17251F), size: 29),
                    ),
                  ),
                  IconButton(onPressed: () => unawaited(_audioHandler.skipToNext()),
                    icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 29)),
                  IconButton(
                    tooltip: 'صف پخش',
                    onPressed: _showPlaybackQueue,
                    icon: const Icon(Icons.queue_music_rounded, color: Color(0xFFD9B45D), size: 23),
                  ),
                  const Spacer(),
                  Text(_formatDuration(pos), style: const TextStyle(color: Colors.white60, fontSize: 10)),
                ]),
                const SizedBox(height: 2),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: 'حالت پخش: $_playbackModeLabel؛ لمس برای تغییر',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => unawaited(_cyclePlaybackMode()),
                        icon: Icon(_playbackModeIcon,
                          color: _playbackMode == 0 ? Colors.white60 : const Color(0xFFFFD978),
                          size: 22),
                      ),
                      const SizedBox(width: 8),
                      Text(_playbackModeLabel,
                        style: const TextStyle(color: Color(0xFFB8C6B9), fontSize: 10)),
                    ],
                  ),
                ),
              ]),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildProgramFilters() {
    final programs = <String>[
      'همه برنامه‌ها',
      ..._uniqueAutoOnlineTraditionalTracks.map((t) => t.albumName).toSet(),
    ];
    return SizedBox(
      height: 54,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        scrollDirection: Axis.horizontal,
        itemCount: programs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final program = programs[index];
          final selected = _selectedAlbum == program;
          return InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: () => setState(() => _selectedAlbum = program),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
              decoration: BoxDecoration(
                color: selected ? const Color(0xFFD9B45D).withValues(alpha: .22) : const Color(0xFF14251E),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: selected ? const Color(0xFFD9B45D) : Colors.white.withValues(alpha: .10),
                ),
              ),
              child: Center(
                child: Text(
                  program,
                  style: TextStyle(
                    color: selected ? const Color(0xFFFFE6A8) : const Color(0xFFB7C7BC),
                    fontSize: 10,
                    fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _collectionCard(IconData icon, String title, String count, Color tint, VoidCallback onTap) =>
    Expanded(child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(18),
      child: Container(height: 102, padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), color: const Color(0xFF172A22),
          border: Border.all(color: tint.withValues(alpha: .25))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: tint, size: 25), const Spacer(),
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Color(0xFFF2E5C5), fontSize: 11, fontWeight: FontWeight.bold)),
          const SizedBox(height: 3), Text(count, style: const TextStyle(color: Color(0xFF9DB0A2), fontSize: 9)),
        ]))));

  @override
  Widget build(BuildContext context) {
    final visible = _visibleTracks;
    final total = _uniqueAutoOnlineTraditionalTracks.length;
    final featured = visible.isEmpty ? null : visible.first;
    return MaterialApp(
      scaffoldMessengerKey: _messengerKey, debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFD9B45D), brightness: Brightness.dark),
        fontFamily: 'Vazirmatn'),
      home: Directionality(textDirection: TextDirection.rtl, child: Scaffold(
        backgroundColor: const Color(0xFF09130F),
        appBar: AppBar(elevation: 0, backgroundColor: const Color(0xFF0D1D16), titleSpacing: 17,
          title: Row(children: [
            Container(width: 39, height: 39, decoration: BoxDecoration(shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFFD9B45D)),
              gradient: const LinearGradient(colors: [Color(0xFF294333), Color(0xFF101D17)])),
              child: const Icon(Icons.spa_rounded, color: Color(0xFFF0D18A), size: 22)),
            const SizedBox(width: 10),
            const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('گلــها', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 20, color: Color(0xFFF2D58E))),
              Text('روایت نغمه‌های ماندگار ایران', style: TextStyle(fontSize: 9, color: Color(0xFF9EB2A3))),
            ]),
          ]),
          actions: [
            IconButton(
              tooltip: 'تنظیمات پخش',
              icon: const Icon(Icons.tune_rounded, color: Color(0xFFE7CB8C)),
              onPressed: _showSettingsOptions,
            ),
          ],
        ),
        body: Container(
          decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
            colors: [Color(0xFF14291F), Color(0xFF09130F), Color(0xFF070C09)])),
          child: Column(children: [
            _buildProgramFilters(),
            Expanded(child: CustomScrollView(slivers: [
              SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(15, 13, 15, 0),
                child: Container(padding: const EdgeInsets.all(19),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(25),
                    border: Border.all(color: const Color(0xFFD9B45D).withValues(alpha: .4)),
                    gradient: const LinearGradient(begin: Alignment.topRight, end: Alignment.bottomLeft,
                      colors: [Color(0xFF40543A), Color(0xFF1D3528), Color(0xFF14231C)]),
                    boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .22), blurRadius: 20, offset: const Offset(0, 8))]),
                  child: Stack(children: [
                    Positioned(left: -12, top: -18, child: Icon(Icons.album_rounded, size: 125, color: Colors.white.withValues(alpha: .045))),
                    Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(color: const Color(0xFFD9B45D).withValues(alpha: .16), borderRadius: BorderRadius.circular(30)),
                          child: const Text('گنجینه شنیداری ایران', style: TextStyle(color: Color(0xFFFFE6A8), fontSize: 9, fontWeight: FontWeight.bold))),
                        const Spacer(), const Icon(Icons.auto_awesome, color: Color(0xFFE8C879), size: 19)]),
                      const SizedBox(height: 15),
                      const Text('به جهانِ نغمه‌ها خوش آمدید', style: TextStyle(color: Color(0xFFFFE8B4), fontWeight: FontWeight.w900, fontSize: 19)),
                      const SizedBox(height: 6),
                      const Text('از خاطره‌انگیزترین آوازها تا گوشه‌های ناب موسیقی ایرانی',
                        style: TextStyle(color: Colors.white70, fontSize: 10, height: 1.6)),
                      const SizedBox(height: 16),
                      Row(children: [
                        _homeMetric(total.toString(), 'قطعه آرشیو'), const SizedBox(width: 20),
                        _homeMetric(_favoriteIds.length.toString(), 'علاقه‌مندیها'), const SizedBox(width: 20),
                        _homeMetric(_downloadedPaths.length.toString(), 'دانلودشده'),
                      ]),
                    ]),
                  ])))),
              SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(15, 15, 15, 0),
                child: TextField(controller: _searchController, onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    hintText: 'جست‌وجوی برنامه، هنرمند، آواز یا دستگاه...',
                    hintStyle: const TextStyle(color: Color(0xFF91A99A), fontSize: 11),
                    prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFFD9B45D)),
                    suffixIcon: _query.isEmpty ? null : IconButton(icon: const Icon(Icons.close), onPressed: () {
                      _searchController.clear(); setState(() => _query = '');
                    }),
                    filled: true, fillColor: const Color(0xFF14251E),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(17), borderSide: BorderSide.none),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(17),
                      borderSide: BorderSide(color: Colors.white.withValues(alpha: .07))))))),
              SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(19, 20, 19, 11),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: const [
                  Text('کتابخانه شما', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: Color(0xFFF3DDAA))),
                  SizedBox(height: 3), Text('مجموعه‌های شنیداری در یک نگاه', style: TextStyle(fontSize: 10, color: Color(0xFF91A99A))),
                ]))),
              SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 15),
                child: Row(children: [
                  _collectionCard(Icons.library_music_rounded, 'آرشیو گلها', '$total قطعه', const Color(0xFFE2B957), () => setState(() => _currentIndex = 0)),
                  const SizedBox(width: 8),
                  _collectionCard(Icons.favorite_rounded, 'علاقه‌مندیها', _favoriteIds.length.toString() + ' قطعه', const Color(0xFFE58D9A), () => setState(() => _currentIndex = 2)),
                  const SizedBox(width: 8),
                  _collectionCard(Icons.download_rounded, 'دانلودها', _downloadedPaths.length.toString() + ' قطعه', const Color(0xFF69C5A2), () => setState(() => _currentIndex = 1)),
                ]))),
              SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(19, 20, 19, 10),
                child: Row(children: [
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(_currentIndex == 0 ? 'از آرشیو گلها' : _currentIndex == 1 ? 'دانلودهای من' : 'قطعه‌های محبوب من',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Color(0xFFF3DDAA))),
                    const SizedBox(height: 3), Text(_query.isEmpty ? 'برای شنیدن، یک نغمه را انتخاب کنید' : 'نتایج جست‌وجوی شما',
                      style: const TextStyle(fontSize: 10, color: Color(0xFF91A99A))),
                  ])),
                  Text(visible.length.toString() + ' قطعه', style: const TextStyle(color: Color(0xFFB5C5B9), fontSize: 10)),
                ]))),
              if (featured != null && _query.isEmpty && _currentIndex == 0)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 15),
                    child: Material(
                      color: const Color(0xFF1A3025),
                      borderRadius: BorderRadius.circular(18),
                      child: ListTile(
                        onTap: () => unawaited(_playTrack(featured)),
                        leading: const CircleAvatar(
                          backgroundColor: Color(0xFFE7C36E),
                          child: Icon(Icons.play_arrow_rounded, color: Color(0xFF13231A)),
                        ),
                        title: const Text('پیشنهاد شنیداری',
                          style: TextStyle(color: Color(0xFFE5C77F), fontSize: 10)),
                        subtitle: Text(featured.title,
                          maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Color(0xFFF6E9C9), fontWeight: FontWeight.bold)),
                        trailing: const Icon(Icons.chevron_left_rounded, color: Color(0xFFD9B45D)),
                      ),
                    ),
                  ),
                ),
              if (visible.isEmpty)
                SliverFillRemaining(hasScrollBody: false, child: Center(child: Text(
                  _currentIndex == 2 ? 'هنوز قطعه‌ای به علاقه‌مندی‌ها اضافه نشده' :
                  _currentIndex == 1 ? 'هنوز قطعه‌ای دانلود نشده است' : 'موردی پیدا نشد',
                  style: const TextStyle(color: Colors.white54))))
              else
                SliverPadding(padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
                  sliver: SliverList(delegate: SliverChildBuilderDelegate(
                    (context, index) => _buildTrackTile(visible[index], index), childCount: visible.length))),
            ])),
            _buildPlayer(),
          ]),
        ),
        bottomNavigationBar: NavigationBar(height: 67, backgroundColor: const Color(0xFF0D1B14),
          indicatorColor: const Color(0xFFD9B45D).withValues(alpha: .16), selectedIndex: _currentIndex,
          onDestinationSelected: (idx) => setState(() => _currentIndex = idx),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.library_music_outlined), selectedIcon: Icon(Icons.library_music), label: 'کتابخانه'),
            NavigationDestination(icon: Icon(Icons.download_for_offline_outlined), selectedIcon: Icon(Icons.download_done), label: 'دانلودها'),
            NavigationDestination(icon: Icon(Icons.favorite_border), selectedIcon: Icon(Icons.favorite), label: 'علاقه‌مندیها'),
          ]),
      )),
    );
  }

  Widget _homeMetric(String value, String label) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(value, style: const TextStyle(color: Color(0xFFFFE4A1), fontWeight: FontWeight.w900, fontSize: 17)),
    Text(label, style: const TextStyle(color: Colors.white70, fontSize: 9)),
  ]);
}
