import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

void main() => runApp(const EditApp());

class EditApp extends StatelessWidget {
  const EditApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: const EditorPage(),
    );
  }
}

class VClip {
  final String path;
  final double duration;
  final bool hasAudio;
  double start;
  double end;
  double speed;
  int rotate;
  bool reverse;
  double volume;

  VClip(this.path, this.duration, this.hasAudio,
      {this.start = 0,
      double? end,
      this.speed = 1,
      this.rotate = 0,
      this.reverse = false,
      this.volume = 1})
      : end = end ?? duration;

  VClip copy() => VClip(path, duration, hasAudio,
      start: start,
      end: end,
      speed: speed,
      rotate: rotate,
      reverse: reverse,
      volume: volume);

  double get outDuration => (end - start) / speed;
}

class OverlayLayer {
  final String path;
  final String label;
  double x = 0.5;
  double y = 0.5;
  double scale = 1;
  OverlayLayer(this.path, this.label);
}

class EditorPage extends StatefulWidget {
  const EditorPage({super.key});

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> {
  final List<VClip> clips = [];
  int sel = 0;
  VideoPlayerController? vc;
  String? vcPath;

  String? music;
  double musicVol = 0.8;
  double origVol = 1.0;
  bool denoise = false;

  final List<OverlayLayer> layers = [];
  int selLayer = -1;

  String? chromaPath;
  String chromaColor = '0x00FF00';
  double chromaSim = 0.2;

  int preset = 0;
  double brightness = 0;
  double contrast = 1;
  double saturation = 1;
  bool fade = false;

  int aspect = 0;
  int quality = 1;

  bool exporting = false;
  double progress = 0;

  @override
  void dispose() {
    vc?.removeListener(_tick);
    vc?.dispose();
    super.dispose();
  }

  void _snack(String m) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  // ---------- Önizleme ----------
  Future<void> _disposeVc() async {
    final old = vc;
    vc = null;
    vcPath = null;
    old?.removeListener(_tick);
    await old?.dispose();
  }

  Future<void> _loadPreview() async {
    if (clips.isEmpty) {
      await _disposeVc();
      if (mounted) setState(() {});
      return;
    }
    sel = sel.clamp(0, clips.length - 1);
    final c = clips[sel];
    if (vcPath != c.path) {
      await _disposeVc();
      final n = VideoPlayerController.file(File(c.path));
      await n.initialize();
      n.addListener(_tick);
      vc = n;
      vcPath = c.path;
    }
    await vc!.setPlaybackSpeed(c.speed);
    await vc!.seekTo(Duration(milliseconds: (c.start * 1000).round()));
    if (mounted) setState(() {});
  }

  void _tick() {
    final v = vc;
    if (v == null || clips.isEmpty) return;
    final c = clips[sel.clamp(0, clips.length - 1)];
    final p = v.value.position.inMilliseconds / 1000.0;
    if (v.value.isPlaying && p >= c.end) {
      v.pause();
      v.seekTo(Duration(milliseconds: (c.start * 1000).round()));
    }
    if (mounted) setState(() {});
  }

  void _togglePlay() {
    final v = vc;
    if (v == null || clips.isEmpty) return;
    final c = clips[sel];
    if (v.value.isPlaying) {
      v.pause();
    } else {
      final p = v.value.position.inMilliseconds / 1000.0;
      if (p >= c.end - 0.05 || p < c.start) {
        v.seekTo(Duration(milliseconds: (c.start * 1000).round()));
      }
      v.play();
    }
  }

  // ---------- Klipler ----------
  Future<bool> _hasAudio(String path) async {
    try {
      final s = await FFprobeKit.getMediaInformation(path);
      final info = s.getMediaInformation();
      final streams = info?.getStreams() ?? [];
      return streams.any((x) => x.getType() == 'audio');
    } catch (_) {
      return true;
    }
  }

  Future<void> _addClips() async {
    final r = await FilePicker.platform
        .pickFiles(type: FileType.video, allowMultiple: true);
    if (r == null) return;
    for (final f in r.files) {
      final p = f.path;
      if (p == null) continue;
      final c = VideoPlayerController.file(File(p));
      await c.initialize();
      final d = c.value.duration.inMilliseconds / 1000.0;
      await c.dispose();
      final audio = await _hasAudio(p);
      clips.add(VClip(p, d, audio));
    }
    setState(() {});
    if (vc == null) {
      sel = 0;
      await _loadPreview();
    }
  }

  void _split() {
    final v = vc;
    if (v == null || clips.isEmpty) return;
    final c = clips[sel];
    final t = v.value.position.inMilliseconds / 1000.0;
    if (t <= c.start + 0.2 || t >= c.end - 0.2) {
      _snack('Bölmek için oynatma noktasını klibin ortasına getir');
      return;
    }
    final b = c.copy();
    b.start = t;
    c.end = t;
    setState(() => clips.insert(sel + 1, b));
  }

  Future<void> _delete() async {
    if (clips.isEmpty) return;
    setState(() => clips.removeAt(sel));
    sel = clips.isEmpty ? 0 : sel.clamp(0, clips.length - 1);
    await _loadPreview();
  }

  // ---------- Yazı / görsel ----------
  Future<String> _renderText(String text, double size, Color color) async {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: size,
          color: color,
          fontWeight: FontWeight.bold,
          shadows: const [
            ui.Shadow(blurRadius: 6, color: Colors.black, offset: Offset(3, 3))
          ],
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 1000);
    final w = tp.width.ceil() + 40;
    final h = tp.height.ceil() + 40;
    final rec = ui.PictureRecorder();
    final canvas = ui.Canvas(rec);
    tp.paint(canvas, const Offset(20, 20));
    final img = await rec.endRecording().toImage(w, h);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    final dir = await getTemporaryDirectory();
    final f =
        File('${dir.path}/text_${DateTime.now().microsecondsSinceEpoch}.png');
    await f.writeAsBytes(data!.buffer.asUint8List());
    return f.path;
  }

