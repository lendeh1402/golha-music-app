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
    description: 'درآمد شور و تکنوا
