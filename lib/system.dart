import 'dart:convert';
import 'dart:io';

/// Bilgisayarın anlık durumu.
class SysInfo {
  final double? cpu; // %
  final double? ramUsed; // %
  final double ramTotalGb;
  final double? diskUsed; // %
  final double diskFreeGb;
  final int? battery; // %
  final bool charging;

  SysInfo({
    this.cpu,
    this.ramUsed,
    this.ramTotalGb = 0,
    this.diskUsed,
    this.diskFreeGb = 0,
    this.battery,
    this.charging = false,
  });

  String get summary {
    final parts = <String>[];
    if (cpu != null) parts.add('işlemci %${cpu!.round()}');
    if (ramUsed != null) {
      parts.add('RAM %${ramUsed!.round()} dolu (${ramTotalGb.toStringAsFixed(0)} GB)');
    }
    if (diskUsed != null) parts.add('C: diski %${diskUsed!.round()} dolu, ${diskFreeGb.toStringAsFixed(0)} GB boş');
    if (battery != null) parts.add('pil %$battery${charging ? ' (şarj oluyor)' : ''}');
    return parts.isEmpty ? 'Sistem bilgisi alınamadı.' : parts.join(', ');
  }
}

String _ps(String script) => script.replaceAll('\n', ' ');

Future<String> _powershell(String script) async {
  final r = await Process.run(
    'powershell',
    ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', _ps(script)],
  ).timeout(const Duration(seconds: 15));
  return '${r.stdout}'.trim();
}

class SystemTools {
  static Future<SysInfo?> info() async {
    if (!Platform.isWindows) return null;
    try {
      final out = await _powershell(r'''
$os=Get-CimInstance Win32_OperatingSystem;
$cpu=(Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average).Average;
$d=Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'";
$b=Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Select-Object -First 1;
[pscustomobject]@{cpu=$cpu;ramTotal=$os.TotalVisibleMemorySize;ramFree=$os.FreePhysicalMemory;
diskTotal=$d.Size;diskFree=$d.FreeSpace;battery=$b.EstimatedChargeRemaining;status=$b.BatteryStatus} | ConvertTo-Json -Compress
''');
      final j = jsonDecode(out);
      double? n(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v');
      final ramTotal = n(j['ramTotal']);
      final ramFree = n(j['ramFree']);
      final diskTotal = n(j['diskTotal']);
      final diskFree = n(j['diskFree']);
      final bat = n(j['battery']);
      final status = n(j['status']);
      return SysInfo(
        cpu: n(j['cpu']),
        ramUsed: (ramTotal != null && ramFree != null && ramTotal > 0)
            ? (1 - ramFree / ramTotal) * 100
            : null,
        ramTotalGb: (ramTotal ?? 0) / 1024 / 1024,
        diskUsed: (diskTotal != null && diskFree != null && diskTotal > 0)
            ? (1 - diskFree / diskTotal) * 100
            : null,
        diskFreeGb: (diskFree ?? 0) / 1024 / 1024 / 1024,
        battery: bat?.round(),
        charging: status == 2 || status == 6 || status == 7 || status == 8 || status == 9,
      );
    } catch (_) {
      return null;
    }
  }

  static const _mediaKeys = {
    'play_pause': 179,
    'next': 176,
    'previous': 177,
    'stop': 178,
    'volume_up': 175,
    'volume_down': 174,
    'mute': 173,
  };

  /// Medya tuşlarına basar (Spotify, YouTube, tarayıcı... hangisi çalıyorsa).
  static Future<String> media(String action, int steps) async {
    if (!Platform.isWindows) return 'Medya kontrolü şimdilik bilgisayarda çalışıyor.';
    final key = _mediaKeys[action];
    if (key == null) return 'Bilinmeyen medya komutu: $action';
    final n = (action == 'volume_up' || action == 'volume_down') ? steps.clamp(1, 50) : 1;
    try {
      await _powershell(
          '\$w=New-Object -ComObject WScript.Shell; for(\$i=0;\$i -lt $n;\$i++){\$w.SendKeys([char]$key)}');
      switch (action) {
        case 'play_pause':
          return 'Oynat/durdur yapıldı.';
        case 'next':
          return 'Sonraki parçaya geçildi.';
        case 'previous':
          return 'Önceki parçaya geçildi.';
        case 'stop':
          return 'Durduruldu.';
        case 'volume_up':
          return 'Ses açıldı.';
        case 'volume_down':
          return 'Ses kısıldı.';
        default:
          return 'Ses kapatıldı/açıldı.';
      }
    } catch (e) {
      return 'Medya komutu çalışmadı: $e';
    }
  }

  /// Ekran görüntüsünü JPEG olarak alır (sadece Windows).
  static Future<File?> screenshot() async {
    if (!Platform.isWindows) return null;
    final path =
        '${Directory.systemTemp.path}${Platform.pathSeparator}jarvis_screen_${DateTime.now().millisecondsSinceEpoch}.jpg';
    try {
      await _powershell('''
Add-Type -AssemblyName System.Windows.Forms,System.Drawing;
\$b=[System.Windows.Forms.SystemInformation]::VirtualScreen;
\$bmp=New-Object System.Drawing.Bitmap \$b.Width,\$b.Height;
\$g=[System.Drawing.Graphics]::FromImage(\$bmp);
\$g.CopyFromScreen(\$b.Left,\$b.Top,0,0,\$bmp.Size);
\$bmp.Save('$path',[System.Drawing.Imaging.ImageFormat]::Jpeg);
''');
      final f = File(path);
      return f.existsSync() ? f : null;
    } catch (_) {
      return null;
    }
  }
}
