import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

const int kMaxBytes = 10 * 1024 * 1024; // 10 MB

enum DtcMode { on, off }

enum FileTypeTag { binHex, tuningPack, other }

class DtcSwitch {
  final String code;
  final String tag;
  final int? offset;
  DtcMode mode;

  DtcSwitch({
    required this.code,
    required this.tag,
    this.offset,
    this.mode = DtcMode.on,
  });
}

void main() {
  runApp(const DtcOffApp());
}

class DtcOffApp extends StatelessWidget {
  const DtcOffApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'DTC OFF',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        useMaterial3: true,
      ),
      home: const SwitchboardShell(),
    );
  }
}

class SwitchboardShell extends StatefulWidget {
  const SwitchboardShell({super.key});

  @override
  State<SwitchboardShell> createState() => _SwitchboardShellState();
}

class _SwitchboardShellState extends State<SwitchboardShell> {
  int _tabIndex = 0;

  final TextEditingController _truckCtrl =
      TextEditingController(text: 'Eicher 3015 BS4/BS6');
  final TextEditingController _searchCtrl = TextEditingController();

  String? _fileName;
  String? _filePath;
  int? _fileSize;
  FileTypeTag _fileTag = FileTypeTag.other;
  Uint8List? _rawBytes;
  bool _busy = false;

  final List<DtcSwitch> _switches = [];

