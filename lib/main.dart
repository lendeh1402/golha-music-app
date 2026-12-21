import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rxdart/rxdart.dart';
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
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:$mm:$ss';
  }
  return '$mm:$ss';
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

const List<GolhaTrack> _golhaRangarangPart1Tracks = [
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
];

const List<GolhaTrack> _golhaRangarangPart2Tracks = [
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
    modeOrAvaz: 'گل‌های رنگارنگ • ماهور',
    categoryTag: 'گل‌ها',
    albumName: 'گل‌های رنگارنگ و آوازها',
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
];

const List<GolhaTrack> _golhaRangarangPart3Tracks = [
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
];

const List<GolhaTrack> _golhaRangarangPart4Tracks = [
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
];

const List<GolhaTrack> _golhaRangarangPart5Tracks = [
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
];

const List<GolhaTrack> _golhaRangarangPart6Tracks = [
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

const List<GolhaTrack> _autoOnlineTraditionalTracks = [
  ..._golhaRangarangAzarTracks,
  ..._golhaRangarangPart1Tracks,
  ..._golhaRangarangPart2Tracks,
  ..._golhaRangarangPart3Tracks,
  ..._golhaRangarangPart4Tracks,
  ..._golhaRangarangPart5Tracks,
  ..._golhaRangarangPart6Tracks,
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
];

class GolhaAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer _player = AudioPlayer();
  List<GolhaTrack> _queueTracks = [];
  int _currentIndex = -1;
  bool _isStopping = false;
  bool _isLoadingTrack = false;
  String? _pendingTrackId;
  int _loadGeneration = 0;

  Timer? _sleepTimer;
  DateTime? _sleepDeadline;

  final BehaviorSubject<GolhaTrack?> currentTrackSubject =
      BehaviorSubject<GolhaTrack?>.seeded(null);
  final BehaviorSubject<List<GolhaTrack>> queueTracksSubject =
      BehaviorSubject<List<GolhaTrack>>.seeded(const []);
  final BehaviorSubject<Duration> positionSubject =
      BehaviorSubject<Duration>.seeded(Duration.zero);
  final BehaviorSubject<Duration?> durationSubject =
      BehaviorSubject<Duration?>.seeded(null);
  final BehaviorSubject<bool> isPlayingSubject =
      BehaviorSubject<bool>.seeded(false);
  final BehaviorSubject<bool> isBufferingSubject =
      BehaviorSubject<bool>.seeded(false);
  final BehaviorSubject<String?> errorMessageSubject =
      BehaviorSubject<String?>.seeded(null);
  final BehaviorSubject<Duration?> sleepRemainingSubject =
      BehaviorSubject<Duration?>.seeded(null);

  GolhaAudioHandler() {
    _initStreams();
  }

  void setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    _sleepTimer = null;

    if (duration == null || duration <= Duration.zero) {
      _sleepDeadline = null;
      sleepRemainingSubject.add(null);
      return;
    }

    _sleepDeadline = DateTime.now().add(duration);
    sleepRemainingSubject.add(duration);
    _showMessage('تایمر خواب روی ${duration.inMinutes} دقیقه تنظیم شد');

    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final deadline = _sleepDeadline;
      if (deadline == null) {
        timer.cancel();
        sleepRemainingSubject.add(null);
        return;
      }
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        timer.cancel();
        _sleepTimer = null;
        _sleepDeadline = null;
        sleepRemainingSubject.add(null);
        unawaited(pause());
        _showMessage('تایمر خواب به پایان رسید و پخش متوقف شد');
      } else {
        sleepRemainingSubject.add(remaining);
      }
    });
  }

  Future<File> _cacheFileForTrack(GolhaTrack track) async {
    final dir = await getTemporaryDirectory();
    final cacheDir = Directory('${dir.path}/golha_audio_cache');
    if (!await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }
    final safeId = track.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return File('${cacheDir.path}/$safeId.mp3');
  }

  Future<File?> _downloadTrackToCache(
    GolhaTrack track, {
    bool showProgressMessage = false,
  }) async {
    final targetFile = await _cacheFileForTrack(track);
    if (await targetFile.exists() && await targetFile.length() > 1024) {
      return targetFile;
    }
    if (showProgressMessage) {
      _showMessage('در حال دریافت و پایدارسازی فایل صوتی...');
    }
    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.parse(track.url));
      request.headers['User-Agent'] = 'Mozilla/5.0 GolhaMusicApp/1.0';
      final response = await client.send(request).timeout(
            const Duration(seconds: 25),
          );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }
      final tempFile = File('${targetFile.path}.part');
      final sink = tempFile.openWrite();
      await response.stream.pipe(sink);
      await sink.flush();
      await sink.close();
      if (await tempFile.exists() && await tempFile.length() > 1024) {
        if (await targetFile.exists()) {
          await targetFile.delete();
        }
        await tempFile.rename(targetFile.path);
        return targetFile;
      }
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  void _initStreams() {
    _player.positionStream.listen((pos) {
      positionSubject.add(pos);
      _updatePlaybackState();
    });

    _player.durationStream.listen((dur) {
      durationSubject.add(dur);
      _updateMediaItem();
    });

    _player.playerStateStream.listen((state) {
      final playing = state.playing;
      final processing = state.processingState;
      final loadingOrBuffering = _isLoadingTrack ||
          processing == ProcessingState.loading ||
          processing == ProcessingState.buffering;

      isPlayingSubject.add(playing);
      isBufferingSubject.add(loadingOrBuffering);
      _updatePlaybackState();

      if (processing == ProcessingState.completed && !_isStopping) {
        unawaited(skipToNext());
      }
    });
  }

  MediaItem _toMediaItem(GolhaTrack track, {Duration? duration}) {
    return MediaItem(
      id: track.id,
      title: track.title,
      artist: track.singers.isNotEmpty
          ? track.singers.join('، ')
          : track.modeOrAvaz,
      album: track.albumName,
      duration: duration,
    );
  }

  void _updateMediaItem() {
    if (_currentIndex < 0 || _currentIndex >= _queueTracks.length) return;
    final track = _queueTracks[_currentIndex];
    mediaItem.add(_toMediaItem(track, duration: _player.duration));
  }

  AudioProcessingState _mapProcessingState(ProcessingState state) {
    if (_isLoadingTrack) return AudioProcessingState.loading;
    switch (state) {
      case ProcessingState.idle:
        return AudioProcessingState.idle;
      case ProcessingState.loading:
        return AudioProcessingState.loading;
      case ProcessingState.buffering:
        return AudioProcessingState.buffering;
      case ProcessingState.ready:
        return AudioProcessingState.ready;
      case ProcessingState.completed:
        return AudioProcessingState.completed;
    }
  }

  void _updatePlaybackState() {
    final state = _player.playerState;
    final controls = <MediaControl>[
      MediaControl.skipToPrevious,
      state.playing ? MediaControl.pause : MediaControl.play,
      MediaControl.skipToNext,
      MediaControl.stop,
    ];

    playbackState.add(
      PlaybackState(
        controls: controls,
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: _mapProcessingState(state.processingState),
        playing: state.playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: _currentIndex >= 0 ? _currentIndex : null,
      ),
    );
  }

  Future<void> playQueue(List<GolhaTrack> tracks, {int initialIndex = 0}) async {
    if (tracks.isEmpty) return;
    _queueTracks = List<GolhaTrack>.from(tracks);
    queueTracksSubject.add(List<GolhaTrack>.unmodifiable(_queueTracks));
    queue.add(
      _queueTracks.map((t) => _toMediaItem(t)).toList(growable: false),
    );
    final safeIndex = initialIndex.clamp(0, _queueTracks.length - 1);
    await _playAtIndex(safeIndex);
  }

  Future<void> _playAtIndex(int index) async {
    if (index < 0 || index >= _queueTracks.length) return;
    final track = _queueTracks[index];
    final generation = ++_loadGeneration;

    _isStopping = false;
    _isLoadingTrack = true;
    _pendingTrackId = track.id;
    _currentIndex = index;

    errorMessageSubject.add(null);
    currentTrackSubject.add(track);
    positionSubject.add(Duration.zero);
    durationSubject.add(null);
    isBufferingSubject.add(true);
    mediaItem.add(_toMediaItem(track));
    _updatePlaybackState();

    try {
      final cachedFile = await _cacheFileForTrack(track);
      final hasCache =
          await cachedFile.exists() && await cachedFile.length() > 1024;

      if (hasCache) {
        await _player.setAudioSource(AudioSource.file(cachedFile.path));
      } else {
        await _player.setAudioSource(
          AudioSource.uri(
            Uri.parse(track.url),
            headers: const {'User-Agent': 'Mozilla/5.0 GolhaMusicApp/1.0'},
          ),
        );
      }

      if (generation != _loadGeneration) return;

      _isLoadingTrack = false;
      _pendingTrackId = null;
      durationSubject.add(_player.duration);
      _updateMediaItem();
      _updatePlaybackState();

      await _player.play();

      if (!hasCache) {
        unawaited(_downloadTrackToCache(track));
      }
    } catch (_) {
      if (generation != _loadGeneration) return;
      final downloaded = await _downloadTrackToCache(
        track,
        showProgressMessage: true,
      );
      if (generation != _loadGeneration) return;

      if (downloaded != null) {
        try {
          await _player.setAudioSource(AudioSource.file(downloaded.path));
          if (generation != _loadGeneration) return;
          _isLoadingTrack = false;
          _pendingTrackId = null;
          durationSubject.add(_player.duration);
          _updateMediaItem();
          _updatePlaybackState();
          await _player.play();
          return;
        } catch (_) {}
      }

      _isLoadingTrack = false;
      _pendingTrackId = null;
      isBufferingSubject.add(false);
      isPlayingSubject.add(false);
      const msg = 'خطا در پخش این قطعه یا عدم دسترسی به سرور آرشیو';
      errorMessageSubject.add(msg);
      _updatePlaybackState();
      _showMessage(msg);
    }
  }

  Future<bool> ensureTrackCached(GolhaTrack track) async {
    final file = await _downloadTrackToCache(track);
    return file != null;
  }

  Future<bool> isTrackCached(GolhaTrack track) async {
    final file = await _cacheFileForTrack(track);
    return await file.exists() && await file.length() > 1024;
  }

  @override
  Future<void> play() async {
    if (_queueTracks.isEmpty) return;
    if (_currentIndex < 0) {
      await _playAtIndex(0);
      return;
    }
    final activeTrack = _queueTracks[_currentIndex];
    if (_isLoadingTrack && _pendingTrackId == activeTrack.id) {
      return;
    }
    _isStopping = false;
    errorMessageSubject.add(null);
    try {
      if (_player.processingState == ProcessingState.idle) {
        await _playAtIndex(_currentIndex);
      } else {
        await _player.play();
      }
    } catch (_) {
      await _playAtIndex(_currentIndex);
    }
  }

  @override
  Future<void> pause() async {
    await _player.pause();
    _updatePlaybackState();
  }

  @override
  Future<void> seek(Duration position) async {
    await _player.seek(position);
    _updatePlaybackState();
  }

  @override
  Future<void> skipToNext() async {
    if (_queueTracks.isEmpty) return;
    final nextIndex = (_currentIndex + 1) % _queueTracks.length;
    await _playAtIndex(nextIndex);
  }

  @override
  Future<void> skipToPrevious() async {
    if (_queueTracks.isEmpty) return;
    if (_player.position.inSeconds > 4) {
      await seek(Duration.zero);
      return;
    }
    final prevIndex =
        (_currentIndex - 1 + _queueTracks.length) % _queueTracks.length;
    await _playAtIndex(prevIndex);
  }

  @override
  Future<void> stop() async {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepDeadline = null;
    sleepRemainingSubject.add(null);
    _loadGeneration++;
    _isStopping = true;
    _isLoadingTrack = false;
    _pendingTrackId = null;
    await _player.stop();
    isPlayingSubject.add(false);
    isBufferingSubject.add(false);
    positionSubject.add(Duration.zero);
    _updatePlaybackState();
    await super.stop();
  }
}

