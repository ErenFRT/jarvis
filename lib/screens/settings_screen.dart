import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../controller.dart';
import '../llm.dart';
import '../models.dart';

class SettingsScreen extends StatefulWidget {
  final JarvisController c;
  const SettingsScreen({super.key, required this.c});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late String _provider;
  late bool _speak;
  late final TextEditingController _key;
  late final TextEditingController _model;
  late final TextEditingController _name;
  late final TextEditingController _liveKey;
  late final TextEditingController _liveModel;
  late final TextEditingController _city;
  late final TextEditingController _ics;
  final _cName = TextEditingController();
  final _cPhone = TextEditingController();
  late String _calProvider;
  late String _voice;
  bool _showKey = false;

  static const _voices = {
    'Charon': 'Charon (erkek, derin)',
    'Orus': 'Orus (erkek, sakin)',
    'Fenrir': 'Fenrir (erkek, enerjik)',
    'Puck': 'Puck (erkek, neşeli)',
    'Kore': 'Kore (kadın, net)',
    'Aoede': 'Aoede (kadın, yumuşak)',
    'Leda': 'Leda (kadın, genç)',
    'Zephyr': 'Zephyr (kadın, parlak)',
  };

  JarvisController get c => widget.c;

  @override
  void initState() {
    super.initState();
    final s = c.settings;
    _provider = Llm.providers.containsKey(s.provider) ? s.provider : 'gemini';
    _speak = s.speak;
    _key = TextEditingController(text: s.apiKey);
    _model = TextEditingController(text: s.model);
    _name = TextEditingController(text: s.userName);
    _liveKey = TextEditingController(text: s.liveKey);
    _liveModel = TextEditingController(text: s.liveModel);
    _city = TextEditingController(text: s.city);
    _ics = TextEditingController(text: s.icsUrl);
    _calProvider = s.calendarProvider == 'outlook' ? 'outlook' : 'google';
    _voice = _voices.containsKey(s.voice) ? s.voice : 'Charon';
  }

