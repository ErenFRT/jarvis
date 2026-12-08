// Bu dosya, `flutter create` komutunun örnek test dosyası oluşturmasını engellemek için var.
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis/models.dart';

void main() {
  test('ayarlar json gidiş-dönüş', () {
    final s = Settings.empty.copyWith(apiKey: 'abc', userName: 'Eren');
    final back = Settings.fromJson(s.toJson());
    expect(back.apiKey, 'abc');
    expect(back.userName, 'Eren');
    expect(back.liveModel, s.liveModel);
  });
}
