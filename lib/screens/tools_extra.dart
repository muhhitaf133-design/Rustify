import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr/qr.dart';

/// Persingkat tautan lewat is.gd, cadangan TinyURL. Tanpa kunci API.
Future<String> shortenUrl(String input) async {
  var url = input.trim();
  if (!url.contains('://')) url = 'https://$url';
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.host.contains('.') || url.contains(' ')) {
    throw const FormatException('Tautan tidak valid');
  }
  for (final api in [
    Uri.https('is.gd', '/create.php', {'format': 'simple', 'url': url}),
    Uri.https('tinyurl.com', '/api-create.php', {'url': url}),
  ]) {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final res = await (await client.getUrl(api))
          .close()
          .timeout(const Duration(seconds: 12));
      final body = (await res.transform(utf8.decoder).join()).trim();
      if (res.statusCode == 200 && body.startsWith('http')) return body;
    } catch (_) {
      // coba layanan berikutnya
    } finally {
      client.close(force: true);
    }
  }
  throw const HttpException('Layanan pemendek sedang tidak bisa dihubungi');
}

class ShortenerScreen extends StatefulWidget {
  const ShortenerScreen({super.key});

  @override
  State<ShortenerScreen> createState() => _ShortenerScreenState();
}

class _ShortenerScreenState extends State<ShortenerScreen> {
  final _input = TextEditingController();
  String? _result, _error;
  bool _busy = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = _result = null;
    });
    try {
      _result = await shortenUrl(_input.text);
    } on FormatException catch (e) {
      _error = e.message;
    } catch (e) {
      _error = 'Gagal: $e';
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Persingkat URL')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            TextField(
              controller: _input,
              autofocus: true,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: 'Tautan panjang'),
              onSubmitted: (_) => _run(),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _run,
              child: Text(_busy ? 'Memproses...' : 'Persingkat'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(_error!, style: const TextStyle(color: Colors.orange)),
            ],
            if (_result != null) ...[
              const SizedBox(height: 16),
              SelectableText(_result!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 22)),
              TextButton.icon(
                icon: const Icon(Icons.copy_rounded),
                label: const Text('Salin'),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: _result!));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Tautan disalin')));
                  }
                },
              ),
              Center(child: QrView(data: _result!, size: 220)),
            ],
          ],
        ),
      );
}

class QrScreen extends StatefulWidget {
  const QrScreen({super.key});

  @override
  State<QrScreen> createState() => _QrScreenState();
}

class _QrScreenState extends State<QrScreen> {
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('QR Generator')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            TextField(
              controller: _input,
              autofocus: true,
              minLines: 1,
              maxLines: 4,
              decoration:
                  const InputDecoration(labelText: 'Teks atau tautan'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 20),
            if (_input.text.isNotEmpty)
              Center(child: QrView(data: _input.text, size: 280)),
          ],
        ),
      );
}

/// Kode QR hitam di atas putih agar mudah dipindai pada tema apa pun.
class QrView extends StatelessWidget {
  final String data;
  final double size;
  const QrView({super.key, required this.data, required this.size});

  @override
  Widget build(BuildContext context) {
    final QrImage image;
    try {
      image = QrImage(QrCode.fromData(
          data: data, errorCorrectLevel: QrErrorCorrectLevel.M));
    } catch (_) {
      return const Text('Teks terlalu panjang untuk satu QR');
    }
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.all(20),
      child: CustomPaint(size: Size.square(size), painter: _QrPainter(image)),
    );
  }
}

class _QrPainter extends CustomPainter {
  final QrImage image;
  const _QrPainter(this.image);

  @override
  void paint(Canvas canvas, Size size) {
    final n = image.moduleCount;
    final cell = size.width / n;
    final paint = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (var r = 0; r < n; r++) {
      for (var c = 0; c < n; c++) {
        if (image.isDark(r, c)) {
          canvas.drawRect(
              Rect.fromLTWH(c * cell, r * cell, cell + 0.3, cell + 0.3), paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image;
}
