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

const String _fiftyYears10ArchiveBase =
    'https://dn710305.ca.archive.org/0/items/50sal.music10_201309';
const String _javadYasariArchiveBase =
    'https://archive.org/download/Javad_yasari';

// قطعات «پنجاه سال موسیقی ایرانی ۱۰» (50sal.music10_201309 — مطابق تصویر)
const List<GolhaTrack> _fiftyYears10Tracks = [
  GolhaTrack(
    id: 'fifty_years_10_01',
    title: 'جمال وفایی - تیروم تیروم (۰۵:۳۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['جمال وفایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track01.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_02',
    title: 'عهدیه - خاطر خواه (۰۳:۳۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['عهدیه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track02.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_03',
    title: 'نعمت الله آغاسی - مرو با دیگری (۰۳:۴۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['نعمت الله آغاسی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track03.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_04',
    title: 'سوسن - نمیشه (۰۴:۱۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['سوسن'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track04.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_05',
    title: 'علی نظری - نازی (۰۴:۱۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['علی نظری'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track05.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_06',
    title: 'روح پرور - تنگه دلت (۰۴:۵۸)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['روح پرور'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track06.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_07',
    title: 'داوود مقامی - وای عمرم سر اومد (۰۶:۴۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['داوود مقامی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track07.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_08',
    title: 'ایرج مهدیان - آسمون کبود (۰۴:۴۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['ایرج مهدیان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track08.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_09',
    title: 'گیتی - گل مریم (۰۴:۳۴)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['گیتی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track09.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_10',
    title: 'امیر رسایی - دستمال دستت (۰۳:۵۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['امیر رسایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track10.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_11',
    title: 'پوران - اشکم دونه دونه (۰۵:۱۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['پوران'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track11.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_12',
    title: 'منوچهر سخایی - کلاغا (۰۳:۳۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['منوچهر سخایی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track12.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_13',
    title: 'فیروزه - شاخه سنبل (۰۳:۴۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • گل‌ها',
    categoryTag: 'گل‌ها',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['فیروزه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track13.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_14',
    title: 'حسن شجاعی - میخونه (۰۳:۱۴)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['حسن شجاعی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track14.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_15',
    title: 'ایرج - الف - ب (۰۲:۵۶)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['ایرج'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track15.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_16',
    title: 'الهه - پاشنه طلا (۰۴:۲۴)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['الهه'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track16.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_17',
    title: 'تاجیک - نخلستان (۰۴:۰۲)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['تاجیک'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track17.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_18',
    title: 'قاسم جبلی - مریم (۰۴:۱۱)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['قاسم جبلی'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track18.mp3',
  ),
  GolhaTrack(
    id: 'fifty_years_10_19',
    title: 'حسین همدانیان - بابا کرم (۰۳:۱۹)',
    modeOrAvaz: 'پنجاه سال موسیقی ایرانی ۱۰ • آواز',
    categoryTag: 'آواز',
    albumName: 'پنجاه سال موسیقی ایرانی ۱۰',
    singers: ['حسین همدانیان'],
    description: 'پخش آنلاین موسیقی سنتی ایرانی',
    url: '$_fiftyYears10ArchiveBase/Track19.mp3',
  ),
];

// مجموعه جواد یساری (Javad_yasari — ۱۴ قطعه)
const List<GolhaTrack> _javadYasariTracks = [
  GolhaTrack(
    id: 'javad_yasari_01',
    title: 'جواد یساری — بت (۰۵:۴۰)',
    modeOrAvaz: 'جواد یساری • آواز',
    categoryTag: 'آواز',
    albumName: 'جواد یساری',
    singers: ['جواد یساری'],
    description: 'پخش آنلاین موسیقی سنتی و کوچه بازاری ایرانی',
    url: '$_javadYasariArchiveBase/01%20bot%20-%20Javad%20Yasari.mp3',
  ),
  GolhaTrack(
    id: 'javad_yasari_02',
    title: 'جواد یساری — بت ۲ (۰۵:۵۵)',
    modeOrAvaz: 'جواد یساری • آواز',
    categoryTag: 'آواز',
    albumName: 'جواد یساری',
    singers: ['جواد یساری'],
    description: 'پخش آنلاین موسیقی سنتی و کوچه بازاری ایرانی',
    url: '$_javadYasariArchiveBase/02%20bot%20-%20Javad%20Yasari.mp3',
  ),
  GolhaTrack(
    id: 'javad_yasari_03',
    title: 'جواد یساری — بچه‌ها (۰۵:۲۴)',
    modeOrAvaz: 'جواد یساری • آواز',
    categoryTag: 'آواز',
    albumName: 'جواد یساری',
    singers: ['جواد یساری'],
    description: 'پخش آنلاین موسیقی سنتی و کوچه بازاری ایرانی',
    url: '$_javadYasariArchiveBase/03%20bacheha%20-%20yasari.mp3',
  ),
  GolhaTrack(
    id: 'javad_yasari_04',
    title: 'جواد یساری — اسیر غم (۰۵:۰۳)',
    modeOrAvaz: 'جواد یساری • آواز',
    categoryTag: 'آواز',
    albumName: 'جواد یساری',
    singers: ['جواد یساری'],
    description: 'پخش آنلاین موسیقی سنتی و کوچه بازاری ایرانی',
    url: '$_javadYasariArchiveBase/04%20asir%20gham%20-%20yasari.mp3',
  ),
  GolhaTrack(
    id: 'javad_yasari_05',
    title: 'جواد یساری — سپیده‌دم (۰۵:۰۰)',
    modeOrAvaz: 'جواد یساری • آواز',
    categoryTag: 'آواز',
    albumName: 'جواد یساری',
    singers: ['جواد یساری'],
    description: 'پخش آنلاین موسیقی سنتی و کوچه بازاری ایرانی',
    url: '$_javadYasariArchiveBase/05%20sepideh%20dam%20-%20yasari.mp3',
  ),
  GolhaTrack(
    id: 'javad_yasari_06',
    title: 'جواد یساری — سپیده‌دم ۲ (۱۰:۳۴)',
    modeOrAvaz: 'جواد یساری • آواز',
    categoryTag: 'آواز',
    albumName: 'جواد یساری',
    singers: ['جواد یساری'],
    description: 'پخش آنلاین موسیقی سنتی و کوچه بازاری ایرانی',
    url: '$_javadYasariArchiveBase/06%20sepideh%20dam%20-%20yasari.mp3',
  ),
  GolhaTrack(
    id: 'javad_yasari_07',
    title: 'جواد یساری — اسیر غم ۲ (۰۶:۲۰)',
    modeOrAvaz: 'جواد یساری • آواز',
    categoryTag: 'آواز',
    albumName: 'جواد یساری',
    singers: ['جواد یساری'],
    description: 'پخش آنلاین موسیقی سنتی و کوچه بازاری ایرانی',
    url: '$_javadYasariArchiveBase/07%20asir%20gham%20-%20yasari.mp3',
  ),
  GolhaTrack(
    id: 'javad_yasari_08',
    title: 'جواد یساری — قطعه ۸ (۰۴:۵۷)',
    modeOrAvaz: 'جواد یساری • آواز',
    categoryTag: 'آواز',
    albumName: 'جواد یساری',
    singers: ['جواد یساری'],
    description: 'پخش آنلاین موسیقی سنتی و کوچه بازاری ایرانی',
    url: '$_javadYasariArchiveBase/08%20yasari08%20-%20yasari.mp3',
  ),
  GolhaTrack(
    id: 'javad_yasari_09',
    title: 'جواد یساری — هفت آسمان (۰۵:۰۱)',
    modeOrAvaz: 'جواد یساری • آواز',
    categoryTag: 'آواز',
    albumName: 'جواد یساری',
    singers: ['جواد یساری'],
    description: 'پخش آنلاین موسیقی سنتی و کوچه بازاری ایرانی',
    url: '$_javadYasariArchiveBase/09%207asemon%20-%20YASAAR.mp3',
  ),
  GolhaTrack(
    id: 'javad_yasari_10',
    title: 'جواد یساری — هفت آسمان ۲ (۰۶:۰۵)',
    modeOrAvaz: 'جواد یساری • آواز',
    categoryTag: 'آواز',
    albumName: 'جواد یساری',
    singers: ['جواد یساری'],
    description: 'پخش آنلاین موسیقی سنتی و کوچه بازاری ایرانی',
    url: '$_javadYasariArchiveBase/10%207asemon%20-%20YASAAR.mp3',
  ),
  GolhaTrack(
    id: 'javad_yasari_11',
    title: 'جواد یساری — اسیر غم ۳ (۰۷:۳۳)',
    modeOrAvaz: 'جواد یساری • آواز',
    categoryTag: 'آواز',
    albumName: 'جواد یساری',
    singers: ['جواد یساری'],
    description: 'پخش آنلاین موسیقی سنتی و کوچه بازاری ایرانی',
    url: '$_javadYasariArchiveBase/11%20asir%20gham%20-%20yasari.mp3',
  ),
  GolhaTrack(
    id: 'javad_yasari_12',
    title: 'جواد یساری — قطعه ۱۲ (۱۱:۱۴)',
    modeOrAvaz: 'جواد یساری • آواز',
    categoryTag: 'آواز',
    albumName: 'جواد یساری',
    singers: ['جواد یساری'],
    description: 'پخش آنلاین موسیقی سنتی و کوچه بازاری ایرانی',
    url: '$_javadYasariArchiveBase/12%208%20-%20TRACK.mp3',
  ),
  GolhaTrack(
    id: 'javad_yasari_13',
    title: 'جواد یساری — اسیر غم ۴ (۰۷:۲۸)',
    modeOrAvaz: 'جواد یساری • آواز',
    categoryTag: 'آواز',
    albumName: 'جواد یساری',
    singers: ['جواد یساری'],
    description: 'پخش آنلاین موسیقی سنتی و کوچه بازاری ایرانی',
    url: '$_javadYasariArchiveBase/13%20asir%20gham%20-%20yasari.mp3',
  ),
  GolhaTrack(
    id: 'javad_yasari_14',
    title: 'جواد یساری — اسیر غم ۵ (۰۶:۲۱)',
    modeOrAvaz: 'جواد یساری • آواز',
    categoryTag: 'آواز',
    albumName: 'جواد یساری',
    singers: ['جواد یساری'],
    description: 'پخش آنلاین موسیقی سنتی و کوچه بازاری ایرانی',
    url: '$_javadYasariArchiveBase/14%20asir%20gham%20-%20yasari.mp3',
  ),
];

const List<GolhaTrack> _activeTracks = [
  ..._fiftyYears10Tracks,
  ..._javadYasariTracks,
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
  List<GolhaTrack> playlist = List<GolhaTrack>.from(_activeTracks);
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

  final List<GolhaTrack> _tracks = _activeTracks;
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
                    title
