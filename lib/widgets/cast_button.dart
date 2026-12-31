import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/player_provider.dart';
import '../services/audio_handler.dart';
import '../services/cast.dart';
import '../services/cast_controller.dart';

class CastButton extends StatelessWidget {
  const CastButton({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: CastController.instance,
        builder: (_, __) => IconButton(
          tooltip: 'Google Cast',
          icon: Icon(CastController.instance.isCasting
              ? Icons.cast_connected_rounded
              : Icons.cast_rounded),
          onPressed: () => showCastPicker(context),
        ),
      );
}

Future<void> showCastPicker(BuildContext context) {
  final handler = context.read<PlayerProvider>().audioHandler;
  return showDialog(
      context: context, builder: (_) => _CastDialog(handler: handler));
}

class _CastDialog extends StatefulWidget {
  final AppAudioHandler handler;
  const _CastDialog({required this.handler});

  @override
  State<_CastDialog> createState() => _CastDialogState();
}

class _CastDialogState extends State<_CastDialog> {
  List<CastDevice>? _devices;
  String? _status;

  @override
  void initState() {
    super.initState();
    _search();
  }

  Future<void> _search() async {
    setState(() {
      _devices = null;
      _status = null;
    });
    var found = <CastDevice>[];
    try {
      found = await discoverCast();
    } catch (e) {
      _status = 'Pencarian gagal: $e';
    }
    if (mounted) setState(() => _devices = found);
  }

  Future<void> _connect(CastDevice d) async {
    setState(() => _status = 'Menyambungkan ke ${d.name}...');
    try {
      await CastController.instance.connect(d, widget.handler);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _status = 'Gagal menyambung: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cast = CastController.instance;
    final devices = _devices;
    return SimpleDialog(
      title: const Text('Google Cast'),
      children: [
        if (_status != null || cast.problem != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(_status ?? cast.problem!),
          ),
        if (cast.isCasting)
          ListTile(
            autofocus: true,
            leading: const Icon(Icons.close_rounded),
            title: Text('Putuskan ${cast.device!.name}'),
            onTap: () async {
              await cast.disconnect();
              if (context.mounted) Navigator.pop(context);
            },
          ),
        if (devices == null)
          const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()))
        else ...[
          for (final d in devices)
            ListTile(
              leading: const Icon(Icons.tv_rounded),
              title: Text(d.name),
              onTap: () => _connect(d),
            ),
          if (devices.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: Text(
                  'Tidak ada perangkat. Pastikan ponsel dan TV di Wi-Fi yang sama.'),
            ),
          ListTile(
            autofocus: !cast.isCasting,
            leading: const Icon(Icons.refresh_rounded),
            title: const Text('Cari lagi'),
            onTap: _search,
          ),
        ],
      ],
    );
  }
}