class GolhaApp extends StatelessWidget {
  const GolhaApp({super.key});

  @override
  Widget build(BuildContext context) {
    const bgDark = Color(0xFF0B1117);
    const surfaceDark = Color(0xFF121B24);
    const gold = Color(0xFFE5B84B);
    const emerald = Color(0xFF10B981);

    const colorScheme = ColorScheme.dark(
      primary: gold,
      secondary: emerald,
      surface: surfaceDark,
      onPrimary: Color(0xFF1A1405),
      onSecondary: Color(0xFF042016),
      onSurface: Color(0xFFF3F4F6),
    );

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: _messengerKey,
      title: 'آرشیو موسیقی گل‌ها',
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: colorScheme,
        scaffoldBackgroundColor: bgDark,
        cardColor: surfaceDark,
        appBarTheme: const AppBarTheme(
          backgroundColor: bgDark,
          foregroundColor: Color(0xFFF9FAFB),
          elevation: 0,
          centerTitle: true,
        ),
      ),
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const GolhaHomeScreen(),
    );
  }
}

class GolhaHomeScreen extends StatefulWidget {
  const GolhaHomeScreen({super.key});

  @override
  State<GolhaHomeScreen> createState() => _GolhaHomeScreenState();
}

class _GolhaHomeScreenState extends State<GolhaHomeScreen> {
  static const String _favoritesKey = 'golha_favorites_v1';
  static const String _visualizerThemeKey = 'golha_visualizer_theme_v1';

