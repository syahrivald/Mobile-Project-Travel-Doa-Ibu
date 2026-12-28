import '../models/admin_tracking_models.dart';

/// Antrean dialog SOS: hanya satu dialog tampil pada satu waktu. Tanpa ini,
/// beberapa SOS yang masuk bersamaan menumpuk dialog di atas dialog.
class SosAlertQueue {
  SosAlertQueue(this._show);

  /// Menampilkan satu dialog; selesai saat dialog ditutup. Hasil `false` berarti
  /// admin/muthawwif sedang menangani laporan ini, jadi sisanya ditahan dulu.
  final Future<bool> Function(AdminSosAlert alert) _show;

  final List<AdminSosAlert> _waiting = [];
  final Map<int, AdminSosAlert> _known = {};
  bool _showing = false;

  int get waitingCount => _waiting.length;

  AdminSosAlert? find(int? id) => id == null ? null : _known[id];

  void add(AdminSosAlert alert) {
    _known[alert.id] = alert;
    _waiting.add(alert);
    showNext();
  }

  Future<void> showNext() async {
    if (_showing) return;
    _showing = true;
    try {
      while (_waiting.isNotEmpty) {
        if (!await _show(_waiting.removeAt(0))) break;
      }
    } finally {
      _showing = false;
    }
  }
}
