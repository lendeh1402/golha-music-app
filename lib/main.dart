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

// مجموعه «پنجاه سال موسیقی ایرانی ۱۰» (۱۹ قطعه مطابق تصویر جلد)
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

const List<GolhaTrack> _allCurrentTracks = [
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
  List<GolhaTrack> playlist = List<GolhaTrack>.from(_allCurrentTracks);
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

  final List<GolhaTrack> _tracks = _allCurrentTracks;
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
          t.singers
              .any((s) => _normalizePersian(s) == _normalizePersian(_selectedSinger));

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