  final GolhaAudioHandler _handler = _audioHandler as GolhaAudioHandler;
  final TextEditingController _searchController = TextEditingController();

  List<GolhaTrack> _allTracks = const [];
  Set<String> _favoriteIds = <String>{};
  GolhaVisualizerTheme _visualizerTheme = GolhaVisualizerTheme.traditionalGold;
  String _selectedCategory = 'همه';
  String _selectedAlbum = 'همه آلبوم‌ها';
  String _searchQuery = '';
  bool _isLoadingCatalog = true;
  bool _onlyFavorites = false;
  final Set<String> _cachingIds = <String>{};
  final Set<String> _cachedIds = <String>{};

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      setState(() {
        _searchQuery = _searchController.text.trim();
      });
    });
    unawaited(_loadInitialData());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    final prefs = await SharedPreferences.getInstance();
    final savedFavs = prefs.getStringList(_favoritesKey) ?? const [];
    final savedThemeIndex = prefs.getInt(_visualizerThemeKey) ?? 0;
    final safeThemeIndex =
        savedThemeIndex.clamp(0, GolhaVisualizerTheme.values.length - 1);

    final merged = <GolhaTrack>[];
    final seenUrls = <String>{};
    for (final track in _autoOnlineTraditionalTracks) {
      final key = track.url.trim().toLowerCase();
      if (seenUrls.add(key)) {
        merged.add(track);
      }
    }

    final cachedSet = <String>{};
    for (final track in merged) {
      if (await _handler.isTrackCached(track)) {
        cachedSet.add(track.id);
      }
    }

    if (!mounted) return;
    setState(() {
      _favoriteIds = savedFavs.toSet();
      _visualizerTheme = GolhaVisualizerTheme.values[safeThemeIndex];
      _allTracks = merged;
      _cachedIds
        ..clear()
        ..addAll(cachedSet);
      _isLoadingCatalog = false;
    });
  }

  Future<void> _toggleFavorite(GolhaTrack track) async {
    final next = Set<String>.from(_favoriteIds);
    final added = next.add(track.id);
    if (!added) {
      next.remove(track.id);
    }
    setState(() => _favoriteIds = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_favoritesKey, next.toList());
    _showMessage(
      added ? 'به علاقه‌مندی‌ها اضافه شد' : 'از علاقه‌مندی‌ها حذف شد',
    );
  }

  Future<void> _setVisualizerTheme(GolhaVisualizerTheme theme) async {
    setState(() => _visualizerTheme = theme);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_visualizerThemeKey, theme.index);
  }

  Future<void> _cacheTrack(GolhaTrack track) async {
    if (_cachingIds.contains(track.id)) return;
    setState(() => _cachingIds.add(track.id));
    final ok = await _handler.ensureTrackCached(track);
    if (!mounted) return;
    setState(() {
      _cachingIds.remove(track.id);
      if (ok) _cachedIds.add(track.id);
    });
    _showMessage(
      ok ? 'فایل صوتی برای پخش آفلاین ذخیره شد' : 'ذخیره آفلاین ناموفق بود',
    );
  }

  List<String> get _albumOptions {
    final albums = <String>{'همه آلبوم‌ها'};
    for (final t in _allTracks) {
      if (t.albumName.trim().isNotEmpty) {
        albums.add(t.albumName.trim());
      }
    }
    return albums.toList();
  }

  List<GolhaTrack> get _filteredTracks {
    final q = _normalizePersian(_searchQuery);
    return _allTracks.where((track) {
      if (_onlyFavorites && !_favoriteIds.contains(track.id)) {
        return false;
      }
      if (_selectedCategory != 'همه' && track.categoryTag != _selectedCategory) {
        return false;
      }
      if (_selectedAlbum != 'همه آلبوم‌ها' &&
          track.albumName != _selectedAlbum) {
        return false;
      }
      if (q.isEmpty) return true;

      final haystack = _normalizePersian(
        '${track.title} ${track.modeOrAvaz} ${track.albumName} ${track.singers.join(' ')}',
      );
      return haystack.contains(q);
    }).toList();
  }

  String _displayTitle(GolhaTrack track) {
    if (_looksLikeLatin(track.title)) {
      return '${track.albumName} — ${track.modeOrAvaz}';
    }
    return track.title;
  }

  void _showSleepTimerSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF0E161F),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              leading: Icon(Icons.bedtime, color: Color(0xFFE5B84B)),
              title: Text('تایمر خواب'),
              subtitle: Text('توقف خودکار پخش پس از پایان زمان'),
            ),
            for (final minutes in [15, 30, 45, 60, 90])
              ListTile(
                title: Text('$minutes دقیقه'),
                onTap: () {
                  _handler.setSleepTimer(Duration(minutes: minutes));
                  Navigator.pop(context);
                },
              ),
            ListTile(
              title: const Text('لغو تایمر خواب'),
              textColor: const Color(0xFFF43F5E),
              onTap: () {
                _handler.setSleepTimer(null);
                Navigator.pop(context);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _openFullPlayer(GolhaTrack track) {
    final tracks = _filteredTracks.isNotEmpty ? _filteredTracks : _allTracks;
    final index = tracks.indexWhere((t) => t.id == track.id);
    if (index >= 0) {
      unawaited(_handler.playQueue(tracks, initialIndex: index));
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0E161F),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => _FullPlayerSheet(
        handler: _handler,
        visualizerTheme: _visualizerTheme,
        onChangeVisualizerTheme: _setVisualizerTheme,
        favoriteIdsStreamSafe: () => _favoriteIds,
        onToggleFavorite: _toggleFavorite,
        displayTitle: _displayTitle,
        onOpenSleepTimer: _showSleepTimerSheet,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredTracks;
    const categories = ['همه', 'گل‌ها', 'آواز'];

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'آرشیو موسیقی گل‌ها',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          StreamBuilder<Duration?>(
            stream: _handler.sleepRemainingSubject.stream,
            builder: (context, snap) {
              final rem = snap.data;
              return IconButton(
                tooltip: rem == null
                    ? 'تایمر خواب'
                    : 'تایمر خواب: ${_formatDuration(rem)}',
                onPressed: _showSleepTimerSheet,
                icon: Icon(
                  Icons.bedtime,
                  color: rem != null ? const Color(0xFFE5B84B) : null,
                ),
              );
            },
          ),
          IconButton(
            tooltip: 'فقط علاقه‌مندی‌ها',
            onPressed: () => setState(() => _onlyFavorites = !_onlyFavorites),
            icon: Icon(
              _onlyFavorites ? Icons.favorite : Icons.favorite_border,
              color: _onlyFavorites ? const Color(0xFFF43F5E) : null,
            ),
          ),
          PopupMenuButton<GolhaVisualizerTheme>(
            tooltip: 'تم موج‌نما',
            icon: const Icon(Icons.graphic_eq),
            onSelected: (theme) => unawaited(_setVisualizerTheme(theme)),
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: GolhaVisualizerTheme.traditionalGold,
                child: Text('طلایی سنتی'),
              ),
              PopupMenuItem(
                value: GolhaVisualizerTheme.emeraldTurquoise,
                child: Text('زمردی فیروزه‌ای'),
              ),
              PopupMenuItem(
                value: GolhaVisualizerTheme.warmNight,
                child: Text('شب گرم'),
              ),
              PopupMenuItem(
                value: GolhaVisualizerTheme.off,
                child: Text('خاموش'),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'جستجو در برنامه، آواز، دستگاه یا خواننده...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchQuery.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () => _searchController.clear(),
                      ),
                filled: true,
                fillColor: const Color(0xFF141E29),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          SizedBox(
            height: 42,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              scrollDirection: Axis.horizontal,
              itemCount: categories.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final cat = categories[i];
                final selected = _selectedCategory == cat;
                return ChoiceChip(
                  label: Text(cat),
                  selected: selected,
                  onSelected: (_) => setState(() => _selectedCategory = cat),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: DropdownButtonFormField<String>(
              initialValue: _albumOptions.contains(_selectedAlbum)
                  ? _selectedAlbum
                  : 'همه آلبوم‌ها',
              isExpanded: true,
              decoration: InputDecoration(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                filled: true,
                fillColor: const Color(0xFF141E29),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
              items: _albumOptions
                  .map((a) => DropdownMenuItem(value: a, child: Text(a)))
                  .toList(),
              onChanged: (val) {
                if (val != null) setState(() => _selectedAlbum = val);
              },
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _isLoadingCatalog
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? const Center(child: Text('قطعه‌ای با این فیلتر یافت نشد'))
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: 112),
                        itemCount: filtered.length,
                        itemBuilder: (context, index) {
                          final track = filtered[index];
                          final isFav = _favoriteIds.contains(track.id);
                          final isCached = _cachedIds.contains(track.id);
                          final isCaching = _cachingIds.contains(track.id);

                          return StreamBuilder<GolhaTrack?>(
                            stream: _handler.currentTrackSubject.stream,
                            builder: (context, snap) {
                              final isCurrent = snap.data?.id == track.id;
                              return Card(
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 4,
                                ),
                                color: isCurrent
                                    ? const Color(0xFF1B2836)
                                    : const Color(0xFF121B24),
                                child: ListTile(
                                  onTap: () {
                                    unawaited(
                                      _handler.playQueue(
                                        filtered,
                                        initialIndex: index,
                                      ),
                                    );
                                  },
                                  leading: CircleAvatar(
                                    backgroundColor: isCurrent
                                        ? const Color(0xFFE5B84B)
                                        : const Color(0xFF1E2B38),
                                    child: Icon(
                                      isCurrent
                                          ? Icons.graphic_eq
                                          : Icons.music_note,
                                      color: isCurrent
                                          ? const Color(0xFF1A1405)
                                          : const Color(0xFFE5B84B),
                                    ),
                                  ),
                                  title: Text(
                                    _displayTitle(track),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 14),
                                  ),
                                  subtitle: Text(
                                    '${track.modeOrAvaz} • ${track.albumName}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFF9CA3AF),
                                    ),
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (isCaching)
                                        const SizedBox(
                                          width: 20,
                                          height: 20,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      else
                                        IconButton(
                                          tooltip: isCached
                                              ? 'ذخیره آفلاین شده'
                                              : 'ذخیره آفلاین',
                                          onPressed: () =>
                                              unawaited(_cacheTrack(track)),
                                          icon: Icon(
                                            isCached
                                                ? Icons.offline_pin
                                                : Icons.download_for_offline_outlined,
                                            color: isCached
                                                ? const Color(0xFF10B981)
                                                : null,
                                          ),
                                        ),
                                      IconButton(
                                        tooltip: 'علاقه‌مندی',
                                        onPressed: () =>
                                            unawaited(_toggleFavorite(track)),
                                        icon: Icon(
                                          isFav
                                              ? Icons.favorite
                                              : Icons.favorite_border,
                                          color: isFav
                                              ? const Color(0xFFF43F5E)
                                              : null,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          );
                        },
                      ),
          ),
        ],
      ),
      bottomNavigationBar: StreamBuilder<GolhaTrack?>(
        stream: _handler.currentTrackSubject.stream,
        builder: (context, snap) {
          final track = snap.data;
          if (track == null) return const SizedBox.shrink();

          return SafeArea(
            top: false,
            child: GestureDetector(
              onTap: () => _openFullPlayer(track),
              child: Container(
                margin: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFF172330),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: const Color(0xFFE5B84B).withValues(alpha: 0.35),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _displayTitle(track),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                track.modeOrAvaz,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF9CA3AF),
                                ),
                              ),
                            ],
                          ),
                        ),
                        StreamBuilder<bool>(
                          stream: _handler.isBufferingSubject.stream,
                          builder: (context, bufSnap) {
                            final buffering = bufSnap.data ?? false;
                            return StreamBuilder<bool>(
                              stream: _handler.isPlayingSubject.stream,
                              builder: (context, playSnap) {
                                final playing = playSnap.data ?? false;
                                if (buffering) {
                                  return const SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.2,
                                    ),
                                  );
                                }
                                return IconButton(
                                  onPressed: () {
                                    if (playing) {
                                      unawaited(_handler.pause());
                                    } else {
                                      unawaited(_handler.play());
                                    }
                                  },
                                  icon: Icon(
                                    playing
                                        ? Icons.pause_circle_filled
                                        : Icons.play_circle_filled,
                                    size: 34,
                                    color: const Color(0xFFE5B84B),
                                  ),
                                );
                              },
                            );
                          },
                        ),
                        IconButton(
                          onPressed: () => unawaited(_handler.skipToNext()),
                          icon: const Icon(Icons.skip_next),
                        ),
                      ],
                    ),
                    StreamBuilder<bool>(
                      stream: _handler.isPlayingSubject.stream,
                      builder: (context, playSnap) {
                        return GolhaLightVisualizer(
                          isPlaying: playSnap.data ?? false,
                          theme: _visualizerTheme,
                          barCount: 28,
                          height: 16,
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _FullPlayerSheet extends StatelessWidget {
  final GolhaAudioHandler handler;
  final GolhaVisualizerTheme visualizerTheme;
  final Future<void> Function(GolhaVisualizerTheme) onChangeVisualizerTheme;
  final Set<String> Function() favoriteIdsStreamSafe;
  final Future<void> Function(GolhaTrack) onToggleFavorite;
  final String Function(GolhaTrack) displayTitle;
  final VoidCallback onOpenSleepTimer;

  const _FullPlayerSheet({
    required this.handler,
    required this.visualizerTheme,
    required this.onChangeVisualizerTheme,
    required this.favoriteIdsStreamSafe,
    required this.onToggleFavorite,
    required this.displayTitle,
    required this.onOpenSleepTimer,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        MediaQuery.of(context).padding.bottom + 20,
      ),
      child: StreamBuilder<GolhaTrack?>(
        stream: handler.currentTrackSubject.stream,
        builder: (context, snap) {
          final track = snap.data;
          if (track == null) return const SizedBox.shrink();
          final isFav = favoriteIdsStreamSafe().contains(track.id);

          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                displayTitle(track),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '${track.modeOrAvaz} • ${track.albumName}',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: Color(0xFF9CA3AF)),
              ),
              const SizedBox(height: 20),
              StreamBuilder<bool>(
                stream: handler.isPlayingSubject.stream,
                builder: (context, playSnap) {
                  return GolhaLightVisualizer(
                    isPlaying: playSnap.data ?? false,
                    theme: visualizerTheme,
                    barCount: 36,
                    height: 44,
                  );
                },
              ),
              const SizedBox(height: 18),
              StreamBuilder<Duration>(
                stream: handler.positionSubject.stream,
                builder: (context, posSnap) {
                  final pos = posSnap.data ?? Duration.zero;
                  return StreamBuilder<Duration?>(
                    stream: handler.durationSubject.stream,
                    builder: (context, durSnap) {
                      final dur = durSnap.data ?? Duration.zero;
                      final maxMs = max(1, dur.inMilliseconds);
                      final curMs = pos.inMilliseconds.clamp(0, maxMs);
                      return Column(
                        children: [
                          Slider(
                            value: curMs.toDouble(),
                            max: maxMs.toDouble(),
                            onChanged: (v) => unawaited(
                              handler.seek(Duration(milliseconds: v.round())),
                            ),
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(_formatDuration(pos)),
                              Text(_formatDuration(dur)),
                            ],
                          ),
                        ],
                      );
                    },
                  );
                },
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    tooltip: 'علاقه‌مندی',
                    onPressed: () => unawaited(onToggleFavorite(track)),
                    icon: Icon(
                      isFav ? Icons.favorite : Icons.favorite_border,
                      color: isFav ? const Color(0xFFF43F5E) : null,
                    ),
                  ),
                  IconButton(
                    tooltip: 'قبلی',
                    onPressed: () => unawaited(handler.skipToPrevious()),
                    icon: const Icon(Icons.skip_previous, size: 34),
                  ),
                  StreamBuilder<bool>(
                    stream: handler.isPlayingSubject.stream,
                    builder: (context, playSnap) {
                      final playing = playSnap.data ?? false;
                      return IconButton(
                        tooltip: playing ? 'مکث' : 'پخش',
                        onPressed: () {
                          if (playing) {
                            unawaited(handler.pause());
                          } else {
                            unawaited(handler.play());
                          }
                        },
                        icon: Icon(
                          playing
                              ? Icons.pause_circle_filled
                              : Icons.play_circle_filled,
                          size: 62,
                          color: const Color(0xFFE5B84B),
                        ),
                      );
                    },
                  ),
                  IconButton(
                    tooltip: 'بعدی',
                    onPressed: () => unawaited(handler.skipToNext()),
                    icon: const Icon(Icons.skip_next, size: 34),
                  ),
                  StreamBuilder<Duration?>(
                    stream: handler.sleepRemainingSubject.stream,
                    builder: (context, snap) {
                      final rem = snap.data;
                      return IconButton(
                        tooltip: rem == null
                            ? 'تایمر خواب'
                            : 'تایمر خواب: ${_formatDuration(rem)}',
                        onPressed: onOpenSleepTimer,
                        icon: Icon(
                          Icons.bedtime,
                          color: rem != null ? const Color(0xFFE5B84B) : null,
                        ),
                      );
                    },
                  ),
                ],
              ),
              StreamBuilder<Duration?>(
                stream: handler.sleepRemainingSubject.stream,
                builder: (context, snap) {
                  final rem = snap.data;
                  if (rem == null) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Chip(
                      avatar: const Icon(Icons.bedtime, size: 18),
                      label: Text('تایمر خواب: ${_formatDuration(rem)}'),
                      onDeleted: () => handler.setSleepTimer(null),
                    ),
                  );
                },
              ),
            ],
          );
        },
      ),
    );
  }
}
