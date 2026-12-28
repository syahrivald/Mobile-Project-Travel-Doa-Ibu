import 'package:flutter/material.dart';

import '../core/external_launcher.dart';
import '../models/admin_tracking_models.dart';
import '../services/notification_service.dart';
import '../services/sos_alert_queue.dart';
import '../services/sos_notification_watcher.dart';
import '../services/travel_api.dart';
import 'admin_maps_page.dart';
import 'admin_profile_page.dart';
import 'widgets/admin_sos_alert_dialog.dart';

/// Shell Navigasi Bawah khusus Administrator dengan 2 Tab (Maps & Akun Admin).
/// Memuat watcher background notifikasi SOS real-time.
class AdminShellPage extends StatefulWidget {
  const AdminShellPage({
    super.key,
    required this.api,
    this.onLogout,
  });

  final TravelApi api;
  final VoidCallback? onLogout;

  @override
  State<AdminShellPage> createState() => _AdminShellPageState();
}

class _AdminShellPageState extends State<AdminShellPage> {
  int _selectedTabIndex = 0; // 0: Maps, 1: Profile Admin
  late final SosNotificationWatcher _sosWatcher;
  late final SosAlertQueue _sosQueue = SosAlertQueue(_showEmergencyAlertPopup);
  AdminSosAlert? _pendingAlert;

  /// Bertambah tiap permintaan fokus, supaya SOS yang sama bisa dibuka lagi.
  int _alertRequest = 0;

  static const Color _ink = Color(0xFF1F1F1F);

  @override
  void initState() {
    super.initState();

    // 1. Inisialisasi Service Notifikasi Lokal
    NotificationService.instance.initialize(
      onTapped: (payload) {
        if (payload == null || !payload.startsWith('sos:') || !mounted) return;
        // Langsung fokus ke pelapor SOS yang notifikasinya diketuk.
        final alert = _sosQueue.find(int.tryParse(payload.substring(4)));
        if (alert != null) {
          _focusOnAlert(alert);
        } else {
          setState(() => _selectedTabIndex = 0);
        }
      },
    );

    // 2. Setup Watcher Pengawas SOS Real-time dari Backend
    _sosWatcher = SosNotificationWatcher(
      api: widget.api,
      onNewSosAlert: (alert) {
        if (!mounted) return;
        _sosQueue.add(alert);
      },
    );
    _sosWatcher.start();
  }

  @override
  void dispose() {
    _sosWatcher.stop();
    super.dispose();
  }

  void _focusOnAlert(AdminSosAlert alert) {
    setState(() {
      _selectedTabIndex = 0;
      _pendingAlert = alert;
      _alertRequest++;
    });
  }

  /// Hasil `false` bila pengguna membuka lokasi: SOS lain ditahan agar tidak
  /// menutupi peta, tetapi tetap diingatkan.
  Future<bool> _showEmergencyAlertPopup(AdminSosAlert alert) async {
    if (!mounted) return false;
    var openedLocation = false;
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        void openLocation() {
          openedLocation = true;
          Navigator.of(ctx).pop();
          _focusOnAlert(alert);
        }

        return AdminSosAlertDialog(
        alert: alert,
        api: widget.api,
        onViewLocation: openLocation,
        onCallJemaah: () => ExternalLauncher.call(context, alert.phone, name: alert.jemaahName),
        onCallMuthawwif: () => ExternalLauncher.call(
          context,
          alert.muthawwifPhone,
          name: alert.muthawwifName ?? 'muthawwif',
        ),
        );
      },
    );
    if (!mounted) return false;
    if (openedLocation && _sosQueue.waitingCount > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 12),
          content: Text('Masih ada ${_sosQueue.waitingCount} laporan SOS lain.'),
          action: SnackBarAction(label: 'Lihat', onPressed: _sosQueue.showNext),
        ),
      );
    }
    return !openedLocation;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          // Konten Halaman sesuai Tab Aktif
          IndexedStack(
            index: _selectedTabIndex,
            children: [
              AdminMapsPage(
                api: widget.api,
                focusAlert: _pendingAlert,
                focusRequest: _alertRequest,
                isActive: _selectedTabIndex == 0,
              ),
              AdminProfilePage(
                api: widget.api,
                onLogout: widget.onLogout ?? () {},
              ),
            ],
          ),

          // Floating Capsule Bottom Navigation Bar (Gambar 1, 3, 4)
          Positioned(
            left: 0,
            right: 0,
            bottom: 24,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFFE4DFD8),
                  borderRadius: BorderRadius.circular(36),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.12),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Tab 0: Maps
                    _buildNavItem(
                      index: 0,
                      icon: Icons.map_outlined,
                      activeIcon: Icons.map_rounded,
                      tooltip: 'Peta Lapangan',
                    ),
                    const SizedBox(width: 24),

                    // Tab 1: Akun / Profil Admin
                    _buildNavItem(
                      index: 1,
                      icon: Icons.person_outline_rounded,
                      activeIcon: Icons.person_rounded,
                      tooltip: 'Profil Administrator',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNavItem({
    required int index,
    required IconData icon,
    required IconData activeIcon,
    required String tooltip,
  }) {
    final bool isSelected = _selectedTabIndex == index;

    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: () => setState(() => _selectedTabIndex = index),
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(
            isSelected ? activeIcon : icon,
            color: isSelected ? _ink : Colors.grey.shade600,
            size: 26,
          ),
        ),
      ),
    );
  }
}
