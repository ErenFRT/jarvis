import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis/actions.dart';

void main() {
  test('cevaptaki komutlar ayıklanır', () {
    final r = parseReply(
        'Tamam, alarmı kurdum.\n<action>{"type":"set_alarm","hour":7,"minute":30,"device":"phone"}</action>');
    expect(r.text, 'Tamam, alarmı kurdum.');
    expect(r.actions.length, 1);
    expect(r.actions.first['type'], 'set_alarm');
    expect(r.actions.first['hour'], 7);
  });

  test('bozuk komut yok sayılır', () {
    final r = parseReply('Merhaba <action>{bozuk</action>');
    expect(r.text, 'Merhaba');
    expect(r.actions, isEmpty);
  });
}