  @override
  void dispose() {
    _truckCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  FileTypeTag _classifyFile(String name) {
    final idx = name.lastIndexOf('.');
    final ext = idx == -1 ? '' : name.substring(idx + 1).toLowerCase();
    if ({'bin', 'hex', 's19', 'ori', 'mod', 'rom', 'dat'}.contains(ext)) {
      return FileTypeTag.binHex;
    }
    if ({'ols', 'kp', 'frf', 'odx', 'a2l'}.contains(ext)) {
      return FileTypeTag.tuningPack;
    }
    return FileTypeTag.other;
  }

  String _tagText(FileTypeTag tag) {
    switch (tag) {
      case FileTypeTag.binHex:
        return 'BIN/HEX';
      case FileTypeTag.tuningPack:
        return 'TUNING PACK';
      case FileTypeTag.other:
        return 'CUSTOM';
    }
  }

  Future<void> _loadFile() async {
    final pick = await FilePicker.platform.pickFiles(
      type: FileType.any,
      withData: false,
    );
    if (pick == null || pick.files.isEmpty) return;

    final file = pick.files.single;
    if (file.size > kMaxBytes) {
      if (!mounted) return;
      _toast('10 MB se badi file allowed nahi hai.');
      return;
    }
    if (file.path == null) return;

    setState(() => _busy = true);
    try {
      final f = File(file.path!);
      final builder = BytesBuilder(copy: false);
      await for (final chunk in f.openRead()) {
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      final tag = _classifyFile(file.name);
      final found = _scanAsciiCodes(bytes);

      setState(() {
        _fileName = file.name;
        _filePath = file.path;
        _fileSize = bytes.length;
        _fileTag = tag;
        _rawBytes = bytes;
        _switches
          ..clear()
          ..addAll(found);
        _tabIndex = 0;
      });
    } catch (e) {
      if (!mounted) return;
      _toast('Read error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<DtcSwitch> _scanAsciiCodes(Uint8List bytes) {
    final map = <String, DtcSwitch>{};
    final buf = StringBuffer();
    final pos = <int>[];
    final rx = RegExp(r'[PUCB][0-9A-F]{4}');

    void flush() {
      if (buf.isEmpty) return;
      final txt = buf.toString().toUpperCase();
      for (final m in rx.allMatches(txt)) {
        final code = m.group(0)!;
        if (!map.containsKey(code)) {
          final off = m.start < pos.length ? pos[m.start] : null;
          map[code] = DtcSwitch(code: code, tag: 'SCAN', offset: off);
        }
      }
      buf.clear();
      pos.clear();
    }

    for (int i = 0; i < bytes.length; i++) {
      final b = bytes[i];
      if (b >= 32 && b <= 126) {
        buf.writeCharCode(b);
        pos.add(i);
      } else {
        flush();
      }
    }
    flush();

    final list = map.values.toList()..sort((a, b) => a.code.compareTo(b.code));
    return list;
  }

  void _openAddDialog({String? seed}) {
    final codeCtrl = TextEditingController(
      text: (seed ?? _searchCtrl.text).trim().toUpperCase(),
    );
    DtcMode pickMode = DtcMode.off;

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Add DTC Code'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: codeCtrl,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Code (e.g. P0401)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              SegmentedButton<DtcMode>(
                segments: const [
                  ButtonSegment(value: DtcMode.on, label: Text('ON')),
                  ButtonSegment(value: DtcMode.off, label: Text('OFF')),
                ],
                selected: {pickMode},
                onSelectionChanged: (v) => setLocal(() => pickMode = v.first),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final code = codeCtrl.text.trim().toUpperCase();
                if (code.isEmpty) return;
                setState(() {
                  final i = _switches.indexWhere((s) => s.code == code);
                  if (i >= 0) {
                    _switches[i].mode = pickMode;
                  } else {
                    _switches.insert(
                      0,
                      DtcSwitch(code: code, tag: 'MANUAL', mode: pickMode),
                    );
                  }
                });
                Navigator.pop(ctx);
              },
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _exportWithWarning() async {
    if (_rawBytes == null || _filePath == null) {
      _toast('Pehle File & Risk tab se file load karein.');
      return;
    }
    final offCount = _switches.where((s) => s.mode == DtcMode.off).length;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Warning: Manual Patch Export'),
        content: Text(
          'Auto-backup OFF hai. Apna original backup alag rakhein.\n'
          'Truck: ${_truckCtrl.text.trim()}\n'
          'OFF DTCs: $offCount / ${_switches.length}\n\n'
          'Kya aap bina verified offset check ke export karna chahte hain?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Export Now'),
          ),
        ],
      ),
    );

    if (ok != true) return;

    try {
      final outBin = '${_filePath!}.dtc_off.bin';
      await File(outBin).writeAsBytes(Uint8List.fromList(_rawBytes!), flush: true);

      final outLog = '${_filePath!}.dtc_off.txt';
      final body = _switches
          .map((s) =>
              '${s.code}=${s.mode == DtcMode.on ? 'ON' : 'OFF'}'
              '${s.offset != null ? '@0x${s.offset!.toRadixString(16).toUpperCase()}' : '@${s.tag}'}')
          .join('\n');
      await File(outLog).writeAsString(body);

      if (!mounted) return;
      _toast('Exported: $outBin');
    } catch (e) {
      if (!mounted) return;
      _toast('Export failed: $e');
    }
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Widget _buildSwitchboardTab() {
    final q = _searchCtrl.text.trim().toUpperCase();
    final list = q.isEmpty
        ? _switches
        : _switches.where((s) => s.code.contains(q)).toList();
    final showQuickAdd = q.isNotEmpty && !_switches.any((s) => s.code == q);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Search DTC (P0401, P2002...)',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: q.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() {});
                            },
                          ),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () => _openAddDialog(),
                child: const Text('Add DTC'),
              ),
            ],
          ),
        ),
        if (showQuickAdd)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Card(
              child: ListTile(
                title: Text('"$q" nahi mila'),
                subtitle: const Text('Manual DTC list mein add karein'),
                trailing: FilledButton(
                  onPressed: () => _openAddDialog(seed: q),
                  child: const Text('Add'),
                ),
              ),
            ),
          ),
        Expanded(
          child: _busy
              ? const Center(child: CircularProgressIndicator())
              : list.isEmpty
                  ? const Center(
                      child: Text(
                        'Koi DTC nahi hai. File & Risk tab se file chunein ya Add DTC dabayein.',
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (ctx, i) {
                        final item = list[i];
                        return Card(
                          margin: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                          child: ListTile(
                            title: Text(
                              item.code,
                              style: const TextStyle(fontWeight: FontWeight.bold),
                            ),
                            subtitle: Text(
                              item.offset == null
                                  ? item.tag
                                  : '${item.tag} • 0x${item.offset!.toRadixString(16).toUpperCase()}',
                            ),
                            trailing: SegmentedButton<DtcMode>(
                              segments: const [
                                ButtonSegment(value: DtcMode.on, label: Text('ON')),
                                ButtonSegment(value: DtcMode.off, label: Text('OFF')),
                              ],
                              selected: {item.mode},
                              onSelectionChanged: (v) {
                                setState(() => item.mode = v.first);
                              },
                            ),
                          ),
                        );
                      },
                    ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _exportWithWarning,
                child: const Text('Export DTC File (Warning)'),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFileTab() {
    final sizeMb = _fileSize == null
        ? '—'
        : '${(_fileSize! / (1024 * 1024)).toStringAsFixed(2)} MB';

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        TextField(
          controller: _truckCtrl,
          decoration: const InputDecoration(
            labelText: 'Eicher Model',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _busy ? null : _loadFile,
          icon: const Icon(Icons.upload_file),
          label: Text(_fileName ?? 'Pick ECU File (Max 10 MB)'),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('File: ${_fileName ?? 'None'}'),
                Text('Format: ${_tagText(_fileTag)}'),
                Text('Size: $sizeMb (Limit: 10 MB)'),
                Text('DTC Count: ${_switches.length}'),
                const Divider(),
                const Text(
                  'DTC-only mode: No map/tuning edit, no auto-backup, '
                  'no Clear/Refresh buttons.',
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('DTC OFF')),
      body: _tabIndex == 0 ? _buildSwitchboardTab() : _buildFileTab(),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.toggle_on), label: 'Switchboard'),
          NavigationDestination(icon: Icon(Icons.memory), label: 'File & Risk'),
        ],
      ),
    );
  }
}