  Future<void> _addText() async {
    final tc = TextEditingController();
    Color col = Colors.white;
    double size = 90;
    final colors = <Color>[
      Colors.white,
      Colors.yellow,
      Colors.red,
      Colors.cyan,
      Colors.greenAccent,
      Colors.black
    ];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Yazı ekle'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: tc,
                autofocus: true,
                decoration: const InputDecoration(hintText: 'Yazını yaz'),
              ),
              Slider(
                value: size,
                min: 40,
                max: 200,
                onChanged: (v) => setD(() => size = v),
              ),
              Wrap(
                spacing: 8,
                children: [
                  for (final c in colors)
                    GestureDetector(
                      onTap: () => setD(() => col = c),
                      child: CircleAvatar(
                        radius: 14,
                        backgroundColor: c,
                        child: col == c
                            ? Icon(Icons.check,
                                size: 14,
                                color: (c == Colors.white || c == Colors.yellow)
                                    ? Colors.black
                                    : Colors.white)
                            : null,
                      ),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('İptal')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Ekle')),
          ],
        ),
      ),
    );
    final text = tc.text.trim();
    if (ok != true || text.isEmpty) return;
    final path = await _renderText(text, size, col);
    setState(() {
      layers.add(OverlayLayer(path, text));
      selLayer = layers.length - 1;
    });
  }

  Future<void> _addImage() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.image);
    final p = r?.files.single.path;
    if (p == null) return;
    setState(() {
      layers.add(OverlayLayer(p, 'Görsel'));
      selLayer = layers.length - 1;
    });
  }

  // ---------- Dışa aktarma ----------
  List<String> _atempo(double s) {
    final r = <String>[];
    var x = s;
    while (x > 2.0) {
      r.add('atempo=2.0');
      x /= 2.0;
    }
    while (x < 0.5) {
      r.add('atempo=0.5');
      x /= 0.5;
    }
    r.add('atempo=${x.toStringAsFixed(4)}');
    return r;
  }

  Future<void> _export() async {
    if (clips.isEmpty) {
      _snack('Önce klip ekle');
      return;
    }
    if (clips.any((c) => c.end - c.start < 0.1)) {
      _snack('Bir klip çok kısa, kırpmayı kontrol et');
      return;
    }
    await vc?.pause();
    setState(() {
      exporting = true;
      progress = 0;
    });

    try {
      final dir = await getTemporaryDirectory();
      final out =
          '${dir.path}/edit_${DateTime.now().millisecondsSinceEpoch}.mp4';
      final short = quality == 0 ? 720 : 1080;
      int w;
      int h;
      if (aspect == 0) {
        w = short;
        h = short * 16 ~/ 9;
      } else if (aspect == 1) {
        w = short * 16 ~/ 9;
        h = short;
      } else {
        w = short;
        h = short;
      }
      w -= w % 2;
      h -= h % 2;

      final args = <String>['-y'];
      for (final c in clips) {
        args.addAll(['-i', c.path]);
      }
      var next = clips.length;
      int? musicIdx;
      if (music != null) {
        args.addAll(['-i', music!]);
        musicIdx = next++;
      }
      int? chromaIdx;
      if (chromaPath != null) {
        args.addAll(['-i', chromaPath!]);
        chromaIdx = next++;
      }
      final layerIdx = <int>[];
      for (final l in layers) {
        args.addAll(['-i', l.path]);
        layerIdx.add(next++);
      }

      final f = <String>[];
      double total = 0;
      for (var i = 0; i < clips.length; i++) {
        final c = clips[i];
        final dur = c.outDuration;
        total += dur;
        final s = c.start.toStringAsFixed(3);
        final e = c.end.toStringAsFixed(3);

        final tr = <String>['trim=start=$s:end=$e', 'setpts=PTS-STARTPTS'];
        if (c.reverse) {
          tr.add('reverse');
          tr.add('setpts=PTS-STARTPTS');
        }
        for (var r = 0; r < c.rotate; r++) {
          tr.add('transpose=1');
        }
        tr.add('setpts=PTS/${c.speed}');
        tr.add('scale=$w:$h:force_original_aspect_ratio=decrease');
        tr.add('pad=$w:$h:(ow-iw)/2:(oh-ih)/2');
        tr.add('setsar=1');
        tr.add('fps=30');
        tr.add('format=yuv420p');
        if (fade && dur > 1) {
          tr.add('fade=t=in:st=0:d=0.3');
          tr.add('fade=t=out:st=${(dur - 0.3).toStringAsFixed(3)}:d=0.3');
        }
        f.add('[$i:v]${tr.join(',')}[v$i]');

        if (c.hasAudio) {
          final at = <String>['atrim=start=$s:end=$e', 'asetpts=PTS-STARTPTS'];
          if (c.reverse) at.add('areverse');
          at.addAll(_atempo(c.speed));
          at.add('aresample=44100');
          at.add('aformat=sample_fmts=fltp:channel_layouts=stereo');
          if (c.volume != 1) at.add('volume=${c.volume}');
          if (fade && dur > 1) {
            at.add('afade=t=in:st=0:d=0.3');
            at.add('afade=t=out:st=${(dur - 0.3).toStringAsFixed(3)}:d=0.3');
          }
          f.add('[$i:a]${at.join(',')}[a$i]');
        } else {
          f.add('anullsrc=r=44100:cl=stereo,'
              'atrim=duration=${dur.toStringAsFixed(3)},'
              'asetpts=PTS-STARTPTS,'
              'aformat=sample_fmts=fltp:channel_layouts=stereo[a$i]');
        }
      }

      final n = clips.length;
      final cin = List.generate(n, (i) => '[v$i][a$i]').join();
      f.add('${cin}concat=n=$n:v=1:a=1[vc][ac]');

      // Filtreler
      var cur = 'vc';
      final vf = <String>[];
      if (brightness != 0 || contrast != 1 || saturation != 1) {
        vf.add('eq=brightness=${brightness.toStringAsFixed(2)}'
            ':contrast=${contrast.toStringAsFixed(2)}'
            ':saturation=${saturation.toStringAsFixed(2)}');
      }
      switch (preset) {
        case 1:
          vf.add('hue=s=0');
          break;
        case 2:
          vf.add('colorchannelmixer=.393:.769:.189:0:.349:.686:.168:0:.272:.534:.131');
          break;
        case 3:
          vf.add('vignette=PI/4');
          break;
        case 4:
          vf.add('colorchannelmixer=rr=1.1:bb=0.9');
          break;
        case 5:
          vf.add('colorchannelmixer=rr=0.9:bb=1.1');
          break;
      }
      if (vf.isNotEmpty) {
        f.add('[$cur]${vf.join(',')}[vf]');
        cur = 'vf';
      }

      // Yeşil ekran overlay
      if (chromaIdx != null) {
        f.add('[$chromaIdx:v]setpts=PTS-STARTPTS,'
            'scale=$w:$h:force_original_aspect_ratio=increase,'
            'crop=$w:$h,setsar=1,'
            'chromakey=color=$chromaColor:similarity=${chromaSim.toStringAsFixed(2)}:blend=0.1,'
            'format=yuva420p[ck]');
        f.add('[$cur][ck]overlay=0:0:eof_action=pass[vck]');
        cur = 'vck';
      }

      // Yazı / görsel katmanları
      final sf = short / 1080.0;
      for (var k = 0; k < layers.length; k++) {
        final l = layers[k];
        final idx = layerIdx[k];
        f.add('[$idx:v]scale=iw*${(l.scale * sf).toStringAsFixed(3)}:-1[l$k]');
        f.add('[$cur][l$k]overlay=x=(main_w-overlay_w)*${l.x.toStringAsFixed(3)}'
            ':y=(main_h-overlay_h)*${l.y.toStringAsFixed(3)}[vl$k]');
        cur = 'vl$k';
      }
      f.add('[$cur]format=yuv420p[vout]');

      // Ses
      var acur = 'ac';
      final af = <String>[];
      if (denoise) af.add('afftdn=nf=-25');
      if (origVol != 1) af.add('volume=${origVol.toStringAsFixed(2)}');
      if (af.isNotEmpty) {
        f.add('[ac]${af.join(',')}[ac2]');
        acur = 'ac2';
      }
      if (musicIdx != null) {
        f.add('[$musicIdx:a]aresample=44100,'
            'aformat=sample_fmts=fltp:channel_layouts=stereo,'
            'volume=${musicVol.toStringAsFixed(2)},'
            'atrim=end=${total.toStringAsFixed(3)}[mu]');
        f.add('[$acur][mu]amix=inputs=2:duration=first:normalize=0[aout]');
      } else {
        f.add('[$acur]anull[aout]');
      }

      args.addAll([
        '-filter_complex',
        f.join(';'),
        '-map',
        '[vout]',
        '-map',
        '[aout]',
        '-c:v',
        'libx264',
        '-preset',
        'veryfast',
        '-crf',
        quality == 0 ? '25' : '22',
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        '-movflags',
        '+faststart',
        out,
      ]);

      final done = Completer<bool>();
      var errLog = '';
      await FFmpegKit.executeWithArgumentsAsync(args, (session) async {
        final rc = await session.getReturnCode();
        if (ReturnCode.isSuccess(rc)) {
          done.complete(true);
        } else {
          errLog = (await session.getAllLogsAsString()) ?? '';
          done.complete(false);
        }
      }, null, (stats) {
        final t = stats.getTime();
        if (mounted && total > 0) {
          setState(() {
            progress = ((t / 1000.0) / total).clamp(0.0, 1.0).toDouble();
          });
        }
      });

      final ok = await done.future;
      if (ok) {
        await Gal.putVideo(out);
        _snack('Video galeriye kaydedildi');
      } else {
        final tail =
            errLog.length > 1500 ? errLog.substring(errLog.length - 1500) : errLog;
        if (mounted) {
          await showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Dışa aktarma hatası'),
              content: SingleChildScrollView(child: Text(tail)),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Tamam'))
              ],
            ),
          );
        }
      }
    } catch (e) {
      _snack('Hata: $e');
    } finally {
      if (mounted) setState(() => exporting = false);
    }
  }

  // ---------- Arayüz ----------
  Widget _slider(String label, double v, double min, double max,
      ValueChanged<double> cb) {
    return Row(
      children: [
        SizedBox(width: 88, child: Text(label)),
        Expanded(
          child: Slider(
              value: v.clamp(min, max).toDouble(),
              min: min,
              max: max,
              onChanged: cb),
        ),
        SizedBox(width: 44, child: Text(v.toStringAsFixed(2))),
      ],
    );
  }

  Widget _preview() {
    final v = vc;
    if (v == null || !v.value.isInitialized || clips.isEmpty) {
      return const Center(child: Text('Klip ekle'));
    }
    final rot = clips[sel.clamp(0, clips.length - 1)].rotate;
    return Center(
      child: RotatedBox(
        quarterTurns: rot,
        child: AspectRatio(
          aspectRatio: v.value.aspectRatio,
          child: VideoPlayer(v),
        ),
      ),
    );
  }

  Widget _timeline() {
    return Row(
      children: [
        Expanded(
          child: ReorderableListView.builder(
            scrollDirection: Axis.horizontal,
            itemCount: clips.length,
            onReorder: (o, n) {
              if (n > o) n--;
              final c = clips.removeAt(o);
              clips.insert(n, c);
              setState(() => sel = n);
              _loadPreview();
            },
            itemBuilder: (ctx, i) {
              final c = clips[i];
              final selected = i == sel;
              return GestureDetector(
                key: ObjectKey(c),
                onTap: () {
                  setState(() => sel = i);
                  _loadPreview();
                },
                child: Container(
                  width: 84,
                  margin: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white12,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: selected ? Colors.orangeAccent : Colors.white24,
                        width: selected ? 2 : 1),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text('${i + 1}',
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      Text('${c.outDuration.toStringAsFixed(1)} sn',
                          style: const TextStyle(fontSize: 12)),
                      if (c.speed != 1)
                        Text('${c.speed}x',
                            style: const TextStyle(fontSize: 11)),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        IconButton.filledTonal(
            onPressed: _addClips, icon: const Icon(Icons.add)),
        const SizedBox(width: 8),
      ],
    );
  }

  Widget _tabTrim() {
    if (clips.isEmpty) return const Center(child: Text('Önce klip ekle'));
    final c = clips[sel];
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Text('Kırp: ${c.start.toStringAsFixed(1)} sn - ${c.end.toStringAsFixed(1)} sn'),
        RangeSlider(
          values: RangeValues(c.start, c.end),
          min: 0,
          max: c.duration,
          onChanged: (v) {
            setState(() {
              c.start = v.start;
              c.end = v.end;
            });
            vc?.seekTo(Duration(milliseconds: (v.start * 1000).round()));
          },
        ),
        Row(
          children: [
            Expanded(
                child: OutlinedButton.icon(
                    onPressed: _split,
                    icon: const Icon(Icons.content_cut),
                    label: const Text('Böl'))),
            const SizedBox(width: 8),
            Expanded(
                child: OutlinedButton.icon(
                    onPressed: _delete,
                    icon: const Icon(Icons.delete),
                    label: const Text('Sil'))),
          ],
        ),
        const SizedBox(height: 6),
        const Text(
            'Böl: oynatma noktasını istediğin yere getirip Böl\'e bas.',
            style: TextStyle(fontSize: 12, color: Colors.white54)),
      ],
    );
  }

  Widget _tabClip() {
    if (clips.isEmpty) return const Center(child: Text('Önce klip ekle'));
    final c = clips[sel];
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        const Text('Hız'),
        Wrap(
          spacing: 6,
          children: [
            for (final s in [0.25, 0.5, 1.0, 1.5, 2.0, 3.0, 4.0])
              ChoiceChip(
                label: Text('${s}x'),
                selected: c.speed == s,
                onSelected: (_) {
                  setState(() => c.speed = s);
                  vc?.setPlaybackSpeed(s);
                },
              ),
          ],
        ),
        const SizedBox(height: 8),
        _slider('Klip sesi', c.volume, 0, 2, (v) => setState(() => c.volume = v)),
        Row(
          children: [
            Expanded(
                child: OutlinedButton.icon(
                    onPressed: () =>
                        setState(() => c.rotate = (c.rotate + 1) % 4),
                    icon: const Icon(Icons.rotate_right),
                    label: const Text('Döndür'))),
            const SizedBox(width: 8),
            Expanded(
                child: SwitchListTile(
                    dense: true,
                    title: const Text('Ters'),
                    value: c.reverse,
                    onChanged: (v) => setState(() => c.reverse = v))),
          ],
        ),
        const Text('Ters çevirme uzun kliplerde yavaş olabilir.',
            style: TextStyle(fontSize: 12, color: Colors.white54)),
      ],
    );
  }

  Widget _tabAudio() {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        _slider('Orijinal ses', origVol, 0, 2, (v) => setState(() => origVol = v)),
        SwitchListTile(
          dense: true,
          title: const Text('Gürültü azaltma (AI)'),
          value: denoise,
          onChanged: (v) => setState(() => denoise = v),
        ),
        const Divider(),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  final r = await FilePicker.platform
                      .pickFiles(type: FileType.audio);
                  final p = r?.files.single.path;
                  if (p != null) setState(() => music = p);
                },
                icon: const Icon(Icons.music_note),
                label: Text(music == null
                    ? 'Müzik ekle'
                    : music!.split('/').last,
                    overflow: TextOverflow.ellipsis),
              ),
            ),
            if (music != null)
              IconButton(
                  onPressed: () => setState(() => music = null),
                  icon: const Icon(Icons.close)),
          ],
        ),
        _slider('Müzik sesi', musicVol, 0, 2, (v) => setState(() => musicVol = v)),
      ],
    );
  }

  Widget _tabLayers() {
    final hasSel = selLayer >= 0 && selLayer < layers.length;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          children: [
            Expanded(
                child: OutlinedButton.icon(
                    onPressed: _addText,
                    icon: const Icon(Icons.title),
                    label: const Text('Yazı'))),
            const SizedBox(width: 8),
            Expanded(
                child: OutlinedButton.icon(
                    onPressed: _addImage,
                    icon: const Icon(Icons.image),
                    label: const Text('Görsel'))),
          ],
        ),
        Wrap(
          spacing: 6,
          children: [
            for (var i = 0; i < layers.length; i++)
              InputChip(
                label: Text(layers[i].label.length > 12
                    ? layers[i].label.substring(0, 12)
                    : layers[i].label),
                selected: i == selLayer,
                onPressed: () => setState(() => selLayer = i),
                onDeleted: () => setState(() {
                  layers.removeAt(i);
                  selLayer = layers.isEmpty ? -1 : 0;
                }),
              ),
          ],
        ),
        if (hasSel) ...[
          _slider('Yatay', layers[selLayer].x, 0, 1,
              (v) => setState(() => layers[selLayer].x = v)),
          _slider('Dikey', layers[selLayer].y, 0, 1,
              (v) => setState(() => layers[selLayer].y = v)),
          _slider('Boyut', layers[selLayer].scale, 0.2, 3,
              (v) => setState(() => layers[selLayer].scale = v)),
        ],
        const Text('Katmanlar tüm video boyunca görünür.',
            style: TextStyle(fontSize: 12, color: Colors.white54)),
      ],
    );
  }

  Widget _tabFilter() {
    const names = ['Yok', 'Siyah-Beyaz', 'Sepya', 'Vinyet', 'Sıcak', 'Soğuk'];
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Wrap(
          spacing: 6,
          children: [
            for (var i = 0; i < names.length; i++)
              ChoiceChip(
                label: Text(names[i]),
                selected: preset == i,
                onSelected: (_) => setState(() => preset = i),
              ),
          ],
        ),
        _slider('Parlaklık', brightness, -0.5, 0.5,
            (v) => setState(() => brightness = v)),
        _slider('Kontrast', contrast, 0.5, 2, (v) => setState(() => contrast = v)),
        _slider('Doygunluk', saturation, 0, 3,
            (v) => setState(() => saturation = v)),
        SwitchListTile(
          dense: true,
          title: const Text('Klipler arası fade geçişi'),
          value: fade,
          onChanged: (v) => setState(() => fade = v),
        ),
      ],
    );
  }

  Widget _tabChroma() {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  final r =
                      await FilePicker.platform.pickFiles(type: FileType.video);
                  final p = r?.files.single.path;
                  if (p != null) setState(() => chromaPath = p);
                },
                icon: const Icon(Icons.layers),
                label: Text(chromaPath == null
                    ? 'Yeşil ekran videosu ekle'
                    : chromaPath!.split('/').last,
                    overflow: TextOverflow.ellipsis),
              ),
            ),
            if (chromaPath != null)
              IconButton(
                  onPressed: () => setState(() => chromaPath = null),
                  icon: const Icon(Icons.close)),
          ],
        ),
        Wrap(
          spacing: 6,
          children: [
            ChoiceChip(
                label: const Text('Yeşil'),
                selected: chromaColor == '0x00FF00',
                onSelected: (_) => setState(() => chromaColor = '0x00FF00')),
            ChoiceChip(
                label: const Text('Mavi'),
                selected: chromaColor == '0x0000FF',
                onSelected: (_) => setState(() => chromaColor = '0x0000FF')),
          ],
        ),
        _slider('Hassasiyet', chromaSim, 0.05, 0.5,
            (v) => setState(() => chromaSim = v)),
        const Text(
            'Overlay videosu tüm videonun üstüne biner, süresi bitince kaybolur.',
            style: TextStyle(fontSize: 12, color: Colors.white54)),
      ],
    );
  }

  Widget _tabExport() {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        const Text('Oran'),
        Wrap(
          spacing: 6,
          children: [
            for (final e in {0: '9:16', 1: '16:9', 2: '1:1'}.entries)
              ChoiceChip(
                  label: Text(e.value),
                  selected: aspect == e.key,
                  onSelected: (_) => setState(() => aspect = e.key)),
          ],
        ),
        const SizedBox(height: 8),
        const Text('Kalite'),
        Wrap(
          spacing: 6,
          children: [
            ChoiceChip(
                label: const Text('720p'),
                selected: quality == 0,
                onSelected: (_) => setState(() => quality = 0)),
            ChoiceChip(
                label: const Text('1080p'),
                selected: quality == 1,
                onSelected: (_) => setState(() => quality = 1)),
          ],
        ),
        const SizedBox(height: 12),
        if (exporting) ...[
          LinearProgressIndicator(value: progress > 0 ? progress : null),
          const SizedBox(height: 6),
          Text('İşleniyor... %${(progress * 100).round()}'),
        ] else
          FilledButton.icon(
            onPressed: _export,
            icon: const Icon(Icons.ios_share),
            label: const Text('Videoyu dışa aktar'),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final v = vc;
    final pos = v == null ? 0.0 : v.value.position.inMilliseconds / 1000.0;
    return DefaultTabController(
      length: 7,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Edit App'),
          actions: [
            TextButton(
                onPressed: exporting ? null : _export,
                child: const Text('Aktar')),
          ],
        ),
        body: Column(
          children: [
            SizedBox(height: 220, child: _preview()),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  iconSize: 36,
                  onPressed: _togglePlay,
                  icon: Icon(v != null && v.value.isPlaying
                      ? Icons.pause
                      : Icons.play_arrow),
                ),
                Text('${pos.toStringAsFixed(1)} sn'),
              ],
            ),
            SizedBox(height: 74, child: _timeline()),
            const TabBar(
              isScrollable: true,
              tabs: [
                Tab(text: 'Kırp'),
                Tab(text: 'Klip'),
                Tab(text: 'Ses'),
                Tab(text: 'Yazı/Görsel'),
                Tab(text: 'Filtre'),
                Tab(text: 'Yeşil ekran'),
                Tab(text: 'Aktar'),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _tabTrim(),
                  _tabClip(),
                  _tabAudio(),
                  _tabLayers(),
                  _tabFilter(),
                  _tabChroma(),
                  _tabExport(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