  @override
  void dispose() {
    _key.dispose();
    _model.dispose();
    _name.dispose();
    _liveKey.dispose();
    _liveModel.dispose();
    _city.dispose();
    _ics.dispose();
    _cName.dispose();
    _cPhone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final lm = _liveModel.text.trim();
    await c.saveSettings(c.settings.copyWith(
      provider: _provider,
      apiKey: _key.text.trim(),
      model: _model.text.trim(),
      userName: _name.text.trim(),
      speak: _speak,
      liveKey: _liveKey.text.trim(),
      liveModel: lm.isEmpty ? Settings.defaultLiveModel : lm,
      voice: _voice,
      city: _city.text.trim().isEmpty ? Settings.defaultCity : _city.text.trim(),
      icsUrl: _ics.text.trim(),
      calendarProvider: _calProvider,
    ));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(c.linked ? 'Kaydedildi ve diğer cihaza gönderildi.' : 'Kaydedildi.'),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Ayarlar'),
        actions: [
          TextButton.icon(onPressed: _save, icon: const Icon(Icons.save), label: const Text('Kaydet')),
        ],
      ),
      body: ListenableBuilder(
        listenable: c,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const _Header('Yapay zeka'),
            Row(
              children: [
                const Text('Sağlayıcı:  '),
                DropdownButton<String>(
                  value: _provider,
                  items: Llm.providers.entries
                      .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
                      .toList(),
                  onChanged: (v) => setState(() => _provider = v ?? 'gemini'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _key,
              obscureText: !_showKey,
              decoration: InputDecoration(
                labelText: 'API anahtarı',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility),
                  onPressed: () => setState(() => _showKey = !_showKey),
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => launchUrl(Uri.parse(Llm.keyUrls[_provider]!),
                    mode: LaunchMode.externalApplication),
                icon: const Icon(Icons.open_in_new, size: 16),
                label: Text(_provider == 'gemini'
                    ? 'Ücretsiz Gemini anahtarı al'
                    : 'API anahtarı nereden alınır?'),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _model,
              decoration: InputDecoration(
                labelText: 'Model (boş bırakılabilir)',
                hintText: Llm.defaultModels[_provider],
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Anahtar sadece bu cihazda ve eşleştiğin cihazlarda saklanır; başka hiçbir yere gönderilmez.',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
            const _Header('Canlı sesli sohbet'),
            const Text(
              'Gerçek zamanlı konuşma Gemini Live ile çalışır. Gemini anahtarı ücretsiz alınabilir.',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
            const SizedBox(height: 8),
            if (_provider != 'gemini') ...[
              TextField(
                controller: _liveKey,
                obscureText: !_showKey,
                decoration: const InputDecoration(
                  labelText: 'Gemini API anahtarı (canlı sohbet için)',
                  border: OutlineInputBorder(),
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => launchUrl(Uri.parse(Llm.keyUrls['gemini']!),
                      mode: LaunchMode.externalApplication),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('Ücretsiz Gemini anahtarı al'),
                ),
              ),
              const SizedBox(height: 8),
            ],
            Row(
              children: [
                const Text('Ses:  '),
                DropdownButton<String>(
                  value: _voice,
                  items: _voices.entries
                      .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
                      .toList(),
                  onChanged: (v) => setState(() => _voice = v ?? 'Charon'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _liveModel,
              decoration: const InputDecoration(
                labelText: 'Canlı model',
                hintText: Settings.defaultLiveModel,
                border: OutlineInputBorder(),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Jarvis konuşurken sözünü kesebileyim'),
              subtitle: const Text(
                'Kulaklıkla açık bırak. Hoparlörde Jarvis kendi sesini duyup kendini kesiyorsa kapat. (Sadece bu cihaz için)',
                style: TextStyle(fontSize: 12),
              ),
              value: c.bargeIn,
              onChanged: (v) => c.setBargeIn(v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('"Jarvis" deyince cevap ver (bekleme modu)'),
              subtitle: const Text(
                'Mikrofon açık kalır ama Jarvis sadece adını duyunca konuşur. Sessizken ses gönderilmez. (Sadece bu cihaz için)',
                style: TextStyle(fontSize: 12),
              ),
              value: c.wakeMode,
              onChanged: (v) => c.setWakeMode(v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Açılışta otomatik dinle'),
              subtitle: const Text(
                'Jarvis açılınca mikrofon kendiliğinden açılır ve seni selamlar. (Sadece bu cihaz için)',
                style: TextStyle(fontSize: 12),
              ),
              value: c.autoListen,
              onChanged: (v) => c.setAutoListen(v),
            ),
            if (c.isDesktop)
            Row(
              children: [
                const Expanded(child: Text('Ses profili')),
                DropdownButton<int>(
                  value: c.micMode.clamp(0, 2),
                  items: const [
                    DropdownMenuItem(value: 0, child: Text('1 · Windows ses sistemi (önerilen)')),
                    DropdownMenuItem(value: 1, child: Text('2 · miniaudio + SoLoud')),
                    DropdownMenuItem(value: 2, child: Text('3 · Media Foundation + SoLoud')),
                  ],
                  onChanged: (v) => c.setMicMode(v ?? 0),
                ),
              ],
            ),
            if (c.lastCrash != null)
              Text('Son çökme: ${c.lastCrash}',
                  style: const TextStyle(color: Colors.orangeAccent, fontSize: 12)),
            if (c.mediaFoundationMissing)
              const Text(
                'Bu Windows\'ta Media Foundation yok (N sürümü olabilir). Ayarlar > Uygulamalar > İsteğe bağlı özellikler > "Medya Özellik Paketi"ni kurman önerilir.',
                style: TextStyle(color: Colors.orangeAccent, fontSize: 12),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.bug_report_outlined, size: 18),
                label: const Text('Tanılama günlüğü'),
                onPressed: () {
                  final text = c.diagnostics();
                  showDialog<void>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Tanılama günlüğü'),
                      content: SizedBox(
                        width: 560,
                        height: 380,
                        child: SingleChildScrollView(
                          reverse: true,
                          child: SelectableText(text,
                              style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                        ),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () async {
                            await Clipboard.setData(ClipboardData(text: text));
                            if (ctx.mounted) Navigator.pop(ctx);
                          },
                          child: const Text('Kopyala'),
                        ),
                        TextButton(
                            onPressed: () => Navigator.pop(ctx), child: const Text('Kapat')),
                      ],
                    ),
                  );
                },
              ),
            ),
            const _Header('Sen'),
            TextField(
              controller: _name,
              decoration: const InputDecoration(
                labelText: 'Sana nasıl hitap etsin?',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _city,
              decoration: const InputDecoration(
                labelText: 'Şehir (hava durumu için)',
                hintText: Settings.defaultCity,
                border: OutlineInputBorder(),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Cevapları sesli oku'),
              value: _speak,
              onChanged: (v) => setState(() => _speak = v),
            ),
            const _Header('Takvim'),
            Row(
              children: [
                const Text('Takvim:  '),
                DropdownButton<String>(
                  value: _calProvider,
                  items: const [
                    DropdownMenuItem(value: 'google', child: Text('Google Takvim')),
                    DropdownMenuItem(value: 'outlook', child: Text('Outlook')),
                  ],
                  onChanged: (v) => setState(() => _calProvider = v ?? 'google'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _ics,
              decoration: const InputDecoration(
                labelText: 'Takvimin gizli iCal adresi (.ics)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              _calProvider == 'google'
                  ? 'Google Takvim > Ayarlar > takvimin adı > "iCal biçimindeki gizli adres". Etkinlik eklerken Google Takvim hazır açılır.'
                  : 'Outlook.com > Ayarlar > Takvim > Paylaşılan takvimler > Takvim yayımla > ICS bağlantısı. Etkinlik eklerken Outlook hazır açılır.',
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
            const _Header('Rehber (WhatsApp)'),
            for (final e in c.settings.contacts.entries)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.person_outline),
                title: Text(e.key),
                subtitle: Text('+${e.value}'),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => c.deleteContact(e.key),
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _cName,
                    decoration: const InputDecoration(labelText: 'Ad', isDense: true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _cPhone,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(labelText: 'Telefon', isDense: true),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.person_add_alt),
                  onPressed: () {
                    final msg = c.saveContact(_cName.text, _cPhone.text);
                    _cName.clear();
                    _cPhone.clear();
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
                  },
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text('Jarvis\'e "Ahmet\'in numarası 0555... kaydet" de diyebilirsin.',
                style: TextStyle(color: Colors.white54, fontSize: 12)),
            const _Header('Jarvis\'in hafızası'),
            if (c.activeMemory.isEmpty)
              const Text(
                'Henüz bir şey hatırlamıyor. Ona "bunu hatırla: …" diyebilirsin.',
                style: TextStyle(color: Colors.white54),
              ),
            for (final m in c.activeMemory)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.memory),
                title: Text(m.text),
                trailing: IconButton(
                  tooltip: 'Unut',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => c.deleteMemory(m.id),
                ),
              ),
            const _Header('Eşleşme'),
            if (c.isDesktop)
              Text(c.linked
                  ? 'Bağlı telefon: ${c.host?.clientCount ?? 0}'
                  : 'Bağlı telefon yok. Ana ekrandaki QR simgesinden eşleştirebilirsin.')
            else if (c.pairing == null)
              const Text('Bir bilgisayarla eşleşmedin. Ana ekrandaki QR simgesine bas.')
            else
              Row(
                children: [
                  Expanded(
                    child: Text(c.linked
                        ? 'Bilgisayara bağlı.'
                        : 'Eşleşti ama şu an bağlı değil (aynı Wi-Fi\'da mısın?).'),
                  ),
                  TextButton(onPressed: c.unpair, child: const Text('Eşleşmeyi kaldır')),
                ],
              ),
            const _Header('Sohbet'),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Sohbet geçmişi silinsin mi?'),
                      content: const Text(
                          'Eşleşmiş tüm cihazlardan silinir. Hafıza silinmez.'),
                      actions: [
                        TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('Vazgeç')),
                        FilledButton(
                            onPressed: () => Navigator.pop(ctx, true), child: const Text('Sil')),
                      ],
                    ),
                  );
                  if (ok == true) await c.clearHistory();
                },
                icon: const Icon(Icons.delete_sweep),
                label: const Text('Sohbet geçmişini sil'),
              ),
            ),
            const SizedBox(height: 24),
            Center(
              child: TextButton(
                onPressed: () =>
                    launchUrl(Uri.parse(releasesUrl), mode: LaunchMode.externalApplication),
                child: const Text('Jarvis v0.4.3 · Güncellemeleri GitHub\'da gör'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final String text;
  const _Header(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 8),
        child: Text(
          text.toUpperCase(),
          style: TextStyle(
            letterSpacing: 2,
            fontSize: 12,
            color: Theme.of(context).colorScheme.primary,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
}
