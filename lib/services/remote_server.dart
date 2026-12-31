import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Server kecil di TV supaya HP bisa jadi remote lewat browser di Wi-Fi yang
/// sama. Semua perintah wajib membawa PIN.
class RemoteServer {
  RemoteServer({
    required this.state,
    required this.search,
    required this.play,
    required this.command,
  });

  final Map<String, Object?> Function() state;
  final Future<List<Map<String, Object?>>> Function(String query) search;
  final Future<void> Function(int index) play;
  final Future<void> Function(String name) command;

  static const int defaultPort = 8765;
  static const int _maxWrongPin = 10;

  HttpServer? _server;
  String pin = '';
  int _wrong = 0;

  bool get isRunning => _server != null;
  int get port => _server?.port ?? defaultPort;

  Future<void> start({int port = defaultPort}) async {
    if (_server != null) return;
    pin = (1000 + Random.secure().nextInt(9000)).toString();
    _wrong = 0;
    final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    _server = server;
    server.listen(_handle, onError: (_) {});
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  static Future<String?> localAddress() async {
    final list = await NetworkInterface.list(type: InternetAddressType.IPv4);
    // Utamakan Wi-Fi/LAN, bukan seluler atau VPN.
    list.sort((a, b) => _rank(a.name).compareTo(_rank(b.name)));
    for (final i in list) {
      for (final a in i.addresses) {
        if (!a.isLoopback) return a.address;
      }
    }
    return null;
  }

  static int _rank(String n) =>
      n.startsWith('wlan') ? 0 : (n.startsWith('eth') ? 1 : 2);

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final path = req.uri.path;
      if (req.method == 'GET' && path == '/') {
        res.headers.contentType = ContentType.html;
        res.write(_page);
      } else if (req.method == 'POST' && path.startsWith('/api/')) {
        if (_wrong >= _maxWrongPin) {
          res.statusCode = HttpStatus.tooManyRequests;
        } else if (req.headers.value('x-pin') != pin) {
          _wrong++;
          res.statusCode = HttpStatus.forbidden;
        } else {
          final body = await _readBody(req);
          Object? out = const {};
          switch (path) {
            case '/api/state':
              out = state();
            case '/api/search':
              out = await search('${body['q'] ?? ''}');
            case '/api/play':
              final i = body['index'];
              if (i is int) await play(i);
            case '/api/cmd':
              await command('${body['name'] ?? ''}');
            default:
              res.statusCode = HttpStatus.notFound;
          }
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode(out));
        }
      } else {
        res.statusCode = HttpStatus.notFound;
      }
    } catch (_) {
      try {
        res.statusCode = HttpStatus.internalServerError;
      } catch (_) {}
    }
    await res.close();
  }

  Future<Map> _readBody(HttpRequest req) async {
    final bytes = <int>[];
    await for (final chunk in req) {
      bytes.addAll(chunk);
      if (bytes.length > 4096) throw const FormatException('terlalu besar');
    }
    if (bytes.isEmpty) return const {};
    final data = jsonDecode(utf8.decode(bytes));
    return data is Map ? data : const {};
  }

  static const String _page = r'''<!DOCTYPE html>
<html lang="id"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Rustify Remote</title>
<style>
body{font-family:sans-serif;background:#0b0914;color:#fff;margin:0;padding:16px}
input,button{font-size:18px;border-radius:10px;border:0;padding:12px}
input{width:100%;box-sizing:border-box;margin-bottom:8px}
button{background:#6d28d9;color:#fff}
.row{display:flex;gap:8px;margin:8px 0}.row button{flex:1}
li{list-style:none;padding:12px 0;border-bottom:1px solid #2a2540}
ul{padding:0}small{color:#a9a3c2;display:block}
</style></head><body>
<h3 id="now">Masukkan PIN dari TV</h3>
<input id="pin" inputmode="numeric" maxlength="4" placeholder="PIN">
<div class="row">
<button data-c="prev">&#9198;</button><button data-c="toggle">&#9199;</button>
<button data-c="next">&#9197;</button></div>
<div class="row"><button data-c="voldown">Vol -</button>
<button data-c="volup">Vol +</button></div>
<form id="f"><input id="q" placeholder="Cari lagu atau kata kunci"></form>
<ul id="list"></ul>
<script>
const $=id=>document.getElementById(id);
async function api(p,b){
  const r=await fetch('/api/'+p,{method:'POST',headers:{'x-pin':$('pin').value},body:JSON.stringify(b||{})});
  if(r.status==403)throw new Error('PIN salah');
  if(r.status==429)throw new Error('Terkunci. Matikan lalu hidupkan remote di TV');
  if(!r.ok)throw new Error('Gagal');
  return r.json();
}
async function refresh(){
  if($('pin').value.length!=4)return;
  try{const s=await api('state');$('now').textContent=s.title?s.title+' - '+s.artist:'Belum ada lagu';}
  catch(e){$('now').textContent=e.message;if(e.message=='PIN salah')$('pin').value='';}
}
document.querySelectorAll('[data-c]').forEach(b=>b.onclick=async()=>{
  try{await api('cmd',{name:b.dataset.c});refresh();}catch(e){$('now').textContent=e.message;}});
$('f').onsubmit=async e=>{e.preventDefault();$('list').textContent='Mencari...';
  try{const songs=await api('search',{q:$('q').value});$('list').textContent='';
    songs.forEach((s,i)=>{const li=document.createElement('li');li.textContent=s.title;
      const a=document.createElement('small');a.textContent=s.artist;li.appendChild(a);
      li.onclick=async()=>{await api('play',{index:i});setTimeout(refresh,800)};$('list').appendChild(li)});
    if(!songs.length)$('list').textContent='Tidak ada hasil';
  }catch(e){$('list').textContent=e.message;}};
$('pin').oninput=refresh;setInterval(refresh,4000);
</script></body></html>''';
}
