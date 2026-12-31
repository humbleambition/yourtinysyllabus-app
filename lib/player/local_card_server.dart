import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// Lightweight in-app loopback HTTP server (`http://127.0.0.1:<port>/`)
/// that serves offline HTML5 card bundles from bundled Flutter assets and/or
/// local storage directories so ES modules, Canvas, Web Audio, and Three.js
/// work cleanly on iOS WKWebView and Android WebView without `file://` limits.
class LocalCardServer {
  LocalCardServer({
    AssetBundle? assetBundle,
    Map<String, Directory>? localBuckets,
    this.maxCachedBundledCards = 4,
  })  : _assetBundle = assetBundle ?? rootBundle,
        _localBuckets = Map<String, Directory>.from(localBuckets ?? const {});

  final AssetBundle _assetBundle;
  final Map<String, Directory> _localBuckets;
  final int maxCachedBundledCards;

  static final RegExp _safeCardId = RegExp(r'^[A-Za-z0-9_-]+$');
  static const String _bundledManifestKey = 'assets/sample_cards/manifest.json';

  Future<({Map<String, String> approved, Set<String> rejected})>?
      _bundledZipIndexFuture;
  final LinkedHashMap<String, Map<String, Uint8List>> _bundledZipCache =
      LinkedHashMap();

  HttpServer? _server;

  bool get isRunning => _server != null;
  int get port => _server?.port ?? 0;
  String get baseUrl => 'http://127.0.0.1:$port';

  void registerLocalBucket(String bucketName, Directory directory) {
    _localBuckets[bucketName] = directory;
  }

  Future<void> start() async {
    if (_server != null) return;
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    unawaited(_serveRequests(_server!));
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    if (server != null) {
      await server.close(force: true);
    }
  }

