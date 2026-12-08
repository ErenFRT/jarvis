import 'dart:async';

import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../controller.dart';
import '../live.dart';
import '../widgets/orb.dart';
import '../widgets/panels.dart';
import 'pair_screen.dart';
import 'scan_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  final JarvisController c;
  const HomeScreen({super.key, required this.c});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final _input = TextEditingController();
  final _stt = SpeechToText();
  bool _sttReady = false;
  bool _listening = false;
  StreamSubscription<String>? _noticeSub;

  JarvisController get c => widget.c;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _noticeSub = c.notices.listen((s) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(s)));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) c.reconnect();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _noticeSub?.cancel();
    _input.dispose();
    super.dispose();
  }

  void _send() {
    final t = _input.text;
    _input.clear();
    c.send(t);
  }

  /// Telefonda: Android ses tanıma ile yazdırır. Bilgisayarda: sesli sohbeti (küreyi) açar.
  Future<void> _mic() async {
    if (c.isDesktop) {
      await c.toggleLive();
      return;
    }
    if (_listening) {
      await _stt.stop();
      setState(() => _listening = false);
      return;
    }
    if (!_sttReady) {
      try {
        _sttReady = await _stt.initialize(
          onStatus: (s) {
            if ((s == 'done' || s == 'notListening') && mounted) {
              setState(() => _listening = false);
            }
          },
          onError: (_) {
            if (mounted) setState(() => _listening = false);
          },
        );
      } catch (_) {
        _sttReady = false;
      }
      if (!_sttReady) {
        await c.toggleLive();
        return;
      }
    }
    await c.stopSpeaking();
    setState(() => _listening = true);
    await _stt.listen(
      localeId: 'tr_TR',
      onResult: (r) {
        if (!mounted) return;
        setState(() => _input.text = r.recognizedWords);
        if (r.finalResult) {
          final t = r.recognizedWords;
          _input.clear();
          setState(() => _listening = false);
          c.send(t);
        }
      },
    );
  }

  void _openLink() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => c.isDesktop ? PairScreen(c: c) : ScanScreen(c: c),
    ));
  }

  void _openSettings() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => SettingsScreen(c: c)));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        return LayoutBuilder(builder: (context, box) {
          final wide = box.maxWidth >= 1000;
          final leftPanels = [
            const ClockCard(),
            TimerCard(c: c),
            RemindersCard(c: c),
            if (c.isDesktop) SystemCard(c: c),
          ];
          final rightPanels = [
            WeatherCard(c: c),
            CalendarCard(c: c),
            EventsCard(c: c),
            LinkCard(c: c, onPair: _openLink),
          ];
          return Scaffold(
            appBar: AppBar(
              backgroundColor: Colors.transparent,
              elevation: 0,
              title: Row(
                children: [
                  const Text('J A R V I S',
                      style: TextStyle(fontWeight: FontWeight.w700, letterSpacing: 2)),
                  const SizedBox(width: 14),
                  _StatusChip(c: c),
                ],
              ),
              actions: [
                IconButton(
                  tooltip: c.live == null
                      ? 'Mikrofonu aç (sesli sohbet)'
                      : (c.micMuted ? 'Mikrofonu aç' : 'Mikrofonu kapat'),
                  icon: Icon(
                    c.live != null && !c.micMuted ? Icons.mic : Icons.mic_off,
                    color: c.live != null && !c.micMuted ? const Color(0xFF00FF88) : null,
                  ),
                  onPressed: c.toggleMic,
                ),
                IconButton(
                  tooltip: c.sleeping ? 'Jarvis\'i uyandır' : 'Jarvis\'i uyut',
                  icon: Icon(c.sleeping ? Icons.wb_sunny_outlined : Icons.bedtime_outlined),
                  onPressed: c.toggleSleep,
                ),
                if (!wide)
                  Builder(
                    builder: (ctx) => IconButton(
                      tooltip: 'Pano',
                      icon: const Icon(Icons.dashboard_outlined),
                      onPressed: () => Scaffold.of(ctx).openEndDrawer(),
                    ),
                  ),
                IconButton(
                  tooltip: c.isDesktop ? 'Telefonu eşleştir' : 'Bilgisayarı eşleştir',
                  icon: Icon(c.isDesktop ? Icons.qr_code_2 : Icons.qr_code_scanner),
                  onPressed: _openLink,
                ),
                IconButton(
                  tooltip: 'Ayarlar',
                  icon: const Icon(Icons.settings_outlined),
                  onPressed: _openSettings,
                ),
              ],
            ),
            endDrawer: wide
                ? null
                : Drawer(
                    backgroundColor: const Color(0xFF020C0C),
                    child: SafeArea(
                      child: ListView(
                        padding: const EdgeInsets.all(14),
                        children: [...leftPanels, ...rightPanels],
                      ),
                    ),
                  ),
            body: Container(
              decoration: const BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0, -0.2),
                  radius: 1.1,
                  colors: [Color(0xFF062626), Color(0xFF020A0A)],
                ),
              ),
              child: SafeArea(
                top: false,
                child: wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            width: 290,
                            child: ListView(
                                padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
                                children: leftPanels),
                          ),
                          Expanded(child: _center(wide: true)),
                          SizedBox(
                            width: 310,
                            child: ListView(
                                padding: const EdgeInsets.fromLTRB(8, 8, 16, 16),
                                children: rightPanels),
                          ),
                        ],
                      )
                    : _center(wide: false),
              ),
            ),
          );
        });
      },
    );
  }

  Widget _center({required bool wide}) {
    final s = c.live;
    return LayoutBuilder(builder: (context, box) {
      final orbSize = (box.maxHeight * (wide ? 0.42 : 0.34)).clamp(150.0, 380.0);
      return Column(
        children: [
          const SizedBox(height: 8),
          if (c.settings.apiKey.trim().isEmpty && c.settings.liveApiKey.isEmpty)
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
              decoration: BoxDecoration(
                color: const Color(0xFF3A2A00),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Expanded(child: Text('Başlamak için yapay zeka API anahtarını ekle.')),
                  TextButton(onPressed: _openSettings, child: const Text('Ayarlar')),
                ],
              ),
            ),
          JarvisOrb(
            session: s,
            onTap: c.toggleLive,
            size: orbSize,
            sleeping: c.sleeping,
            muted: c.micMuted,
          ),
          const SizedBox(height: 6),
          _LiveCaption(session: s, sleeping: c.sleeping, muted: c.micMuted),
          const SizedBox(height: 8),
          Expanded(child: _chat()),
          if (c.busy && c.streamingText.isEmpty)
            const LinearProgressIndicator(minHeight: 2, color: jarvisCyanColor),
          _inputBar(),
        ],
      );
    });
  }

  Widget _chat() {
    final msgs = c.messages;
    final extra = c.streamingText.isNotEmpty ? 1 : 0;
    if (msgs.isEmpty && extra == 0) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Küreye dokun ve konuş, ya da aşağıya yaz.\n"Bilgisayarda Chrome\'u aç", "10 dakikalık zamanlayıcı kur", "yarın 9\'da toplantıyı hatırlat"…',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white38),
          ),
        ),
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView.builder(
          reverse: true,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          itemCount: msgs.length + extra,
          itemBuilder: (context, i) {
            if (extra == 1 && i == 0) {
              return _Bubble(
                text: c.streamingText,
                user: false,
                device: c.deviceName,
                streaming: true,
              );
            }
            final m = msgs[msgs.length - 1 - (i - extra)];
            return _Bubble(text: m.text, user: m.isUser, device: m.device);
          },
        ),
      ),
    );
  }

  Widget _inputBar() {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 12),
          child: Row(
            children: [
              IconButton(
                tooltip: c.isDesktop ? 'Sesli sohbet' : 'Konuş',
                onPressed: _mic,
                icon: Icon(_listening || c.live != null ? Icons.stop : Icons.mic),
                style: (_listening || c.live != null)
                    ? IconButton.styleFrom(backgroundColor: Colors.redAccent)
                    : null,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _input,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  decoration: InputDecoration(
                    hintText: _listening ? 'Dinliyorum…' : "Jarvis'e yaz…",
                    hintStyle: const TextStyle(color: Colors.white30),
                    filled: true,
                    fillColor: const Color(0x14FFFFFF),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: const BorderSide(color: Color(0x1F00D4C0)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: const BorderSide(color: Color(0x1F00D4C0)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: const BorderSide(color: Color(0x6600D4C0)),
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Gönder',
                color: jarvisCyanColor,
                onPressed: c.busy ? null : _send,
                icon: const Icon(Icons.arrow_upward),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Kürenin altındaki durum yazısı ve canlı konuşma metni.
class _LiveCaption extends StatelessWidget {
  final LiveSession? session;
  final bool sleeping;
  final bool muted;
  const _LiveCaption({required this.session, required this.sleeping, required this.muted});

  @override
  Widget build(BuildContext context) {
    final s = session;
    if (sleeping) {
      return const Text('UYKUDA · UYANDIRMAK İÇİN DOKUN',
          style: TextStyle(letterSpacing: 3, fontSize: 12, color: Colors.white38));
    }
    if (s == null) {
      return Text(orbStatus(null),
          style: const TextStyle(letterSpacing: 3, fontSize: 12, color: Colors.white54));
    }
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final color = orbColor(s.state);
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            children: [
              Text(
                  muted && s.state == LiveState.listening
                      ? 'MİKROFON KAPALI'
                      : orbStatus(s.state),
                  style: TextStyle(letterSpacing: 3, fontSize: 12, color: color)),
              if (s.state == LiveState.error && s.error.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(s.error,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.redAccent, fontSize: 13)),
                ),
              if (s.lastLatencyMs != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text('Yanıt süresi: ${(s.lastLatencyMs! / 1000).toStringAsFixed(1)} sn',
                      style: const TextStyle(color: Colors.white30, fontSize: 11)),
                ),
              if (s.jarvisText.isNotEmpty || s.userText.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    s.jarvisText.isNotEmpty ? s.jarvisText : s.userText,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: s.jarvisText.isNotEmpty ? Colors.white : Colors.white54),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _StatusChip extends StatelessWidget {
  final JarvisController c;
  const _StatusChip({required this.c});

  @override
  Widget build(BuildContext context) {
    final String label;
    if (c.linked) {
      label = c.isDesktop ? 'Telefon bağlı' : 'PC bağlı';
    } else if (c.isDesktop) {
      label = 'Telefon bağlı değil';
    } else if (c.pairing == null) {
      label = 'Eşleşmedi';
    } else {
      label = 'PC bağlı değil';
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.circle, size: 9, color: c.linked ? Colors.greenAccent : Colors.grey),
        const SizedBox(width: 5),
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.white60)),
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  final String text;
  final bool user;
  final String device;
  final bool streaming;
  const _Bubble({
    required this.text,
    required this.user,
    required this.device,
    this.streaming = false,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: user ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 560),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: user ? const Color(0xFF0A3A36) : const Color(0xCC061818),
          borderRadius: BorderRadius.circular(16),
          border: user ? null : Border.all(color: const Color(0x3300D4C0)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            streaming ? Text('$text ▍') : SelectableText(text),
            if (user)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Icon(
                  device == 'pc' ? Icons.computer : Icons.smartphone,
                  size: 12,
                  color: Colors.white38,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
