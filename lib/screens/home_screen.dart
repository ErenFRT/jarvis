import 'dart:async';

import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../controller.dart';
import '../models.dart';
import 'live_screen.dart';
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

  Future<void> _toggleMic() async {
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
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Ses tanıma bu cihazda kullanılamıyor. Yazarak konuşabilirsin.')));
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

  void _openLive() {
    final blocker = c.liveBlocker();
    if (blocker != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(blocker),
        action: SnackBarAction(label: 'Ayarlar', onPressed: _openSettings),
      ));
      return;
    }
    if (_listening) {
      _stt.stop();
      setState(() => _listening = false);
    }
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => LiveScreen(c: c)));
  }

  void _openSettings() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => SettingsScreen(c: c)));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final msgs = c.messages;
        final scheme = Theme.of(context).colorScheme;
        return Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                const Text('JARVIS', style: TextStyle(letterSpacing: 6, fontWeight: FontWeight.w700)),
                const SizedBox(width: 12),
                _StatusChip(linked: c.linked, isDesktop: c.isDesktop, paired: c.pairing != null),
              ],
            ),
            actions: [
              IconButton(
                tooltip: c.isDesktop ? 'Telefonu eşleştir' : 'Bilgisayarı eşleştir',
                icon: Icon(c.isDesktop ? Icons.qr_code_2 : Icons.qr_code_scanner),
                onPressed: _openLink,
              ),
              IconButton(
                tooltip: 'Ayarlar',
                icon: const Icon(Icons.settings),
                onPressed: _openSettings,
              ),
            ],
          ),
          body: Column(
            children: [
              if (c.settings.apiKey.trim().isEmpty)
                Container(
                  width: double.infinity,
                  color: const Color(0xFF3A2A00),
                  padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text('Başlamak için yapay zeka API anahtarını ekle.'),
                      ),
                      TextButton(onPressed: _openSettings, child: const Text('Ayarlar')),
                    ],
                  ),
                ),
              Expanded(
                child: msgs.isEmpty
                    ? const _Empty()
                    : ListView.builder(
                        reverse: true,
                        padding: const EdgeInsets.all(12),
                        itemCount: msgs.length,
                        itemBuilder: (context, i) => _Bubble(m: msgs[msgs.length - 1 - i]),
                      ),
              ),
              if (c.busy) LinearProgressIndicator(minHeight: 2, color: scheme.primary),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
                  child: Row(
                    children: [
                      IconButton.filled(
                        tooltip: 'Canlı sesli sohbet',
                        onPressed: _openLive,
                        icon: const Icon(Icons.graphic_eq),
                      ),
                      const SizedBox(width: 4),
                      IconButton.filledTonal(
                        tooltip: 'Konuş',
                        onPressed: _toggleMic,
                        icon: Icon(_listening ? Icons.stop : Icons.mic),
                        style: _listening
                            ? IconButton.styleFrom(backgroundColor: Colors.redAccent)
                            : null,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: TextField(
                          controller: _input,
                          minLines: 1,
                          maxLines: 4,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _send(),
                          decoration: InputDecoration(
                            hintText: _listening ? 'Dinliyorum…' : 'Jarvis\'e bir şey söyle…',
                            border: const OutlineInputBorder(
                              borderRadius: BorderRadius.all(Radius.circular(24)),
                            ),
                            contentPadding:
                                const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton.filled(
                        tooltip: 'Gönder',
                        onPressed: c.busy ? null : _send,
                        icon: const Icon(Icons.send),
                      ),
                    ],
                  ),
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
  final bool linked;
  final bool isDesktop;
  final bool paired;
  const _StatusChip({required this.linked, required this.isDesktop, required this.paired});

  @override
  Widget build(BuildContext context) {
    final String label;
    if (linked) {
      label = isDesktop ? 'Telefon bağlı' : 'PC bağlı';
    } else if (isDesktop) {
      label = 'Telefon bağlı değil';
    } else if (!paired) {
      label = 'Eşleşmedi';
    } else {
      label = 'PC bağlı değil';
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.circle, size: 10, color: linked ? Colors.greenAccent : Colors.grey),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.white70)),
      ],
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 120,
              height: 120,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFF00D1FF), width: 3),
                boxShadow: const [
                  BoxShadow(color: Color(0x6600D1FF), blurRadius: 40, spreadRadius: 4),
                ],
              ),
            ),
            const SizedBox(height: 24),
            const Text('Merhaba, ben Jarvis.', style: TextStyle(fontSize: 20)),
            const SizedBox(height: 8),
            const Text(
              'Dalga simgesine basıp benimle canlı konuşabilir, mikrofona basabilir ya da yazabilirsin. "Yarın 7\'de alarm kur", "bilgisayarda Chrome\'u aç" gibi şeyler isteyebilirsin.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white60),
            ),
          ],
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  final ChatMessage m;
  const _Bubble({required this.m});

  @override
  Widget build(BuildContext context) {
    final user = m.isUser;
    return Align(
      alignment: user ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 560),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: user ? const Color(0xFF0E4A5C) : const Color(0xFF141C2E),
          borderRadius: BorderRadius.circular(16),
          border: user ? null : Border.all(color: const Color(0x3300D1FF)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            SelectableText(m.text),
            if (user)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Icon(
                  m.device == 'pc' ? Icons.computer : Icons.smartphone,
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
