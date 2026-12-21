import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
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

String _normalizePersian(String input) {
  return input
      .toLowerCase()
      .replaceAll('ي', 'ی')
      .replaceAll('ك', 'ک')
      .replaceAll('ة', 'ه')
      .replaceAll('ۀ', 'ه')
      .replaceAll('‌', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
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
  ),
  GolhaTrack(
    id: 'gr_batch5_228b',
    title: 'گل‌های رنگارنگ ۲۲۸ب — افشاری (بنان، حسین قوامی)',
    modeOrAvaz: 'گل‌های رنگارنگ • افشاری',
    categoryTag: 'گل‌ها',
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
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_golhaProgramBase/GR_300.mp3',
  ),
  GolhaTrack(
    id: 'gr_batch8_302',
    title: 'گل‌های رنگارنگ ۳۰۲ — ماهور (الهه، عبدالوهاب شهیدی)',
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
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
    albumName: 'پنجاه سال موسیقی ایرانی ۳',
    singers: ['پروین'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears3ArchiveBase/Track3.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_3_08',
    title: 'یاسمین — هر که دیدم یاری داره (۰۵:۵۶)',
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
    singers: ['قوامی', 'هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/golh.hayede/506-GOLHAYE%20RANGARANG-GHAVMI%20-%20HAYDEH.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_04',
    title: 'گل‌های رنگارنگ ۵۳۳ — هایده و ایرج',
    modeOrAvaz: 'برنامه گل‌ها • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/golh.hayede/533-GOLHAYE%20RANGARANG-HAYDEH-IRAJ.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_05',
    title: 'گل‌های رنگارنگ ۵۴۰ — هایده، تجویدی و خوانساری',
    modeOrAvaz: 'برنامه گل‌ها • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده', 'تجویدی', 'خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/golh.hayede/540-GOLHAYE%20RANGARANG-HAYDEH-TAJVIDI-KHANSARY.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_06',
    title: 'افسانه شیرین — اجرای ارکستری و آوازی',
    modeOrAvaz: 'آواز و ارکستر گل‌ها',
    categoryTag: 'آواز',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ارکستر گل‌ها'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/golh.hayede/AFSANE%20SHIRIN.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_07',
    title: 'افسانه شیرین ۱ — شجریان، هایده و همایون خرم',
    modeOrAvaz: 'آواز و ارکستر گل‌ها',
    categoryTag: 'آواز',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['شجریان', 'هایده', 'همایون خرم'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/golh.hayede/AFSANE01SHIRIN%20SHAJARIAN%20HAYDEH%20KHORAM.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_08',
    title: 'افسانه شیرین ۲ — شجریان، هایده و همایون خرم',
    modeOrAvaz: 'آواز و ارکستر گل‌ها',
    categoryTag: 'آواز',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['شجریان', 'هایده', 'همایون خرم'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        'https://archive.org/download/golh.hayede/AFSANE02SHIRIN%20SHAJARIAN%20HAYDEH%20KHORAM.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_09',
    title: 'قلبم گرفت — اجرای آوازی و سنتی',
    modeOrAvaz: 'آواز و تصنیف',
    categoryTag: 'آواز',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['آواز سنتی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/golh.hayede/GHALBAM%20GEREGFT.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_10',
    title: 'بزم ۱ (بخش اول) — ستار و مهستی',
    modeOrAvaz: 'بزم و آواز',
    categoryTag: 'آواز',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ستار', 'مهستی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/golh.hayede/bazm1-1satar-mahasti.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_11',
    title: 'بزم ۱ (بخش دوم) — ستار و مهستی',
    modeOrAvaz: 'بزم و آواز',
    categoryTag: 'آواز',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['ستار', 'مهستی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/golh.hayede/bazm1-2satar-mahasti.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_12',
    title: 'گل‌های غربت ۱ (بخش اول) — هایده',
    modeOrAvaz: 'برنامه گل‌ها • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/golh.hayede/hayedeh.golhaye1-1ghorbat.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_13',
    title: 'گل‌های غربت ۱ (بخش دوم) — هایده',
    modeOrAvaz: 'برنامه گل‌ها • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/golh.hayede/hayedeh.golhaye1-2ghorbat.mp3',
  ),
  GolhaTrack(
    id: 'radio_golha_14',
    title: 'گل‌های غربت ۱ (بخش سوم) — هایده',
    modeOrAvaz: 'برنامه گل‌ها • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/golh.hayede/hayedeh.golhaye1-3ghorbat.mp3',
  ),
  GolhaTrack(
    id: 'radio_homeyra_golbarg_2',
    title: 'گلبرگ ۲ — حمیرا و فرهنگ شریف',
    modeOrAvaz: 'گلبرگ • آواز و ساز',
    categoryTag: 'آواز',
    albumName: 'مجموعه حمیرا و گلبرگ',
    singers: ['حمیرا', 'فرهنگ شریف'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/Homeia/2Golbarg-Homeyra-FSharif.mp3',
  ),
  GolhaTrack(
    id: 'radio_homeyra_460',
    title: 'گل‌های رنگارنگ ۴۶۰ — حمیرا',
    modeOrAvaz: 'برنامه گل‌ها • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'مجموعه حمیرا و گلبرگ',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/Homeia/460-golhaye-rangarang-homeira.mp3',
  ),
  GolhaTrack(
    id: 'radio_homeyra_500',
    title: 'گل‌های رنگارنگ ۵۰۰ — حمیرا',
    modeOrAvaz: 'برنامه گل‌ها • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'مجموعه حمیرا و گلبرگ',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/Homeia/500-golhaye-rangarang-homeira.mp3',
  ),
  GolhaTrack(
    id: 'radio_homeyra_dard_jodaee_1',
    title: 'درد جدایی ۱ — حمیرا',
    modeOrAvaz: 'آواز و تصنیف',
    categoryTag: 'آواز',
    albumName: 'مجموعه حمیرا و گلبرگ',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/Homeia/DARDJODAEE%20no1%20-%20homeira.mp3',
  ),
  GolhaTrack(
    id: 'radio_homeyra_golbarg_malek_1',
    title: 'گلبرگ ۱ — حمیرا و استاد ملک',
    modeOrAvaz: 'گلبرگ • آواز و ساز',
    categoryTag: 'آواز',
    albumName: 'مجموعه حمیرا و گلبرگ',
    singers: ['حمیرا', 'استاد ملک'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/Homeia/01GOLBARG%20OSTAD%20MALEK.mp3',
  ),
  GolhaTrack(
    id: 'radio_homeyra_golha_mohabat',
    title: 'گل‌های محبت — حمیرا',
    modeOrAvaz: 'برنامه گل‌ها • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'مجموعه حمیرا و گلبرگ',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/Homeia/golha%20mohabat%20-%20homeira.mp3',
  ),
  GolhaTrack(
    id: 'radio_homeyra_dard_jodaee_2',
    title: 'درد جدایی ۲ — حمیرا',
    modeOrAvaz: 'آواز و تصنیف',
    categoryTag: 'آواز',
    albumName: 'مجموعه حمیرا و گلبرگ',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/Homeia/DARDJODAEE%20.no2%20-%20homeira.mp3',
  ),
  GolhaTrack(
    id: 'radio_homeyra_golbarg_2_1',
    title: 'گلبرگ ۲ (بخش اول) — حمیرا',
    modeOrAvaz: 'گلبرگ • آواز و ساز',
    categoryTag: 'آواز',
    albumName: 'مجموعه حمیرا و گلبرگ',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/Homeia/2-1GOLBARG%20NUMBER.mp3',
  ),
  GolhaTrack(
    id: 'radio_homeyra_golbarg_2_2',
    title: 'گلبرگ ۲ (بخش دوم) — حمیرا',
    modeOrAvaz: 'گلبرگ • آواز و ساز',
    categoryTag: 'آواز',
    albumName: 'مجموعه حمیرا و گلبرگ',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/Homeia/2-2GOLBARG%20NUMBER.mp3',
  ),
  GolhaTrack(
    id: 'radio_homeyra_golbarg_2_3',
    title: 'گلبرگ ۲ (بخش سوم) — حمیرا',
    modeOrAvaz: 'گلبرگ • آواز و ساز',
    categoryTag: 'آواز',
    albumName: 'مجموعه حمیرا و گلبرگ',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/Homeia/2-3GOLBARG%20NUMBER.mp3',
  ),
  GolhaTrack(
    id: 'radio_homeyra_golbarg_3_1',
    title: 'گلبرگ ۳ (بخش اول) — حمیرا',
    modeOrAvaz: 'گلبرگ • آواز و ساز',
    categoryTag: 'آواز',
    albumName: 'مجموعه حمیرا و گلبرگ',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/Homeia/3-1GOLBARG.mp3',
  ),
  GolhaTrack(
    id: 'radio_homeyra_golbarg_3_2',
    title: 'گلبرگ ۳ (بخش دوم) — حمیرا',
    modeOrAvaz: 'گلبرگ • آواز و ساز',
    categoryTag: 'آواز',
    albumName: 'مجموعه حمیرا و گلبرگ',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/Homeia/3-2GOLBARG.mp3',
  ),
  GolhaTrack(
    id: 'radio_homeyra_golbarg_3_3',
    title: 'گلبرگ ۳ (بخش سوم) — حمیرا',
    modeOrAvaz: 'گلبرگ • آواز و ساز',
    categoryTag: 'آواز',
    albumName: 'مجموعه حمیرا و گلبرگ',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/Homeia/3-3GOLBARG.mp3',
  ),
  GolhaTrack(
    id: 'radio_homeyra_golbarg_3_4',
    title: 'گلبرگ ۳ (بخش چهارم) — حمیرا',
    modeOrAvaz: 'گلبرگ • آواز و ساز',
    categoryTag: 'آواز',
    albumName: 'مجموعه حمیرا و گلبرگ',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/Homeia/3-4GOLBARG.mp3',
  ),
  GolhaTrack(
    id: 'radio_homeyra_farsmusic_special',
    title: 'مجموعه ویژه آواز و تصنیف — حمیرا',
    modeOrAvaz: 'برنامه گل‌ها • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'مجموعه حمیرا و گلبرگ',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/Homeia/www.farsmusic.ir%20-%20Homeira.mp3',
  ),
  GolhaTrack(
    id: 'radio_homeyra_golbarg_no1',
    title: 'گلبرگ شماره ۱ — حمیرا',
    modeOrAvaz: 'گلبرگ • آواز و ساز',
    categoryTag: 'آواز',
    albumName: 'مجموعه حمیرا و گلبرگ',
    singers: ['حمیرا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: 'https://archive.org/download/Homeia/GOLBARG%20NO%201%20-%20HOMEIRA.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_01',
    title: 'بوی جوی مولیان — مرضیه و بنان',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['مرضیه', 'بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_02',
    title: 'فارغ از دگران — دلکش و عارف',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['دلکش', 'عارف'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_03',
    title: 'رسوای زمانه — الهه و ستار',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['الهه', 'ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_04',
    title: 'شب مهتاب — پوران و منوچهر',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['پوران', 'منوچهر'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_05',
    title: 'تجدید عهد — الهه و عارف',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['الهه', 'عارف'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track05.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_06',
    title: 'بردی از یادم — دلکش و ویگن',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['دلکش', 'ویگن'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track06.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_07',
    title: 'افسانه زندگی — عهدیه و عارف',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['عهدیه', 'عارف'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track07.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_08',
    title: 'رقیب — دلکش و ویگن',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['دلکش', 'ویگن'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track08.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_09',
    title: 'یارم شو — پوران و عارف',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['پوران', 'عارف'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track09.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10',
    title: 'رفتم — ویگن و الهه',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['ویگن', 'الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track10.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_11',
    title: 'از من بگذر — پوران و ایرج',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['پوران', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track11.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_12',
    title: 'یک شب یک روز — عهدیه و عارف',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['عهدیه', 'عارف'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track12.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_13',
    title: 'کمتر زن شانه — پوران و ویگن',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['پوران', 'ویگن'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track13.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_14',
    title: 'تو شاهدی ای غم — الهه و عماد رام',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['الهه', 'عماد رام'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track14.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_15',
    title: 'شیرین و فرهاد — عهدیه و ایرج',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['عهدیه', 'ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track15.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_16',
    title: 'کو بخت بلند — پریوش و تورج',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۶',
    singers: ['پریوش', 'تورج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYearsArchiveBase/Track16.mp3',
  ),
  GolhaTrack(
    id: 'parisa_01',
    title: 'قطعه اول — آواز و موسیقی سنتی (پریسا)',
    modeOrAvaz: 'آواز سنتی • پریسا',
    categoryTag: 'آواز',
    albumName: 'مجموعه پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/Track%20%201.mp3',
  ),
  GolhaTrack(
    id: 'parisa_02',
    title: 'قطعه دوم — آواز و موسیقی سنتی (پریسا)',
    modeOrAvaz: 'آواز سنتی • پریسا',
    categoryTag: 'آواز',
    albumName: 'مجموعه پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/Track%20%202.mp3',
  ),
  GolhaTrack(
    id: 'parisa_03',
    title: 'قطعه سوم — آواز و موسیقی سنتی (پریسا)',
    modeOrAvaz: 'آواز سنتی • پریسا',
    categoryTag: 'آواز',
    albumName: 'مجموعه پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/Track%20%203.mp3',
  ),
  GolhaTrack(
    id: 'parisa_04',
    title: 'قطعه چهارم — آواز و موسیقی سنتی (پریسا)',
    modeOrAvaz: 'آواز سنتی • پریسا',
    categoryTag: 'آواز',
    albumName: 'مجموعه پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/Track%20%204.mp3',
  ),
  GolhaTrack(
    id: 'parisa_05',
    title: 'قطعه پنجم — آواز و موسیقی سنتی (پریسا)',
    modeOrAvaz: 'آواز سنتی • پریسا',
    categoryTag: 'آواز',
    albumName: 'مجموعه پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/Track%20%205.mp3',
  ),
  GolhaTrack(
    id: 'parisa_06',
    title: 'قطعه ششم — آواز و موسیقی سنتی (پریسا)',
    modeOrAvaz: 'آواز سنتی • پریسا',
    categoryTag: 'آواز',
    albumName: 'مجموعه پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/Track%20%206.mp3',
  ),
  GolhaTrack(
    id: 'parisa_07',
    title: 'قطعه هفتم — آواز و موسیقی سنتی (پریسا)',
    modeOrAvaz: 'آواز سنتی • پریسا',
    categoryTag: 'آواز',
    albumName: 'مجموعه پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/Track%20%207.mp3',
  ),
  GolhaTrack(
    id: 'parisa_08',
    title: 'قطعه هشتم — آواز و موسیقی سنتی (پریسا)',
    modeOrAvaz: 'آواز سنتی • پریسا',
    categoryTag: 'آواز',
    albumName: 'مجموعه پریسا',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_parisaArchiveBase/Track%20%208.mp3',
  ),
  GolhaTrack(
    id: 'radio_iran_37_cd4_01',
    title: 'رویا — دل بی‌گناه',
    modeOrAvaz: '۳۷ سال رادیو ایران • آواز',
    categoryTag: 'آواز',
    albumName: '۳۷ سال رادیو ایران — CD 4',
    singers: ['رویا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/01%20-%20Roya%20-%20Dele%20Bi%20Gonah.mp3',
  ),
  GolhaTrack(
    id: 'radio_iran_37_cd4_02',
    title: 'عارف — شهر سکوت',
    modeOrAvaz: '۳۷ سال رادیو ایران • آواز',
    categoryTag: 'آواز',
    albumName: '۳۷ سال رادیو ایران — CD 4',
    singers: ['عارف'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/02%20-%20Aref%20-%20Shahre%20Sokoot.mp3',
  ),
  GolhaTrack(
    id: 'radio_iran_37_cd4_03',
    title: 'مهستی — آنکه دلم',
    modeOrAvaz: '۳۷ سال رادیو ایران • آواز',
    categoryTag: 'آواز',
    albumName: '۳۷ سال رادیو ایران — CD 4',
    singers: ['مهستی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/03%20-%20Mahasti%20-%20Anke%20Delam.mp3',
  ),
  GolhaTrack(
    id: 'radio_iran_37_cd4_04',
    title: 'وفایی — ستاره بخت',
    modeOrAvaz: '۳۷ سال رادیو ایران • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: '۳۷ سال رادیو ایران — CD 4',
    singers: ['وفایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/04%20-%20Vafayi%20-%20Setareye%20Bakht.mp3',
  ),
  GolhaTrack(
    id: 'radio_iran_37_cd4_05',
    title: 'گیتی — تعبیر',
    modeOrAvaz: '۳۷ سال رادیو ایران • آواز',
    categoryTag: 'آواز',
    albumName: '۳۷ سال رادیو ایران — CD 4',
    singers: ['گیتی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/05%20-%20Giti%20-%20Taebir.mp3',
  ),
  GolhaTrack(
    id: 'radio_iran_37_cd4_06',
    title: 'شجریان — چشم نرگس',
    modeOrAvaz: '۳۷ سال رادیو ایران • آواز',
    categoryTag: 'آواز',
    albumName: '۳۷ سال رادیو ایران — CD 4',
    singers: ['شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/06%20-%20Shajarian%20-%20Chashme%20Narges.mp3',
  ),
  GolhaTrack(
    id: 'radio_iran_37_cd4_07',
    title: 'هایده — آزاده',
    modeOrAvaz: '۳۷ سال رادیو ایران • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: '۳۷ سال رادیو ایران — CD 4',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/07%20-%20Hayede%20-%20Azadeh.mp3',
  ),
  GolhaTrack(
    id: 'radio_iran_37_cd4_08',
    title: 'نادر گلچین — مرغ سحر',
    modeOrAvaz: '۳۷ سال رادیو ایران • آواز',
    categoryTag: 'آواز',
    albumName: '۳۷ سال رادیو ایران — CD 4',
    singers: ['نادر گلچین'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_radioIran37Cd4Base/08%20-%20Nader%20Golchin%20-%20Morghe%20Sahar.mp3',
  ),
  GolhaTrack(
    id: 'marzieh_01',
    title: 'قطعه اول — آواز و موسیقی سنتی (مرضیه)',
    modeOrAvaz: 'آواز سنتی • مرضیه',
    categoryTag: 'آواز',
    albumName: 'مجموعه مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/Track%20%201.mp3',
  ),
  GolhaTrack(
    id: 'marzieh_02',
    title: 'قطعه دوم — آواز و موسیقی سنتی (مرضیه)',
    modeOrAvaz: 'آواز سنتی • مرضیه',
    categoryTag: 'آواز',
    albumName: 'مجموعه مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/Track%20%202.mp3',
  ),
  GolhaTrack(
    id: 'marzieh_03',
    title: 'قطعه سوم — آواز و موسیقی سنتی (مرضیه)',
    modeOrAvaz: 'آواز سنتی • مرضیه',
    categoryTag: 'آواز',
    albumName: 'مجموعه مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/Track%20%203.mp3',
  ),
  GolhaTrack(
    id: 'marzieh_04',
    title: 'قطعه چهارم — آواز و موسیقی سنتی (مرضیه)',
    modeOrAvaz: 'آواز سنتی • مرضیه',
    categoryTag: 'آواز',
    albumName: 'مجموعه مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/Track%20%204.mp3',
  ),
  GolhaTrack(
    id: 'marzieh_05',
    title: 'قطعه پنجم — آواز و موسیقی سنتی (مرضیه)',
    modeOrAvaz: 'آواز سنتی • مرضیه',
    categoryTag: 'آواز',
    albumName: 'مجموعه مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/Track%20%205.mp3',
  ),
  GolhaTrack(
    id: 'marzieh_06',
    title: 'قطعه ششم — آواز و موسیقی سنتی (مرضیه)',
    modeOrAvaz: 'آواز سنتی • مرضیه',
    categoryTag: 'آواز',
    albumName: 'مجموعه مرضیه',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_marziehArchiveBase/Track%20%206.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_7_01',
    title: 'عزیز بنشین به کنارم — سیما بینا',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['سیما بینا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_7_02',
    title: 'به کنارم بنشین — دلکش',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['دلکش'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_7_03',
    title: 'موسم گل — هنگامه اخوان',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['هنگامه اخوان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_7_04',
    title: 'تنها تو بمان — پریسا',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['پریسا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_7_05',
    title: 'امشب شب مهتابه — سیما مافیها',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['سیما مافیها'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track05.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_7_06',
    title: 'اشک من هویدا شد — مرضیه',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['مرضیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track06.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_7_07',
    title: 'سوزان — سیمین غانم',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['سیمین غانم'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track07.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_7_08',
    title: 'فروغ وفا — رامش',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['رامش'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track08.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_7_09',
    title: 'شمع سوزان — عهدیه',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track09.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_7_10',
    title: 'نم‌نم بارونه امشب — فرشته',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['فرشته'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track10.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_7_11',
    title: 'عاشقه — گیتی',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۷ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۷',
    singers: ['گیتی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears7ArchiveBase/Track11.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_8_01',
    title: 'حسن گل نراقی — مرا ببوس',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['حسن گل نراقی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_8_02',
    title: 'جمشید شیبانی — سیمین بری',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['جمشید شیبانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_8_03',
    title: 'حسن گل نراقی — ستاره مرد',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['حسن گل نراقی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_8_04',
    title: 'عباس مهرپویا — مرگ قو',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['عباس مهرپویا'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_8_05',
    title: 'محمد نوری — آرزوها',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['محمد نوری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track05.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_8_06',
    title: 'ویگن — مهتاب',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['ویگن'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track06.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_8_07',
    title: 'منوچهر سخایی — نامزدی',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['منوچهر سخایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track07.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_8_08',
    title: 'روانبخش — بدگمان',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['روانبخش'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track08.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_8_09',
    title: 'آرتوش — سنگ قبر آرزو',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['آرتوش'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track09.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_8_10',
    title: 'عارف — دریاچه نور',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['عارف'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track10.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_8_11',
    title: 'ستار — همسفر',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track11.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_8_12',
    title: 'داریوش — رهگذار عمر',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['داریوش'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track12.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_8_13',
    title: 'فرامرز اصلانی — آهوی وحشی',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['فرامرز اصلانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track13.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_8_14',
    title: 'فریدون فروغی — نیاز',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['فریدون فروغی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track14.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_8_15',
    title: 'عماد رام — فرنگیس',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['عماد رام'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track15.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_8_16',
    title: 'کوروش یغمایی — گل یخ',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۸ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۸',
    singers: ['کوروش یغمایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears8ArchiveBase/Track16.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_1_01',
    title: 'شد خزان — جواد بدیع‌زاده',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱',
    singers: ['جواد بدیع‌زاده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears1ArchiveBase/Track1.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_1_02',
    title: 'آتش دل — جلال تاج اصفهانی',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱',
    singers: ['جلال تاج اصفهانی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears1ArchiveBase/Track2.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_1_03',
    title: 'زهره — داریوش رفیعی',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱',
    singers: ['داریوش رفیعی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears1ArchiveBase/Track3.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_1_04',
    title: 'الهه ناز — غلامحسین بنان',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۱',
    singers: ['غلامحسین بنان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears1ArchiveBase/Track4.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_1_05',
    title: 'سرگشته — حسین قوامی',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱',
    singers: ['حسین قوامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears1ArchiveBase/Track5.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_1_06',
    title: 'نمیدونی — عبدالعلی وزیری',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱',
    singers: ['عبدالعلی وزیری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears1ArchiveBase/Track6.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_1_07',
    title: 'زندگی — عبدالوهاب شهیدی',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱',
    singers: ['عبدالوهاب شهیدی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears1ArchiveBase/Track7.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_1_08',
    title: 'مرغ شباهنگ — محمود محمودی خوانساری',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱',
    singers: ['محمود محمودی خوانساری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears1ArchiveBase/Track8.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_1_09',
    title: 'شبگرد — کوروس سرهنگ‌زاده',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱',
    singers: ['کوروس سرهنگ‌زاده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears1ArchiveBase/Track9.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_1_10',
    title: 'مرغ سحر — محمدرضا شجریان',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۱',
    singers: ['محمدرضا شجریان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears1ArchiveBase/Track10.mp3',
  ),
  GolhaTrack(
    id: 'hayedeh_satar_01',
    title: 'منم آن‌که برای تو می‌میرم (۰۵:۲۴)',
    modeOrAvaz: 'هایده و ستار • آواز و تصنیف',
    categoryTag: 'گل‌ها',
    albumName: 'هایده و ستار',
    singers: ['هایده', 'ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        '$_hayedehSatarArchiveBase/01%20Manem%20Onkeh%20Baraye%20Toh%20Mimiram.mp3',
  ),
  GolhaTrack(
    id: 'hayedeh_satar_02',
    title: 'دکلمه ۱ (۰۱:۱۷)',
    modeOrAvaz: 'هایده و ستار • دکلمه',
    categoryTag: 'آواز',
    albumName: 'هایده و ستار',
    singers: ['هایده', 'ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/02-Deklameh.mp3',
  ),
  GolhaTrack(
    id: 'hayedeh_satar_03',
    title: 'دکلمه ۲ — سعدی (۰۱:۰۹)',
    modeOrAvaz: 'هایده و ستار • دکلمه',
    categoryTag: 'آواز',
    albumName: 'هایده و ستار',
    singers: ['هایده', 'ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/03-Deklameh%20(Sady).mp3',
  ),
  GolhaTrack(
    id: 'hayedeh_satar_04',
    title: 'هایده — کی رفته‌ای ز دل (۰۷:۰۵)',
    modeOrAvaz: 'هایده و ستار • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'هایده و ستار',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/04-Hayedeh%20-%20Key%20Rafteyi%20Ze%20Del.mp3',
  ),
  GolhaTrack(
    id: 'hayedeh_satar_05',
    title: 'ستار — کی رفته‌ای ز دل (۰۳:۵۴)',
    modeOrAvaz: 'هایده و ستار • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'هایده و ستار',
    singers: ['ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/05-Satar%20-%20Key%20Rafteyi%20Ze%20Del.mp3',
  ),
  GolhaTrack(
    id: 'hayedeh_satar_06',
    title: 'ستار — مینای شکسته (۰۳:۴۸)',
    modeOrAvaz: 'هایده و ستار • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'هایده و ستار',
    singers: ['ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/06-Satar%20Minaye%20Shekaste.mp3',
  ),
  GolhaTrack(
    id: 'hayedeh_satar_07',
    title: 'ستار — من اگر شکسته عهدام (۰۲:۴۵)',
    modeOrAvaz: 'هایده و ستار • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'هایده و ستار',
    singers: ['ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        '$_hayedehSatarArchiveBase/07-Satar%20-%20Man%20Agar%20Shekaste%20Ahdam.mp3',
  ),
  GolhaTrack(
    id: 'hayedeh_satar_08',
    title: 'دکلمه ۳ (۰۰:۳۵)',
    modeOrAvaz: 'هایده و ستار • دکلمه',
    categoryTag: 'آواز',
    albumName: 'هایده و ستار',
    singers: ['هایده', 'ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/08-Deklameh.mp3',
  ),
  GolhaTrack(
    id: 'hayedeh_satar_09',
    title: 'هایده — منم آن‌که برای تو می‌میره (۰۴:۴۹)',
    modeOrAvaz: 'هایده و ستار • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'هایده و ستار',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        '$_hayedehSatarArchiveBase/09-Hayedeh%20-%20Manam%20Anke%20Baraye%20To%20Mimireh.mp3',
  ),
  GolhaTrack(
    id: 'hayedeh_satar_10',
    title: 'هایده — حیف (۰۳:۵۶)',
    modeOrAvaz: 'هایده و ستار • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'هایده و ستار',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/10-Hayedeh%20-%20Heyf.mp3',
  ),
  GolhaTrack(
    id: 'hayedeh_satar_11',
    title: 'دکلمه ۴ (۰۰:۵۳)',
    modeOrAvaz: 'هایده و ستار • دکلمه',
    categoryTag: 'آواز',
    albumName: 'هایده و ستار',
    singers: ['هایده', 'ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/11-Deklameh.mp3',
  ),
  GolhaTrack(
    id: 'hayedeh_satar_12',
    title: 'همنوازی — چهار مضراب (۰۳:۲۷)',
    modeOrAvaz: 'هایده و ستار • همنوازی',
    categoryTag: 'آواز',
    albumName: 'هایده و ستار',
    singers: ['هایده', 'ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/12-Hamnavazi%20(4%20Mezrab).mp3',
  ),
  GolhaTrack(
    id: 'hayedeh_satar_13',
    title: 'ستار — کنون که... (۰۵:۳۸)',
    modeOrAvaz: 'هایده و ستار • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'هایده و ستار',
    singers: ['ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/13-Satar%20-%20Konoon%20Ke%20....mp3',
  ),
  GolhaTrack(
    id: 'hayedeh_satar_14',
    title: 'دکلمه ۵ (۰۱:۱۴)',
    modeOrAvaz: 'هایده و ستار • دکلمه',
    categoryTag: 'آواز',
    albumName: 'هایده و ستار',
    singers: ['هایده', 'ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/14-Deklameh.mp3',
  ),
  GolhaTrack(
    id: 'hayedeh_satar_15',
    title: 'ستار — آواز حجاز، ابوعطا (۰۱:۵۰)',
    modeOrAvaz: 'هایده و ستار • آواز',
    categoryTag: 'آواز',
    albumName: 'هایده و ستار',
    singers: ['ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        '$_hayedehSatarArchiveBase/15-Satar%20-%20Avaze%20Hejaz%20,%20Aboo%20Ata.mp3',
  ),
  GolhaTrack(
    id: 'hayedeh_satar_16',
    title: 'ستار — فغان چه شب‌ها (۰۳:۲۹)',
    modeOrAvaz: 'هایده و ستار • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'هایده و ستار',
    singers: ['ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/16-Satar%20-%20Foghan%20Che%20Shabha.mp3',
  ),
  GolhaTrack(
    id: 'hayedeh_satar_17',
    title: 'ستار — کاشکی یار نازی داشتم (۰۲:۳۸)',
    modeOrAvaz: 'هایده و ستار • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'هایده و ستار',
    singers: ['ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url:
        '$_hayedehSatarArchiveBase/17-Satar%20-%20Kashki%20Yare%20Nazi%20Dashtam.mp3',
  ),
  GolhaTrack(
    id: 'hayedeh_satar_18',
    title: 'دکلمه ۶ (۰۰:۴۹)',
    modeOrAvaz: 'هایده و ستار • دکلمه',
    categoryTag: 'آواز',
    albumName: 'هایده و ستار',
    singers: ['هایده', 'ستار'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/18-Deklameh.mp3',
  ),
  GolhaTrack(
    id: 'hayedeh_satar_19',
    title: 'هایده — رفتم (۰۶:۰۴)',
    modeOrAvaz: 'هایده و ستار • آواز',
    categoryTag: 'گل‌ها',
    albumName: 'هایده و ستار',
    singers: ['هایده'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_hayedehSatarArchiveBase/19-Hayedeh%20-%20Raftam.mp3',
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
  ..._fiftyYears3Tracks,
  ..._fiftyYears4Tracks,
  ..._fiftyYears5Tracks,
  ..._fiftyYears9Tracks,
  ..._fiftyYears10Tracks,
];
const List<String> _availableCategories = [
  'همه',
  'گل‌ها',
  'آواز',
  'دانلودشده',
];

class GolhaAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer _player = AudioPlayer();
  final Random _random = Random();
  List<GolhaTrack> playlist =
      List<GolhaTrack>.from(_autoOnlineTraditionalTracks);
  GolhaTrack? currentTrack;
  Map<String, String> localDownloads = {};
  StreamSubscription<ProcessingState>? _processingSub;
  StreamSubscription<Duration?>? _durationSub;
  bool _handlingCompletion = false;
  bool _skippingOnError = false;
  bool shuffleEnabled = false;
  double playbackSpeed = 1.0;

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
            artist: '${track.modeOrAvaz} • ${track.albumName}',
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

  Future<void> setSpeedValue(double speed) async {
    playbackSpeed = speed;
    await _player.setSpeed(speed);
  }

  void updateActivePlaylist(List<GolhaTrack> tracks) {
    if (tracks.isNotEmpty) {
      playlist = List<GolhaTrack>.from(tracks);
    }
  }

  void updateLocalDownloads(Map<String, String> downloads) {
    localDownloads = Map<String, String>.from(downloads);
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
    final localPath = localDownloads[track.id];
    final hasLocalFile = localPath != null && File(localPath).existsSync();

    mediaItem.add(
      MediaItem(
        id: track.id,
        title: track.title,
        artist: hasLocalFile
            ? '${track.modeOrAvaz} • فایل دانلودشده'
            : '${track.modeOrAvaz} • ${track.description}',
        album: 'رادیو گلها',
      ),
    );

    AudioSource source;
    if (hasLocalFile) {
      source = AudioSource.file(localPath);
    } else {
      final parsed = Uri.tryParse(track.url.trim());
      if (parsed == null ||
          (parsed.scheme != 'http' && parsed.scheme != 'https')) {
        _showMessage('آدرس پخش قطعه «${track.title}» معتبر نیست.');
        return;
      }
      source = AudioSource.uri(parsed);
    }

    try {
      await _player.setAudioSource(source);
      if (playbackSpeed != 1.0) {
        await _player.setSpeed(playbackSpeed);
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('golha_last_track_id', track.id);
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
      await playTrack(
        playlist[currentIndex + 1],
        errorChainCount: errorChainCount,
      );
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
  static const String _speedKey = 'golha_playback_speed';
  static const String _lastTrackKey = 'golha_last_track_id';

  final List<GolhaTrack> _tracks = _autoOnlineTraditionalTracks;
  final Set<String> _favoriteIds = <String>{};
  final Map<String, String> _downloadedPaths = <String, String>{};
  final Set<String> _downloadingIds = <String>{};
  final TextEditingController _searchController = TextEditingController();

  String _searchQuery = '';
  String _selectedCategory = 'همه';
  String _selectedAlbum = 'همه مجموعه‌ها';
  String _selectedSinger = 'همه خوانندگان';
  bool _onlyFavorites = false;
  bool _shuffle = false;
  double _playbackSpeed = 1.0;
  GolhaVisualizerTheme _visualizerTheme = GolhaVisualizerTheme.traditionalGold;
  Timer? _sleepTimer;
  int? _sleepMinutesRemaining;
  bool _autoStarted = false;

  @override
  void initState() {
    super.initState();
    _loadPrefsAndStartRadio();
  }

  List<String> _getAvailableAlbums() {
    final set = <String>{'همه مجموعه‌ها'};
    for (final t in _tracks) {
      if (t.albumName.trim().isNotEmpty) {
        set.add(t.albumName.trim());
      }
    }
    return set.toList();
  }

  List<String> _getAvailableSingers() {
    final set = <String>{};
    for (final t in _tracks) {
      for (final s in t.singers) {
        final clean = s.trim();
        if (clean.isNotEmpty) {
          set.add(clean);
        }
      }
    }
    final sorted = set.toList()..sort();
    return ['همه خوانندگان', ...sorted];
  }

  Future<Directory> _getDownloadsDirectory() async {
    final baseDir = await getApplicationDocumentsDirectory();
    final dlDir = Directory('${baseDir.path}/golha_downloads');
    if (!await dlDir.exists()) {
      await dlDir.create(recursive: true);
    }
    return dlDir;
  }

  Future<void> _syncDownloadedFiles() async {
    try {
      final dlDir = await _getDownloadsDirectory();
      final nextMap = <String, String>{};
      for (final t in _tracks) {
        final file = File('${dlDir.path}/${t.id}.mp3');
        if (await file.exists() && await file.length() > 1024) {
          nextMap[t.id] = file.path;
        }
      }
      if (mounted) {
        setState(() {
          _downloadedPaths
            ..clear()
            ..addAll(nextMap);
        });
      }
      (_audioHandler as GolhaAudioHandler).updateLocalDownloads(nextMap);
    } catch (_) {}
  }

  Future<void> _downloadOrManageTrack(GolhaTrack track) async {
    if (_downloadingIds.contains(track.id)) return;

    final existingPath = _downloadedPaths[track.id];
    if (existingPath != null && File(existingPath).existsSync()) {
      _showDownloadedTrackOptions(track, existingPath);
      return;
    }

    setState(() => _downloadingIds.add(track.id));
    _showMessage('در حال دانلود «${track.title}»...');

    try {
      final uri = Uri.parse(track.url.trim());
      final response = await http.get(uri).timeout(const Duration(seconds: 60));
      if (response.statusCode != 200 || response.bodyBytes.length < 1024) {
        throw Exception('Bad response');
      }
      final dlDir = await _getDownloadsDirectory();
      final outFile = File('${dlDir.path}/${track.id}.mp3');
      await outFile.writeAsBytes(response.bodyBytes, flush: true);

      if (!mounted) return;
      setState(() {
        _downloadingIds.remove(track.id);
        _downloadedPaths[track.id] = outFile.path;
      });
      (_audioHandler as GolhaAudioHandler).updateLocalDownloads(_downloadedPaths);
      _showMessage('«${track.title}» با موفقیت دانلود شد.');
    } catch (_) {
      if (!mounted) return;
      setState(() => _downloadingIds.remove(track.id));
      _showMessage('دانلود «${track.title}» ناموفق بود؛ دوباره تلاش کنید.');
    }
  }

  void _showDownloadedTrackOptions(GolhaTrack track, String filePath) {
    showModalBottomSheet<void>(
      context: _messengerKey.currentContext ?? context,
      backgroundColor: const Color(0xFF042928),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFFE5B84B),
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    leading: const Icon(
                      Icons.offline_pin,
                      color: Color(0xFF34D399),
                    ),
                    title: const Text(
                      'پخش فایل دانلودشده (آفلاین)',
                      style: TextStyle(color: Colors.white),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      (_audioHandler as GolhaAudioHandler)
                          .playTrack(track, autoPlay: true);
                    },
                  ),
                  ListTile(
                    leading: const Icon(
                      Icons.delete_outline,
                      color: Colors.redAccent,
                    ),
                    title: const Text(
                      'حذف فایل دانلودشده',
                      style: TextStyle(color: Colors.redAccent),
                    ),
                    onTap: () async {
                      Navigator.pop(ctx);
                      try {
                        final f = File(filePath);
                        if (await f.exists()) {
                          await f.delete();
                        }
                      } catch (_) {}
                      if (mounted) {
                        setState(() => _downloadedPaths.remove(track.id));
                        (_audioHandler as GolhaAudioHandler)
                            .updateLocalDownloads(_downloadedPaths);
                        _showMessage('فایل دانلودشده حذف شد.');
                      }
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

  Future<void> _loadPrefsAndStartRadio() async {
    final prefs = await SharedPreferences.getInstance();
    final savedFavs = prefs.getStringList(_favoritesKey) ?? const <String>[];
    final savedThemeName = prefs.getString(_visualizerThemeKey) ??
        GolhaVisualizerTheme.traditionalGold.name;
    final savedSpeed = prefs.getDouble(_speedKey) ?? 1.0;
    final lastTrackId = prefs.getString(_lastTrackKey);
    final loadedTheme = GolhaVisualizerTheme.values.firstWhere(
      (e) => e.name == savedThemeName,
      orElse: () => GolhaVisualizerTheme.traditionalGold,
    );

    final handler = _audioHandler as GolhaAudioHandler;
    await handler.setSpeedValue(savedSpeed);
    await _syncDownloadedFiles();

    if (mounted) {
      setState(() {
        _favoriteIds
          ..clear()
          ..addAll(savedFavs);
        _visualizerTheme = loadedTheme;
        _playbackSpeed = savedSpeed;
      });
    }

    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (mounted && !_autoStarted && _tracks.isNotEmpty) {
      _autoStarted = true;
      final startTrack = _tracks.firstWhere(
        (t) => t.id == lastTrackId,
        orElse: () => _tracks.first,
      );
      await handler.playTrack(startTrack, autoPlay: true);
    }
  }

  List<GolhaTrack> _computeVisibleTracks() {
    final q = _normalizePersian(_searchQuery);
    return _tracks.where((t) {
      final favOk = !_onlyFavorites || _favoriteIds.contains(t.id);
      final catOk = switch (_selectedCategory) {
        'همه' => true,
        'دانلودشده' => _downloadedPaths.containsKey(t.id),
        _ => t.categoryTag == _selectedCategory,
      };
      final albumOk =
          _selectedAlbum == 'همه مجموعه‌ها' || t.albumName == _selectedAlbum;
      final singerOk = _selectedSinger == 'همه خوانندگان' ||
          t.singers.any(
              (s) => _normalizePersian(s) == _normalizePersian(_selectedSinger));

      final searchOk = q.isEmpty ||
          _normalizePersian(t.title).contains(q) ||
          _normalizePersian(t.modeOrAvaz).contains(q) ||
          _normalizePersian(t.albumName).contains(q) ||
          t.singers.any((s) => _normalizePersian(s).contains(q));

      return favOk && catOk && albumOk && singerOk && searchOk;
    }).toList();
  }

  void _syncPlaylistWithCurrentFilter(List<GolhaTrack> visible) {
    (_audioHandler as GolhaAudioHandler).updateActivePlaylist(
      visible.isNotEmpty ? visible : _tracks,
    );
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

  Future<void> _cyclePlaybackSpeed() async {
    final next = switch (_playbackSpeed) {
      1.0 => 1.15,
      1.15 => 0.85,
      _ => 1.0,
    };
    setState(() => _playbackSpeed = next);
    await (_audioHandler as GolhaAudioHandler).setSpeedValue(next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_speedKey, next);
    _showMessage('سرعت پخش: ${next}x');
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
                      leading: const Icon(
                        Icons.bedtime_outlined,
                        color: Color(0xFFE5B84B),
                      ),
                      title: Text(
                        '$mins دقیقه',
                        style: const TextStyle(color: Colors.white),
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        _setSleepTimer(mins);
                      },
                    ),
                  if (_sleepMinutesRemaining != null)
                    ListTile(
                      leading: const Icon(
                        Icons.cancel_outlined,
                        color: Colors.redAccent,
                      ),
                      title: const Text(
                        'لغو تایمر خواب',
                        style: TextStyle(color: Colors.redAccent),
                      ),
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
    _searchController.dispose();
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
                            color: Colors.white70,
                            fontSize: 10.5,
                          ),
                        ),
                        Text(
                          _formatDuration(total),
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 10.5,
                          ),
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

  Widget _buildSearchAndFiltersBar(List<GolhaTrack> currentVisible) {
    final albums = _getAvailableAlbums();
    final singers = _getAvailableSingers();
    final hasActiveFilter = _searchQuery.trim().isNotEmpty ||
        _selectedCategory != 'همه' ||
        _selectedAlbum != 'همه مجموعه‌ها' ||
        _selectedSinger != 'همه خوانندگان' ||
        _onlyFavorites;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _searchController,
          style: const TextStyle(color: Colors.white, fontSize: 13),
          decoration: InputDecoration(
            hintText: 'جستجو در نام قطعه، خواننده یا مجموعه...',
            hintStyle: const TextStyle(color: Colors.white54, fontSize: 12),
            prefixIcon: const Icon(Icons.search, color: Color(0xFFE5B84B)),
            suffixIcon: _searchQuery.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear, color: Colors.white70),
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _searchQuery = '');
                      _syncPlaylistWithCurrentFilter(_computeVisibleTracks());
                    },
                  )
                : null,
            filled: true,
            fillColor: const Color(0xFF0A4F4E),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Colors.white24),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFFE5B84B), width: 1.2),
            ),
          ),
          onChanged: (val) {
            setState(() => _searchQuery = val);
            _syncPlaylistWithCurrentFilter(_computeVisibleTracks());
          },
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _availableCategories.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (context, index) {
              final cat = _availableCategories[index];
              final selected = _selectedCategory == cat;
              final label = cat == 'دانلودشده'
                  ? 'دانلودشده (${_downloadedPaths.length})'
                  : cat;
              return ChoiceChip(
                label: Text(
                  label,
                  style: TextStyle(
                    color: selected ? const Color(0xFF042928) : Colors.white,
                    fontSize: 11.5,
                    fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
                selected: selected,
                selectedColor: const Color(0xFFE5B84B),
                backgroundColor: const Color(0xFF0A4F4E),
                side: BorderSide(
                  color: selected ? const Color(0xFFE5B84B) : Colors.white24,
                  width: 0.9,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
                onSelected: (_) {
                  setState(() => _selectedCategory = cat);
                  _syncPlaylistWithCurrentFilter(_computeVisibleTracks());
                },
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFF0A4F4E),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: _selectedSinger != 'همه خوانندگان'
                        ? const Color(0xFFE5B84B)
                        : Colors.white24,
                  ),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _selectedSinger,
                    isExpanded: true,
                    dropdownColor: const Color(0xFF042928),
                    icon: const Icon(
                      Icons.mic,
                      color: Color(0xFFE5B84B),
                      size: 16,
                    ),
                    style: const TextStyle(color: Colors.white, fontSize: 11.5),
                    items: singers
                        .map(
                          (s) => DropdownMenuItem<String>(
                            value: s,
                            child: Text(
                              s,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      if (val == null) return;
                      setState(() => _selectedSinger = val);
                      _syncPlaylistWithCurrentFilter(_computeVisibleTracks());
                    },
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFF0A4F4E),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: _selectedAlbum != 'همه مجموعه‌ها'
                        ? const Color(0xFFE5B84B)
                        : Colors.white24,
                  ),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _selectedAlbum,
                    isExpanded: true,
                    dropdownColor: const Color(0xFF042928),
                    icon: const Icon(
                      Icons.album,
                      color: Color(0xFFE5B84B),
                      size: 16,
                    ),
                    style: const TextStyle(color: Colors.white, fontSize: 11.5),
                    items: albums
                        .map(
                          (a) => DropdownMenuItem<String>(
                            value: a,
                            child: Text(
                              a,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      if (val == null) return;
                      setState(() => _selectedAlbum = val);
                      _syncPlaylistWithCurrentFilter(_computeVisibleTracks());
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
        if (hasActiveFilter)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'نتیجه فیلتر: ${currentVisible.length} قطعه',
                  style: const TextStyle(color: Colors.white70, fontSize: 11),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFE5B84B),
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: () {
                    _searchController.clear();
                    setState(() {
                      _searchQuery = '';
                      _selectedCategory = 'همه';
                      _selectedAlbum = 'همه مجموعه‌ها';
                      _selectedSinger = 'همه خوانندگان';
                      _onlyFavorites = false;
                    });
                    _syncPlaylistWithCurrentFilter(_tracks);
                  },
                  child: const Text(
                    'پاک کردن فیلترها',
                    style: TextStyle(fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildTrackCard(GolhaTrack track, int indexNumber) {
    final handler = _audioHandler as GolhaAudioHandler;
    final isFav = _favoriteIds.contains(track.id);
    final isDownloaded = _downloadedPaths.containsKey(track.id);
    final isDownloading = _downloadingIds.contains(track.id);

    return StreamBuilder<PlaybackState>(
      stream: handler.playbackState,
      builder: (context, snapshot) {
        final state = snapshot.data;
        final isPlaying = state?.playing ?? false;
        final isCurrentTrack = handler.currentTrack?.id == track.id;
        final isBuffering = isCurrentTrack &&
            (state?.processingState == AudioProcessingState.loading ||
                state?.processingState == AudioProcessingState.buffering);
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
              color: isCurrentTrack
                  ? const Color(0xFF0D5D5C)
                  : const Color(0xFF0A4F4E),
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
                      child: Center(
                        child: isBuffering
                            ? const SizedBox(
                                width: 17,
                                height: 17,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Color(0xFFE5B84B),
                                ),
                              )
                            : Text(
                                '$indexNumber',
                                style: const TextStyle(
                                  color: Color(0xFFE5B84B),
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12.5,
                                ),
                              ),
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
                                  horizontal: 6,
                                  vertical: 1.5,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF063B3A),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: const Color(0x55E5B84B),
                                    width: 0.7,
                                  ),
                                ),
                                child: Text(
                                  track.modeOrAvaz,
                                  style: const TextStyle(
                                    color: Color(0xFFE5B84B),
                                    fontSize: 9.5,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  isBuffering
                                      ? 'در حال اتصال و بافرینگ...'
                                      : (isDownloaded
                                          ? 'دانلودشده • ${track.albumName}'
                                          : track.albumName),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: isDownloaded
                                        ? const Color(0xFF34D399)
                                        : Colors.white70,
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    isDownloading
                        ? const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 6),
                            child: SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Color(0xFFE5B84B),
                              ),
                            ),
                          )
                        : IconButton(
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                            padding: EdgeInsets.zero,
                            tooltip: isDownloaded
                                ? 'دانلودشده (مدیریت فایل)'
                                : 'دانلود آهنگ',
                            icon: Icon(
                              isDownloaded
                                  ? Icons.download_done
                                  : Icons.download_for_offline_outlined,
                              color: isDownloaded
                                  ? const Color(0xFF34D399)
                                  : Colors.white70,
                              size: 20,
                            ),
                            onPressed: () => _downloadOrManageTrack(track),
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
        final isOffline = _downloadedPaths.containsKey(activeTrack.id);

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
                        Icon(
                          isOffline ? Icons.offline_pin : Icons.radio,
                          color: isOffline
                              ? const Color(0xFF34D399)
                              : const Color(0xFFE5B84B),
                          size: 18,
                        ),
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
                                '${activeTrack.modeOrAvaz} • ${_playbackSpeed}x${isOffline ? ' • آفلاین' : ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 9.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: _cyclePlaybackSpeed,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0A4F4E),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: _playbackSpeed != 1.0
                                    ? const Color(0xFFE5B84B)
                                    : Colors.white24,
                                width: 0.8,
                              ),
                            ),
                            child: Text(
                              '${_playbackSpeed}x',
                              style: const TextStyle(
                                color: Color(0xFFE5B84B),
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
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
                                minWidth: 26,
                                minHeight: 28,
                              ),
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
                          icon: const Icon(
                            Icons.skip_previous,
                            size: 18.5,
                            color: Color(0xFFE5B84B),
                          ),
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
                          icon: const Icon(
                            Icons.skip_next,
                            size: 18.5,
                            color: Color(0xFFE5B84B),
                          ),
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
    final visibleTracks = _computeVisibleTracks();
    final handler = _audioHandler as GolhaAudioHandler;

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
                  onPressed: () {
                    setState(() => _onlyFavorites = !_onlyFavorites);
                    _syncPlaylistWithCurrentFilter(_computeVisibleTracks());
                  },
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
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF0C5A58), Color(0xFF073E3D)],
                      begin: Alignment.topRight,
                      end: Alignment.bottomLeft,
                    ),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: const Color(0xFFE5B84B),
                      width: 1.2,
                    ),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.asset(
                              'assets/app_icon.png',
                              width: 62,
                              height: 62,
                              fit: BoxFit.cover,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'رادیو گلها — Golha',
                                  style: TextStyle(
                                    color: Color(0xFFE5B84B),
                                    fontSize: 17.5,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${_tracks.length} قطعه یکتا • ${_downloadedPaths.length} دانلودشده',
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFFE5B84B),
                                side: const BorderSide(
                                  color: Color(0x88E5B84B),
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              onPressed: () {
                                if (visibleTracks.isNotEmpty) {
                                  handler.updateActivePlaylist(visibleTracks);
                                  handler.playTrack(
                                    visibleTracks.first,
                                    autoPlay: true,
                                  );
                                }
                              },
                              icon: const Icon(
                                Icons.play_circle_fill,
                                size: 18,
                              ),
                              label: const Text(
                                'پخش این فهرست',
                                style: TextStyle(fontSize: 11.5),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF042928),
                              backgroundColor: const Color(0xFFE5B84B),
                              side: const BorderSide(
                                color: Color(0xFFE5B84B),
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                            onPressed: () {
                              if (visibleTracks.isNotEmpty) {
                                handler.updateActivePlaylist(visibleTracks);
                                if (!_shuffle) {
                                  setState(() => _shuffle = true);
                                  handler.setShuffle(true);
                                }
                                final idx =
                                    Random().nextInt(visibleTracks.length);
                                handler.playTrack(
                                  visibleTracks[idx],
                                  autoPlay: true,
                                );
                              }
                            },
                            icon: const Icon(Icons.shuffle, size: 17),
                            label: const Text(
                              'تصادفی',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                _buildSearchAndFiltersBar(visibleTracks),
                const SizedBox(height: 12),
                if (visibleTracks.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 28),
                    child: Center(
                      child: Text(
                        'قطعه‌ای با این جستجو یا فیلتر یافت نشد.',
                        style: TextStyle(color: Colors.white70),
                      ),
                    ),
                  )
                else
                  ...List.generate(
                    visibleTracks.length,
                    (i) => _buildTrackCard(visibleTracks[i], i + 1),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