  Uri urlForBundledCard(
    String cardFolder, {
    String entryFile = 'index.html',
    Map<String, String>? queryParams,
  }) {
    return Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: port,
      path: '/assets/sample_cards/$cardFolder/$entryFile',
      queryParameters: (queryParams == null || queryParams.isEmpty) ? null : queryParams,
    );
  }

  Uri urlForLocalCard(
    String bucketName,
    String cardId, {
    String entryFile = 'index.html',
    Map<String, String>? queryParams,
  }) {
    return Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: port,
      path: '/local/$bucketName/$cardId/$entryFile',
      queryParameters: (queryParams == null || queryParams.isEmpty) ? null : queryParams,
    );
  }

  Future<void> _serveRequests(HttpServer server) async {
    await for (final request in server) {
      try {
        await _handleRequest(request);
      } catch (_) {
        try {
          request.response
            ..statusCode = HttpStatus.internalServerError
            ..write('Internal server error');
          await request.response.close();
        } catch (_) {}
      }
    }
  }

  static const String _cardCspPolicy =
      "default-src 'self' 'unsafe-inline' data: blob:; "
      "script-src 'self' 'unsafe-inline' 'unsafe-eval' data: blob:; "
      "style-src 'self' 'unsafe-inline' data: blob:; "
      "img-src 'self' data: blob:; "
      "media-src 'self' data: blob:; "
      "font-src 'self' data: blob:; "
      "connect-src 'self' data: blob:; "
      "frame-src 'none'; "
      "object-src 'none'; "
      "base-uri 'self'; "
      "form-action 'none';";

  static bool _isHtmlPath(String filePath) {
    final ext = p.extension(filePath).toLowerCase();
    return ext == '.html' || ext == '.htm';
  }

  Future<({Map<String, String> approved, Set<String> rejected})>
      _loadBundledZipIndex() {
    return _bundledZipIndexFuture ??= () async {
      final approved = <String, String>{};
      final rejected = <String>{};
      try {
        final raw = await _assetBundle.loadString(_bundledManifestKey);
        final decoded = jsonDecode(raw);
        if (decoded is! Map) {
          return (approved: approved, rejected: rejected);
        }
        final cards = decoded['cards'];
        if (cards is! List) {
          return (approved: approved, rejected: rejected);
        }
        for (final entry in cards) {
          if (entry is! Map) continue;
          final id = entry['id']?.toString().trim() ?? '';
          if (id.isEmpty || !_safeCardId.hasMatch(id)) continue;
          final state = entry['state']?.toString().trim();
          final bundlePath = entry['bundle_path']?.toString().trim() ?? '';
          if (state != 'library' || !_isSafeRelativeAssetPath(bundlePath)) {
            rejected.add(id);
            continue;
          }
          approved[id] = 'assets/sample_cards/$bundlePath';
        }
      } catch (_) {
        // Custom test AssetBundles without a bundled manifest fall back to
        // direct asset loading.
      }
      return (approved: approved, rejected: rejected);
    }();
  }

  static bool _isSafeRelativeAssetPath(String rawPath) {
    if (rawPath.isEmpty ||
        rawPath.startsWith('/') ||
        rawPath.contains('\\') ||
        rawPath.contains('..')) {
      return false;
    }
    return true;
  }

  Future<({bool handled, Uint8List? bytes})> _tryLoadBundledZipEntry(
    String cardFolder,
    String entryPath,
  ) async {
    final index = await _loadBundledZipIndex();
    if (index.rejected.contains(cardFolder)) {
      return (handled: true, bytes: null);
    }
    final zipAssetKey = index.approved[cardFolder];
    if (zipAssetKey == null) {
      return (handled: false, bytes: null);
    }

    final normalizedEntry = entryPath.startsWith('./')
        ? entryPath.substring(2)
        : entryPath;
    if (!_isSafeRelativeAssetPath(normalizedEntry)) {
      return (handled: true, bytes: null);
    }

    final cached = _bundledZipCache.remove(cardFolder);
    if (cached != null) {
      if (maxCachedBundledCards > 0) {
        _bundledZipCache[cardFolder] = cached;
      }
      return (handled: true, bytes: cached[normalizedEntry]);
    }

    try {
      final data = await _assetBundle.load(zipAssetKey);
      final zipBytes =
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      final archive = ZipDecoder().decodeBytes(zipBytes);
      final entries = <String, Uint8List>{};

      for (final file in archive) {
        if (!file.isFile) continue;
        var name = file.name.replaceAll('\\', '/');
        while (name.startsWith('./')) {
          name = name.substring(2);
        }
        if (!_isSafeRelativeAssetPath(name)) {
          return (handled: true, bytes: null);
        }
        final normalized = p.posix.normalize(name);
        if (!_isSafeRelativeAssetPath(normalized)) {
          return (handled: true, bytes: null);
        }
        entries[normalized] = file.content;
      }

      if (!entries.containsKey('index.html') ||
          !entries.containsKey('manifest.json')) {
        return (handled: true, bytes: null);
      }

      final manifestDecoded = jsonDecode(utf8.decode(entries['manifest.json']!));
      if (manifestDecoded is! Map || manifestDecoded['state'] != 'library') {
        return (handled: true, bytes: null);
      }

      if (maxCachedBundledCards > 0) {
        while (_bundledZipCache.length >= maxCachedBundledCards) {
          _bundledZipCache.remove(_bundledZipCache.keys.first);
        }
        _bundledZipCache[cardFolder] = entries;
      }
      return (handled: true, bytes: entries[normalizedEntry]);
    } catch (_) {
      return (handled: true, bytes: null);
    }
  }

  static const String _hideLibraryLangSwitcherStyle =
      '<style data-yts-app-chrome="hide-lang-switcher">'
      '.yts-langs,.yts-top .yts-langs,.yts-zy,.yts-top .yts-zy{display:none!important;visibility:hidden!important;pointer-events:none!important;}'
      '.zy-on .is-zh ruby{display:inline-flex!important;flex-direction:column-reverse!important;align-items:center!important;vertical-align:bottom!important;line-height:1.05!important;}'
      '.zy-on .is-zh ruby rt,[data-yts-zhuyin="1"] .is-zh ruby rt{display:block!important;visibility:visible!important;font-size:calc(var(--u) * 10);line-height:1.15;text-align:center;white-space:nowrap;}'
      '.yts-frame:not(.zy-on) .is-zh rt,[data-yts-zhuyin="0"] rt{display:none!important;}'
      '.yts-replay,.yts-frame .yts-replay{display:none!important;visibility:hidden!important;opacity:0!important;pointer-events:none!important;}'
      'html.yts-card-paused *,html.yts-card-paused *::before,html.yts-card-paused *::after{animation-play-state:paused!important;transition:none!important;}'
      'html.yts-card-paused .yts-frame,html.yts-card-paused body{pointer-events:none!important;}'
      '</style>';

  static const String _runtimeAudioZhuyinGuardScript =
      '<script data-yts-app-chrome="runtime-audio-zhuyin-guard">'
      '(function(){'
      'if(window.__ytsRuntimeGuardInstalled)return;'
      'window.__ytsRuntimeGuardInstalled=true;'
      'var ctxSet=window.__ytsAudioContexts=window.__ytsAudioContexts||new Set();'
      'window.__ytsCardPaused=false;'
      'window.__ytsWantAudioRunning=false;'
      'window.__ytsUserInteracted=false;'
      'window.__ytsStartedInactive=false;'
      'function ensureMasterGain(ctx){'
      'if(!ctx)return null;'
      'if(ctx.__ytsMasterGain)return ctx.__ytsMasterGain;'
      'if(typeof ctx.createGain!=="function"||!ctx.destination)return null;'
      'try{'
      'var g=ctx.createGain();'
      'g.gain.value=window.__ytsCardPaused?0:1;'
      'var origConnect=ctx.__ytsOrigConnect||AudioNode.prototype.connect;'
      'origConnect.call(g,ctx.destination);'
      'ctx.__ytsMasterGain=g;'
      'return g;'
      '}catch(_){return null;}'
      '}'
      'function setContextMuted(ctx,muted){'
      'try{'
      'var g=ensureMasterGain(ctx);'
      'if(g&&g.gain){'
      'var target=muted?0:1;'
      'if(typeof g.gain.setTargetAtTime==="function"){'
      'g.gain.setTargetAtTime(target,ctx.currentTime||0,0.015);'
      '}else{g.gain.value=target;}'
      '}'
      '}catch(_){}'
      '}'
      'if(window.AudioNode&&AudioNode.prototype&&typeof AudioNode.prototype.connect==="function"&&!AudioNode.prototype.connect.__ytsWrapped){'
      'var origNodeConnect=AudioNode.prototype.connect;'
      'var wrappedConnect=function(dest){'
      'var ctx=this&&this.context;'
      'if(ctx&&dest&&dest===ctx.destination&&this!==ctx.__ytsMasterGain){'
      'ctx.__ytsOrigConnect=origNodeConnect;'
      'var mg=ensureMasterGain(ctx);'
      'if(mg){'
      'var args=Array.prototype.slice.call(arguments);'
      'args[0]=mg;'
      'return origNodeConnect.apply(this,args);'
      '}'
      '}'
      'return origNodeConnect.apply(this,arguments);'
      '};'
      'wrappedConnect.__ytsWrapped=true;'
      'AudioNode.prototype.connect=wrappedConnect;'
      '}'
      'function wrapAC(name){'
      'var Orig=window[name];'
      'if(typeof Orig!=="function"||Orig.__ytsWrapped)return;'
      'var Wrapped=function(){'
      'var inst=arguments.length?new Orig(arguments[0]):new Orig();'
      'try{'
      'ctxSet.add(inst);'
      'ensureMasterGain(inst);'
      'if(typeof inst.suspend==="function"){'
      'inst.suspend=function(){setContextMuted(inst,true);return Promise.resolve();};'
      '}'
      'inst.addEventListener&&inst.addEventListener("statechange",function(){'
      'if((inst.state==="suspended"||inst.state==="interrupted")&&window.__ytsWantAudioRunning&&!window.__ytsCardPaused){'
      'try{inst.resume().catch(function(){});}catch(_){}'
      '}});'
      '}catch(_){}'
      'return inst;'
      '};'
      'Wrapped.prototype=Orig.prototype;'
      'try{Object.setPrototypeOf(Wrapped,Orig);}catch(_){}'
      'Wrapped.__ytsWrapped=true;'
      'window[name]=Wrapped;'
      '}'
      'wrapAC("AudioContext");'
      'wrapAC("webkitAudioContext");'
      'window.addEventListener("pointerdown",function(){'
      'window.__ytsUserInteracted=true;'
      '},{capture:true,passive:true});'
      'window.__ytsResumeAllAudio=function(){'
      'if(window.__ytsCardPaused)return Promise.resolve([]);'
      'window.__ytsWantAudioRunning=true;'
      'var jobs=[];'
      'try{ctxSet.forEach(function(c){'
      'setContextMuted(c,false);'
      'if(c&&(c.state==="suspended"||c.state==="interrupted")&&typeof c.resume==="function"){'
      'jobs.push(Promise.resolve(c.resume()).catch(function(){}));'
      '}'
      '});}catch(_){}'
      'try{if(window.YTS&&window.YTS.sfx&&typeof window.YTS.sfx.unlock==="function"){window.YTS.sfx.unlock();}}catch(_){}'
      'return Promise.all(jobs);'
      '};'
      'window.__ytsSetCardPaused=function(paused){'
      'var isPaused=!!paused;'
      'window.__ytsCardPaused=isPaused;'
      'var origin=(location.origin&&location.origin!=="null")?location.origin:"*";'
      'if(isPaused){'
      'window.__ytsWantAudioRunning=false;'
      'try{document.documentElement.classList.add("yts-card-paused");}catch(_){}'
      'try{ctxSet.forEach(function(c){setContextMuted(c,true);});}catch(_){}'
      'try{document.querySelectorAll("audio,video").forEach(function(m){'
      'try{if(!m.paused&&!m.ended){m.dataset.ytsWasPlaying="1";}m.pause();}catch(_){}'
      '});}catch(_){}'
      'try{if(window.speechSynthesis&&typeof window.speechSynthesis.cancel==="function"){window.speechSynthesis.cancel();}}catch(_){}'
      'try{if(window.__ytsForceUnlock)window.__ytsForceUnlock();}catch(_){}'
      'try{if(window.ytsOnInactive)window.ytsOnInactive();}catch(_){}'
      'try{window.postMessage({__ytsCmd:true,cmd:"pause"},origin);}catch(_){}'
      'return Promise.resolve();'
      '}'
      'try{document.documentElement.classList.remove("yts-card-paused");}catch(_){}'
      'try{ctxSet.forEach(function(c){setContextMuted(c,false);});}catch(_){}'
      'try{document.querySelectorAll("audio,video").forEach(function(m){'
      'try{if(m.dataset.ytsWasPlaying==="1"){delete m.dataset.ytsWasPlaying;if(m.paused&&!m.ended&&typeof m.play==="function"){m.play().catch(function(){});}}}catch(_){}'
      '});}catch(_){}'
      'return window.__ytsResumeAllAudio().then(function(){'
      'try{if(window.ytsOnActive)window.ytsOnActive();}catch(_){}'
      'try{window.postMessage({__ytsCmd:true,cmd:"play"},origin);}catch(_){}'
      '});'
      '};'
      'window.__ytsSyncZhuyin=function(enabled){'
      'var on=!!enabled;'
      'try{localStorage.setItem("yts.zhuyin",on?"1":"0");}catch(_){}'
      'try{document.documentElement.dataset.ytsZhuyin=on?"1":"0";}catch(_){}'
      'var applyDom=function(){'
      'var frame=document.querySelector(".yts-frame");'
      'if(frame){'
      'var isZh=document.documentElement.lang==="zh-TW"||!!frame.querySelector(".is-zh");'
      'frame.classList.toggle("zy-on",on&&isZh);'
      '}'
      '};'
      'applyDom();'
      'try{'
      'var origin=(location.origin&&location.origin!=="null")?location.origin:"*";'
      'window.postMessage({__ytsCmd:true,cmd:"zhuyin",value:on},origin);'
      '}catch(_){}'
      'setTimeout(applyDom,60);'
      '};'
      'window.__ytsActivateCard=function(opts){'
      'var fresh=!!(opts&&opts.freshEntry);'
      'var reenter=!!(opts&&opts.reenter);'
      'window.__ytsCardPaused=false;'
      'try{document.documentElement.classList.remove("yts-card-paused");}catch(_){}'
      'var origin=(location.origin&&location.origin!=="null")?location.origin:"*";'
      'return window.__ytsResumeAllAudio().then(function(){'
      'var isDone=!!(window.YTS&&typeof window.YTS.finished==="function"&&window.YTS.finished());'
      'if(((fresh&&window.__ytsStartedInactive&&!window.__ytsUserInteracted)||(reenter&&isDone))&&window.YTS&&typeof window.YTS.replay==="function"){'
      'window.__ytsStartedInactive=false;'
      'try{window.YTS.replay();return;}catch(_){}'
      '}'
      'window.__ytsStartedInactive=false;'
      'try{if(window.ytsOnActive)window.ytsOnActive();}catch(_){}'
      'try{window.postMessage({__ytsCmd:true,cmd:"play"},origin);}catch(_){}'
      'try{document.querySelectorAll("audio,video").forEach(function(m){'
      'if(m.paused&&!m.ended&&typeof m.play==="function"){m.play().catch(function(){});}'
      '});}catch(_){}'
      '});'
      '};'
      'window.__ytsResumeCard=function(){'
      'return window.__ytsActivateCard({freshEntry:false});'
      '};'
      'try{'
      'var qs=new URLSearchParams(location.search);'
      'var zyParam=qs.get("zhuyin");'
      'if(zyParam==="0"||zyParam==="1"){'
      'document.documentElement.dataset.ytsZhuyin=zyParam;'
      'try{localStorage.setItem("yts.zhuyin",zyParam);}catch(_){}'
      '}else if(qs.get("lang")==="zh-TW"){'
      'document.documentElement.dataset.ytsZhuyin="1";'
      '}'
      '}catch(_){}'
      '})();'
      '</script>';

  /// Hides the card's Review-App language switcher and orange end-of-card
  /// Replay button, injects WKWebView-safe Zhuyin ruby CSS, pause-freeze rules,
  /// and GainNode-based audio mute helpers (without raw `AudioContext.suspend`)
  /// when served inside the kid app's library feed, without modifying ZIP files
  /// or their SHA-256 hashes.
  static Uint8List injectLibraryCardChrome(Uint8List bytes) {
    final html = utf8.decode(bytes, allowMalformed: true);
    if (html.contains('data-yts-app-chrome="hide-lang-switcher"')) {
      return bytes;
    }
    const injection =
        '$_hideLibraryLangSwitcherStyle$_runtimeAudioZhuyinGuardScript';
    final headClose = RegExp(r'</head>', caseSensitive: false).firstMatch(html);
    final patched = headClose != null
        ? '${html.substring(0, headClose.start)}$injection${html.substring(headClose.start)}'
        : '$injection$html';
    return Uint8List.fromList(utf8.encode(patched));
  }

  Future<void> _sendBytes(
    HttpRequest request,
    Uint8List bytes,
    String filePath, {
    bool hideLibraryLangSwitcher = false,
  }) async {
    final res = request.response;
    final payload = (hideLibraryLangSwitcher && _isHtmlPath(filePath))
        ? injectLibraryCardChrome(bytes)
        : bytes;
    final totalLength = payload.length;
    res.headers.contentType = _contentTypeForPath(filePath);
    if (_isHtmlPath(filePath)) {
      res.headers.set('Content-Security-Policy', _cardCspPolicy);
    }
    res.headers.set('Accept-Ranges', 'bytes');

    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    if (rangeHeader != null &&
        rangeHeader.startsWith('bytes=') &&
        totalLength > 0) {
      final spec =
          rangeHeader.substring('bytes='.length).split(',').first.trim();
      final parts = spec.split('-');
      int? start;
      int? end;

      if (parts.length == 2) {
        if (parts[0].isEmpty && parts[1].isNotEmpty) {
          // Suffix range (e.g., bytes=-500): last N bytes.
          final suffixLen = int.tryParse(parts[1]);
          if (suffixLen != null && suffixLen > 0) {
            start = (totalLength - suffixLen).clamp(0, totalLength - 1);
            end = totalLength - 1;
          }
        } else if (parts[0].isNotEmpty) {
          final parsedStart = int.tryParse(parts[0]);
          final parsedEnd = parts[1].isNotEmpty
              ? int.tryParse(parts[1])
              : (totalLength - 1);
          if (parsedStart != null &&
              parsedEnd != null &&
              parsedStart >= 0 &&
              parsedStart < totalLength &&
              parsedStart <= parsedEnd) {
            start = parsedStart;
            end = parsedEnd.clamp(0, totalLength - 1);
          }
        }
      }

      if (start == null || end == null || start > end) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set('Content-Range', 'bytes */$totalLength');
        await res.close();
        return;
      }

      final slice = payload.sublist(start, end + 1);
      res.statusCode = HttpStatus.partialContent;
      res.headers.set('Content-Range', 'bytes $start-$end/$totalLength');
      res.headers.contentLength = slice.length;
      if (request.method == 'GET') {
        res.add(slice);
      }
      await res.close();
      return;
    }

    res.statusCode = HttpStatus.ok;
    res.headers.contentLength = totalLength;
    if (request.method == 'GET') {
      res.add(payload);
    }
    await res.close();
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final res = request.response;
    res.headers.set('Access-Control-Allow-Origin', '*');
    res.headers.set('Cache-Control', 'no-store');
    res.headers.set('X-Content-Type-Options', 'nosniff');

    if (request.method != 'GET' && request.method != 'HEAD') {
      res.statusCode = HttpStatus.methodNotAllowed;
      await res.close();
      return;
    }

    final rawPath = request.uri.path;
    final normalized = p.posix.normalize(rawPath);
    if (normalized.contains('..')) {
      res.statusCode = HttpStatus.forbidden;
      await res.close();
      return;
    }

    if (normalized.startsWith('/assets/')) {
      final assetKey = normalized.substring(1); // strip leading '/'
      const samplePrefix = 'assets/sample_cards/';
      if (assetKey.startsWith(samplePrefix)) {
        final relative = assetKey.substring(samplePrefix.length);
        final slash = relative.indexOf('/');
        if (slash > 0 && slash < relative.length - 1) {
          final cardFolder = relative.substring(0, slash);
          final entryPath = relative.substring(slash + 1);
          final zipResult = await _tryLoadBundledZipEntry(cardFolder, entryPath);
          if (zipResult.handled) {
            if (zipResult.bytes == null) {
              res.statusCode = HttpStatus.notFound;
              await res.close();
              return;
            }
            await _sendBytes(
              request,
              zipResult.bytes!,
              entryPath,
              hideLibraryLangSwitcher: true,
            );
            return;
          }
        }
      }

      try {
        final data = await _assetBundle.load(assetKey);
        final bytes =
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        await _sendBytes(
          request,
          bytes,
          assetKey,
          hideLibraryLangSwitcher: assetKey.startsWith(samplePrefix),
        );
        return;
      } catch (_) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
    }

    if (normalized.startsWith('/local/')) {
      final segments = normalized.split('/').where((s) => s.isNotEmpty).toList();
      if (segments.length < 3) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      final bucketName = segments[1];
      final bucketDir = _localBuckets[bucketName];
      if (bucketDir == null) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      final relativeParts = segments.sublist(2);
      final targetPath = p.normalize(p.joinAll([bucketDir.path, ...relativeParts]));
      final rootNormalized = p.normalize(bucketDir.path);
      if (!p.isWithin(rootNormalized, targetPath) && targetPath != rootNormalized) {
        res.statusCode = HttpStatus.forbidden;
        await res.close();
        return;
      }

      final file = File(targetPath);
      if (!await file.exists()) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }

      final bytes = await file.readAsBytes();
      await _sendBytes(
        request,
        bytes,
        targetPath,
        hideLibraryLangSwitcher: bucketName == 'library_bank',
      );
      return;
    }

    res.statusCode = HttpStatus.notFound;
    await res.close();
  }

  static ContentType _contentTypeForPath(String filePath) {
    switch (p.extension(filePath).toLowerCase()) {
      case '.html':
      case '.htm':
        return ContentType('text', 'html', charset: 'utf-8');
      case '.js':
      case '.mjs':
        return ContentType('application', 'javascript', charset: 'utf-8');
      case '.css':
        return ContentType('text', 'css', charset: 'utf-8');
      case '.json':
        return ContentType('application', 'json', charset: 'utf-8');
      case '.svg':
        return ContentType('image', 'svg+xml', charset: 'utf-8');
      case '.png':
        return ContentType('image', 'png');
      case '.jpg':
      case '.jpeg':
        return ContentType('image', 'jpeg');
      case '.webp':
        return ContentType('image', 'webp');
      case '.gif':
        return ContentType('image', 'gif');
      case '.woff':
        return ContentType('font', 'woff');
      case '.woff2':
        return ContentType('font', 'woff2');
      case '.ttf':
        return ContentType('font', 'ttf');
      case '.otf':
        return ContentType('font', 'otf');
      case '.mp3':
        return ContentType('audio', 'mpeg');
      case '.m4a':
        return ContentType('audio', 'mp4');
      case '.aac':
        return ContentType('audio', 'aac');
      case '.wav':
        return ContentType('audio', 'wav');
      case '.ogg':
        return ContentType('audio', 'ogg');
      case '.mp4':
        return ContentType('video', 'mp4');
      case '.mov':
        return ContentType('video', 'quicktime');
      case '.webm':
        return ContentType('video', 'webm');
      case '.wasm':
        return ContentType('application', 'wasm');
      case '.glb':
        return ContentType('model', 'gltf-binary');
      default:
        return ContentType.binary;
    }
  }
}
