import 'package:shared_preferences/shared_preferences.dart';

import 'app_storage.dart';

/// Penyimpanan persisten Android/iOS.
///
/// Nilai dibaca sekali pada [init] lalu dilayani dari cache sinkron, sehingga
/// `ApiClient` tetap bisa membaca token di konstruktor. Penulisan diteruskan
/// ke `shared_preferences`; [flush] menunggu semua penulisan selesai.
class PrefsStorage extends AppStorage {
  final Map<String, String> _cache = {};
  final List<Future<void>> _pending = [];
  SharedPreferences? _prefs;

  @override
  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _prefs = prefs;
    for (final key in prefs.getKeys()) {
      // Plugin lain bisa menyimpan nilai bukan teks; `getString` akan melempar error
      // dan seluruh sesi gagal dimuat.
      final value = prefs.get(key);
      if (value is String) _cache[key] = value;
    }
  }

  @override
  String? get(String key) => _cache[key];

  @override
  void set(String key, String value) {
    _cache[key] = value;
    final prefs = _prefs;
    if (prefs == null) return;
    _track(prefs.setString(key, value).then((_) {}).catchError((_) {}));
  }

  @override
  void remove(String key) {
    _cache.remove(key);
    final prefs = _prefs;
    if (prefs == null) return;
    _track(prefs.remove(key).then((_) {}).catchError((_) {}));
  }

  @override
  void clear() {
    _cache.clear();
    final prefs = _prefs;
    if (prefs == null) return;
    _track(prefs.clear().then((_) {}).catchError((_) {}));
  }

  @override
  Future<void> flush() async {
    await Future.wait(List.of(_pending));
  }

  void _track(Future<void> write) {
    _pending.add(write);
    write.whenComplete(() => _pending.remove(write));
  }
}

AppStorage getAppStorage() => PrefsStorage();
