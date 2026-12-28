import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:latlong2/latlong.dart';

import '../core/external_launcher.dart';
import '../models/admin_tracking_models.dart';
import '../services/travel_api.dart';
import 'widgets/admin_group_list_sheet.dart';
import 'widgets/admin_jemaah_detail_sheet.dart';
import 'widgets/admin_map_markers.dart';
import 'widgets/admin_muthawwif_sheet.dart';
import 'widgets/admin_sos_alert_dialog.dart';
import 'widgets/osm_tile_layer.dart';

enum AdminMapsMode {
  overview,
  muthawwif,
  jemaah,
}

/// Halaman Peta Administrasi & Monitoring Lapangan (Gambar 1, 2, 3, 4).
class AdminMapsPage extends StatefulWidget {
  const AdminMapsPage({
    super.key,
    required this.api,
    this.initialAlert,
    this.initialGroupId,
    this.focusAlert,
    this.focusRequest = 0,
    this.isActive = true,
    this.refreshInterval = const Duration(seconds: 30),
  });

  final TravelApi api;
  final AdminSosAlert? initialAlert;
  final int? initialGroupId;

  /// SOS yang diminta dibuka dari dialog/notifikasi. [focusRequest] berubah setiap
  /// permintaan baru.
  final AdminSosAlert? focusAlert;
  final int focusRequest;

  /// False saat tab lain yang tampil: penyegaran berkala dihentikan.
  final bool isActive;
  final Duration refreshInterval;

  @override
  State<AdminMapsPage> createState() => _AdminMapsPageState();
}

class _AdminMapsPageState extends State<AdminMapsPage> {
  final MapController _mapController = MapController();
  final TextEditingController _searchController = TextEditingController();

  AdminMapsMode _mode = AdminMapsMode.overview;
  String _selectedCity = 'Semua';
  String _searchQuery = '';

  bool _isLoading = true;
  bool _refreshing = false;
  bool _highContrast = false;
  Timer? _refreshTimer;
  AdminSosAlert? _alertToFocus;
  List<AdminDepartureGroupTrack> _allGroups = [];

  /// Jumlah grup yang trackernya gagal dimuat (bukan grup kosong).
  int _failedGroupCount = 0;
  List<AdminSosAlert> _sosAlerts = [];
  AdminDepartureGroupTrack? _selectedGroup;
  AdminTrackingMember? _selectedMember;

  static const Color _ink = Color(0xFF1F1F1F);
  static const Color _gold = Color(0xFFECC485);
  static const Color _sosRed = Color(0xFFD32F2F);

  // Titik default Makkah (Masjidil Haram)
  static const LatLng _makkahCenter = LatLng(21.4225, 39.8262);

  static double? _asDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }

  @override
  void initState() {
    super.initState();
    _alertToFocus = widget.focusAlert;
    _loadData();
    // Posisi jemaah bergerak: peta diperbarui berkala tanpa layar memuat.
    _refreshTimer = Timer.periodic(widget.refreshInterval, (_) {
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      final foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
      if (widget.isActive && foreground && !_isLoading) _loadData(silent: true);
    });

    if (widget.initialAlert != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _showSosPopup(widget.initialAlert!);
      });
    }
  }

  @override
  void didUpdateWidget(AdminMapsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final alert = widget.focusAlert;
    if (alert != null && widget.focusRequest != oldWidget.focusRequest) {
      if (_isLoading) {
        _alertToFocus = alert;
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focusOnSosAlert(alert);
        });
      }
    } else if (widget.isActive && !oldWidget.isActive && !_isLoading) {
      _loadData(silent: true);
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  /// [silent]: data lama tetap tampil; pilihan dan posisi peta tidak berubah, dan
  /// kegagalan tidak mengosongkan peta.
  Future<void> _loadData({bool silent = false}) async {
    if (_refreshing) return;
    _refreshing = true;
    if (!silent) setState(() => _isLoading = true);
    final previous = {for (final group in _allGroups) group.id: group};

    try {
      final rawGroups = await widget.api.getAdminDepartureGroups();
      final rawSos = await widget.api.getSosReports(status: 'received');

      final sosList = rawSos.map((s) => AdminSosAlert.fromJson(s)).toList();

      final List<AdminDepartureGroupTrack> tracks = [];
      final List<int> failedGroupIds = [];
      for (final g in rawGroups) {
        final id = (g['id'] as num?)?.toInt() ?? 0;
        final name = ((g['name'] as String?)?.trim().isNotEmpty == true)
            ? (g['name'] as String).trim()
            : 'Grup #$id';
        final pkg = g['package'] as Map<String, dynamic>?;
        final pkgName = (pkg?['name'] as String?)?.trim().isNotEmpty == true
            ? (pkg!['name'] as String).trim()
            : 'Paket belum tersedia';
        final muth = g['muthawwif'] as Map<String, dynamic>?;
        final muthName = (muth?['name'] as String?)?.trim();
        final muthPhone = muth?['phone'] as String?;
        final memberCount = (g['members_count'] as num?)?.toInt() ?? 0;

        // Ambil data tracker anggota untuk grup ini. Kegagalan TIDAK diubah
        // menjadi grup kosong: grup dilewati dan dicatat sebagai gagal muat.
        final trackerResult =
            await widget.api.getDepartureGroupTrackerStrict(id);
        if (!trackerResult.isOk) {
          final known = previous[id];
          if (silent && known != null) {
            tracks.add(known);
          } else {
            failedGroupIds.add(id);
          }
          continue;
        }
        final rawMembers =
            (trackerResult.data['members'] as List?)?.cast<Map<String, dynamic>>() ?? [];

        // Deteksi kota dari nama paket
        String city = 'Makkah';
        final lowerPkg = pkgName.toLowerCase();
        if (lowerPkg.contains('madinah')) {
          city = 'Madinah';
        } else if (lowerPkg.contains('turki') || lowerPkg.contains('istanbul')) {
          city = 'Istanbul';
        }

        // Koordinat acuan pusat grup hanya dari posisi muthawwif di payload.
        // Tidak ada titik default: grup tanpa lokasi tidak digambar di peta.
        final muthLocation = muth?['last_location'];
        final muthLocationMap = muthLocation is Map
            ? muthLocation.cast<String, dynamic>()
            : null;
        final muthLat = _asDouble(muthLocationMap?['latitude']) ??
            _asDouble(muth?['latitude']);
        final muthLon = _asDouble(muthLocationMap?['longitude']) ??
            _asDouble(muth?['longitude']);

        final members = rawMembers.map((m) {
          final memId = (m['identity']?['id'] as num?)?.toInt();
          final isSos = sosList.any((s) => s.jemaahId == memId);
          return AdminTrackingMember.fromJson(
            m,
            muthawwifLat: muthLat,
            muthawwifLon: muthLon,
            isSos: isSos,
          );
        }).toList();

        final now = DateTime.now();
        final safe = members.where((m) => m.isSafeNowAt(now)).length;
        final outOfRad = members
            .where((m) => m.radiusStatus == RadiusStatus.outOfRadius)
            .length;
        final unknownRadius = members
            .where((m) => m.radiusStatus == RadiusStatus.unknown)
            .length;
        final sosInGroup = sosList.where((s) => s.groupName == name || s.groupName == pkgName).length;

        tracks.add(AdminDepartureGroupTrack(
          id: id,
          code: name,
          packageName: pkgName,
          city: city,
          muthawwifId: (muth?['id'] as num?)?.toInt() ?? 0,
          muthawwifName: muthName,
          muthawwifPhone: muthPhone,
          muthawwifLat: muthLat,
          muthawwifLon: muthLon,
          totalJemaah: members.isNotEmpty ? members.length : memberCount,
          safeCount: safe,
          outOfRadiusCount: outOfRad,
          sosCount: sosInGroup,
          unknownRadiusCount: unknownRadius,
          members: members,
        ));
      }

      if (!mounted) return;
      // Daftar grup kosong saat penyegaran biasanya berarti request gagal.
      if (silent && rawGroups.isEmpty && previous.isNotEmpty) {
        setState(() => _sosAlerts = sosList);
        return;
      }

      setState(() {
        _allGroups = tracks;
        _failedGroupCount = failedGroupIds.length;
        _sosAlerts = sosList;
        _reselect(tracks);
        if (!silent && widget.initialGroupId != null) {
          final matches = tracks.where((g) => g.id == widget.initialGroupId).toList();
          if (matches.isNotEmpty) {
            _selectedGroup = matches.first;
            _mode = AdminMapsMode.muthawwif;
          }
        }
        _isLoading = false;
      });
      final alert = _alertToFocus;
      _alertToFocus = null;
      if (alert != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focusOnSosAlert(alert);
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    } finally {
      _refreshing = false;
    }
  }

  /// Menyambungkan pilihan pengguna ke data terbaru grup/anggota yang sama.
  void _reselect(List<AdminDepartureGroupTrack> tracks) {
    final selected = _selectedGroup;
    if (selected == null) return;
    final group = tracks.where((item) => item.id == selected.id).firstOrNull;
    if (group == null) return;
    _selectedGroup = group;
    final member = _selectedMember;
    if (member == null) return;
    _selectedMember = group.members.where((item) => item.id == member.id).firstOrNull ?? member;
  }

  List<AdminDepartureGroupTrack> get _filteredGroups {
    return _allGroups.where((g) {
      if (_selectedCity != 'Semua' && g.city != _selectedCity) {
        return false;
      }
      if (_searchQuery.isNotEmpty) {
        final query = _searchQuery.toLowerCase();
        final matchGroup = g.code.toLowerCase().contains(query) ||
            g.packageName.toLowerCase().contains(query) ||
            (g.muthawwifName ?? '').toLowerCase().contains(query);
        final matchMember = g.members.any((m) => m.name.toLowerCase().contains(query));
        return matchGroup || matchMember;
      }
      return true;
    }).toList();
  }

  AdminMapsOverview get _currentOverview {
    final groups = _filteredGroups;
    int totalJemaah = 0;
    int safeCount = 0;
    int outOfRad = 0;
    int sosCount = 0;

    for (final g in groups) {
      totalJemaah += g.totalJemaah;
      safeCount += g.safeCount;
      outOfRad += g.outOfRadiusCount;
      sosCount += g.sosCount;
    }

    return AdminMapsOverview(
      totalGroups: groups.length,
      totalJemaah: totalJemaah,
      safeCount: safeCount,
      outOfRadiusCount: outOfRad,
      sosActiveCount: sosCount,
      groups: groups,
      activeAlerts: _sosAlerts,
    );
  }

  void _showSosPopup(AdminSosAlert alert) {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AdminSosAlertDialog(
        alert: alert,
        api: widget.api,
        onViewLocation: () {
          Navigator.of(ctx).pop();
          _focusOnSosAlert(alert);
        },
        onCallJemaah: () => ExternalLauncher.call(context, alert.phone, name: alert.jemaahName),
        onCallMuthawwif: () => ExternalLauncher.call(
          context,
          alert.muthawwifPhone,
          name: alert.muthawwifName ?? 'muthawwif',
        ),
      ),
    );
  }

  void _focusOnSosAlert(AdminSosAlert alert) {
    AdminDepartureGroupTrack? targetGroup;
    AdminTrackingMember? targetMember;

    for (final g in _allGroups) {
      for (final m in g.members) {
        if (m.id == alert.jemaahId) {
          targetGroup = g;
          targetMember = m;
          break;
        }
      }
      if (targetGroup != null) break;
    }

    // Pelapor belum ada di data pelacakan: pakai data dari laporan SOS itu sendiri.
    // Jangan pernah menunjuk jemaah lain sebagai pengganti.
    targetMember ??= AdminTrackingMember(
      id: alert.jemaahId,
      name: alert.jemaahName,
      phone: alert.phone,
      latitude: alert.latitude,
      longitude: alert.longitude,
      locationText: alert.locationText,
      updatedAt: alert.createdAt,
      hasActiveSos: true,
      distanceToMuthawwifMeters: alert.distanceToMuthawwifMeters,
    );
    targetGroup ??= _allGroups.where((g) => g.code == alert.groupName).firstOrNull ??
        AdminDepartureGroupTrack(
          id: 0,
          code: alert.groupName,
          packageName: alert.groupName,
          city: '',
          muthawwifId: 0,
          muthawwifName: alert.muthawwifName,
          muthawwifPhone: alert.muthawwifPhone,
          totalJemaah: 1,
          safeCount: 0,
          outOfRadiusCount: 0,
          sosCount: 1,
          members: [targetMember],
        );

    final latitude = targetMember.latitude ?? alert.latitude;
    final longitude = targetMember.longitude ?? alert.longitude;
    setState(() {
      _selectedGroup = targetGroup;
      _selectedMember = targetMember;
      _mode = AdminMapsMode.jemaah;
    });
    if (latitude != null && longitude != null) {
      _mapController.move(LatLng(latitude, longitude), 16.5);
    }
  }

  void _selectGroup(AdminDepartureGroupTrack group) {
    setState(() {
      _selectedGroup = group;
      _mode = AdminMapsMode.muthawwif;
    });
    final lat = group.centerLatitude;
    final lon = group.centerLongitude;
    if (lat != null && lon != null) {
      _mapController.move(LatLng(lat, lon), 16.0);
      return;
    }
    for (final member in group.members) {
      if (member.latitude != null && member.longitude != null) {
        _mapController.move(
          LatLng(member.latitude!, member.longitude!),
          16.0,
        );
        return;
      }
    }
  }

  void _selectMember(AdminTrackingMember member) {
    setState(() {
      _selectedMember = member;
      _mode = AdminMapsMode.jemaah;
    });
    if (member.latitude != null && member.longitude != null) {
      _mapController.move(
        LatLng(member.latitude!, member.longitude!),
        16.8,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final overview = _currentOverview;
    final activeSos = _sosAlerts.isNotEmpty ? _sosAlerts.first : null;
    final selectedCenterLat = _selectedGroup?.centerLatitude;
    final selectedCenterLon = _selectedGroup?.centerLongitude;
    final hasSelectedCenter = selectedCenterLat != null && selectedCenterLon != null;

    return Scaffold(
      backgroundColor: Colors.white,
      body: Stack(
        children: [
          // 1. Interactive Map Canvas (flutter_map)
          FlutterMap(
            mapController: _mapController,
            options: const MapOptions(
              initialCenter: _makkahCenter,
              initialZoom: 15.2,
            ),
            children: [
              OsmTileLayer(highContrast: _highContrast),

              // Garis Rute Jemaah <-> Muthawwif (jika di mode Jemaah)
              if (_mode == AdminMapsMode.jemaah &&
                  _selectedMember?.latitude != null &&
                  _selectedMember?.longitude != null &&
                  _selectedGroup != null &&
                  hasSelectedCenter)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: [
                        LatLng(_selectedMember!.latitude!, _selectedMember!.longitude!),
                        LatLng(selectedCenterLat, selectedCenterLon),
                      ],
                      strokeWidth: 3.5,
                      color: const Color(0xFF2979FF),
                    ),
                  ],
                ),

              // Radius Aman 2km Sekitar Muthawwif
              if (_selectedGroup != null &&
                  _mode != AdminMapsMode.overview &&
                  hasSelectedCenter)
                CircleLayer(
                  circles: [
                    CircleMarker(
                      point: LatLng(selectedCenterLat, selectedCenterLon),
                      radius: 120,
                      useRadiusInMeter: true,
                      color: const Color(0xFF4CAF50).withValues(alpha: 0.1),
                      borderColor: const Color(0xFF4CAF50).withValues(alpha: 0.4),
                      borderStrokeWidth: 1.5,
                    ),
                  ],
                ),

              // Marker Layers.
              // Dekorasi (muthawwif, tanpa tap) lebih dulu; marker interaktif
              // di layer TERAKHIR agar menang hit-test (Stack menguji child
              // terakhir lebih dulu).
              MarkerLayer(
                key: const Key('admin-marker-layer-decoration'),
                markers: _buildDecorationMarkers(),
              ),
              MarkerLayer(
                key: const Key('admin-marker-layer-interactive'),
                markers: _buildInteractiveMarkers(),
              ),
            ],
          ),

          // 2. Top Header & Floating Search Area
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_mode == AdminMapsMode.overview) ...[
                    // Search Bar Melayang (Gambar 1)
                    _buildFloatingSearchBar(),
                    const SizedBox(height: 10),

                    // Filter Kota Chips (Gambar 1)
                    _buildCityFilterChips(),
                    const SizedBox(height: 10),

                    // SOS Top Banner (Merah Melayang, Gambar 1)
                    if (activeSos != null) _buildTopSosBanner(activeSos),
                  ] else ...[
                    // Header Bar Kembali (Gambar 3 & 4)
                    _buildDetailTopBar(),
                  ],
                ],
              ),
            ),
          ),

          // 3. Floating Map Controls (Layer, Locate Me, Compass di Kanan Atas)
          if (_mode != AdminMapsMode.overview)
            Positioned(
              top: MediaQuery.of(context).padding.top + 70,
              right: 16,
              child: _buildFloatingMapControls(),
            ),

          // 4. Floating Safe Radius Pill (Gambar 4 di Bawah Map)
          if (_mode == AdminMapsMode.jemaah && _selectedMember != null)
            Positioned(
              bottom: 380,
              left: 20,
              right: 20,
              child: _buildRadiusSafetyPill(_selectedMember!),
            ),

          // 5. Bottom Sheets Interaktif
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _buildActiveBottomSheet(overview),
          ),

          // Loading Indicator
          if (_isLoading)
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(
                backgroundColor: Colors.transparent,
                color: _gold,
              ),
            ),
        ],
      ),
    );
  }

  /// Marker yang bisa di-tap: cluster grup (overview) atau anggota
  /// (detail). Diletakkan di MarkerLayer paling atas agar tidak tertutup
  /// layer dekoratif/peta — pola yang sama dengan perbaikan D-5a.
  List<Marker> _buildInteractiveMarkers() {
    final List<Marker> markers = [];

    if (_mode == AdminMapsMode.overview) {
      for (final g in _filteredGroups) {
        final lat = g.centerLatitude;
        final lon = g.centerLongitude;
        if (lat == null || lon == null) continue;

        markers.add(
          Marker(
            point: LatLng(lat, lon),
            width: 96,
            height: 82,
            child: AdminGroupClusterMarker(
              group: g,
              onTap: () => _selectGroup(g),
            ),
          ),
        );
      }
    } else {
      final group = _selectedGroup;
      if (group != null) {
        // Marker tiap jemaah. Ukuran 56×56 memberi area tap lebih besar dari
        // lingkaran 28 px; child memakai SizedBox.expand + opaque.
        for (final m in group.members) {
          if (m.latitude == null || m.longitude == null) continue;
          markers.add(
            Marker(
              point: LatLng(m.latitude!, m.longitude!),
              width: 56,
              height: 56,
              child: AdminMemberMarker(
                member: m,
                selected: _selectedMember?.id == m.id,
                onTap: () => _selectMember(m),
              ),
            ),
          );
        }
      }
    }

    return markers;
  }

  /// Marker dekoratif (muthawwif) — tidak menangani tap dan berada di bawah
  /// layer marker interaktif.
  ///
  /// Hanya digambar bila payload benar-benar memuat posisi muthawwif. Jangan
  /// memakai centerLatitude di sini: saat muthawwif tidak punya GPS, nilai itu
  /// adalah rata-rata posisi anggota dan akan menyesatkan (seolah muthawwif
  /// berada di titik jemaah).
  List<Marker> _buildDecorationMarkers() {
    if (_mode == AdminMapsMode.overview) return const [];
    final group = _selectedGroup;
    if (group == null || !group.hasMuthawwif) return const [];
    final lat = group.muthawwifLat;
    final lon = group.muthawwifLon;
    if (lat == null || lon == null) return const [];
    return [
      Marker(
        point: LatLng(lat, lon),
        width: 120,
        height: 74,
        child: AdminMuthawwifMarker(group: group),
      ),
    ];
  }

  Widget _buildFloatingSearchBar() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(30),
        boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 10, offset: Offset(0, 3))],
      ),
      child: TextField(
        controller: _searchController,
        onChanged: (val) => setState(() => _searchQuery = val),
        style: GoogleFonts.poppins(fontSize: 13, color: _ink),
        decoration: InputDecoration(
          hintText: 'Cari grup atau nama jemaah',
          hintStyle: GoogleFonts.poppins(fontSize: 13, color: Colors.grey.shade500),
          prefixIcon: const Icon(Icons.search_rounded, color: Colors.grey, size: 22),
          suffixIcon: Container(
            margin: const EdgeInsets.all(6),
            padding: const EdgeInsets.all(6),
            decoration: const BoxDecoration(
              color: Color(0xFFFFF3E0),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.tune_rounded, size: 16, color: Color(0xFF8D6E63)),
          ),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        ),
      ),
    );
  }

  Widget _buildCityFilterChips() {
    final cities = ['Semua', 'Makkah', 'Madinah', 'Istanbul'];

    final chips = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: cities.map((city) {
          final isSelected = _selectedCity == city;
          int count = _allGroups.length;
          if (city != 'Semua') {
            count = _allGroups.where((g) => g.city == city).length;
          }

          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: InkWell(
              onTap: () => setState(() => _selectedCity = city),
              borderRadius: BorderRadius.circular(20),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  color: isSelected ? _gold : Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 4)],
                ),
                child: Text(
                  '$city · $count',
                  style: GoogleFonts.poppins(
                    fontSize: 12,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: _ink,
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
    if (_failedGroupCount == 0) return chips;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        chips,
        const SizedBox(height: 6),
        Row(
          children: [
            const Icon(Icons.warning_amber_rounded, size: 15, color: Color(0xFFB23A2E)),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '$_failedGroupCount grup gagal dimuat — datanya tidak ditampilkan. '
                'Tarik untuk memuat ulang.',
                style: GoogleFonts.poppins(fontSize: 11.5, color: const Color(0xFFB23A2E)),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTopSosBanner(AdminSosAlert alert) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: _sosRed,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 8, offset: Offset(0, 3))],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.2),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.warning_amber_rounded, color: Colors.white, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'SOS · ${alert.jemaahName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.poppins(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                Text(
                  '${alert.groupName} · ${alert.locationText} · ${alert.timeAgo}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.poppins(
                    fontSize: 10.5,
                    color: Colors.white.withValues(alpha: 0.85),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ElevatedButton(
            onPressed: () => _focusOnSosAlert(alert),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: _sosRed,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
            child: Text(
              'Lihat',
              style: GoogleFonts.poppins(fontSize: 11.5, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailTopBar() {
    final title = _mode == AdminMapsMode.jemaah
        ? 'Lacak Jemaah'
        : '${_selectedGroup?.code ?? ''} · ${_selectedGroup?.packageName ?? ''}';

    return Row(
      children: [
        InkWell(
          onTap: () {
            setState(() {
              if (_mode == AdminMapsMode.jemaah && _selectedGroup != null) {
                _mode = AdminMapsMode.muthawwif;
              } else {
                _mode = AdminMapsMode.overview;
              }
            });
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
              boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 8)],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.arrow_back_rounded, size: 18, color: _ink),
                const SizedBox(width: 8),
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: Color(0xFF4CAF50),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 220),
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: _ink),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFloatingMapControls() {
    return Column(
      children: [
        _buildCircleControlButton(
          icon: Icons.layers_outlined,
          onTap: () => setState(() => _highContrast = !_highContrast),
        ),
        const SizedBox(height: 8),
        _buildCircleControlButton(
          icon: Icons.near_me_outlined,
          onTap: () {
            final centerLat = _selectedGroup?.centerLatitude;
            final centerLon = _selectedGroup?.centerLongitude;
            if (centerLat != null && centerLon != null) {
              _mapController.move(LatLng(centerLat, centerLon), 16.0);
            } else {
              _mapController.move(_makkahCenter, 15.2);
            }
          },
        ),
        const SizedBox(height: 8),
        _buildCircleControlButton(
          icon: Icons.explore_outlined,
          color: _sosRed,
          onTap: () {
            _mapController.rotate(0.0);
          },
        ),
      ],
    );
  }

  Widget _buildCircleControlButton({
    required IconData icon,
    required VoidCallback onTap,
    Color? color,
  }) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 6, offset: Offset(0, 2))],
      ),
      child: IconButton(
        onPressed: onTap,
        icon: Icon(icon, color: color ?? _ink, size: 20),
        constraints: const BoxConstraints(minWidth: 42, minHeight: 42),
        padding: EdgeInsets.zero,
      ),
    );
  }

  Widget _buildRadiusSafetyPill(AdminTrackingMember member) {
    if (!member.hasLocation) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFCBD5E1)),
        ),
        child: const Text('Status lokasi belum tersedia',
            style: TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
      );
    }
    final bool isSafe = !member.isOutOfRadius;
    final color = isSafe ? const Color(0xFF4CAF50) : const Color(0xFFE65100);
    final text = isSafe
        ? 'Masih dalam radius aman rombongan (< 2 km)'
        : 'Di luar radius aman rombongan (> 2 km)';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: isSafe ? const Color(0xFFE8F5E9) : const Color(0xFFFFF3E0),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.5)),
        boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 6)],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(isSafe ? Icons.verified_user_rounded : Icons.warning_amber_rounded, size: 16, color: color),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.poppins(fontSize: 11.5, fontWeight: FontWeight.w600, color: color),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActiveBottomSheet(AdminMapsOverview overview) {
    switch (_mode) {
      case AdminMapsMode.overview:
        return AdminGroupListSheet(
          overview: overview,
          onSelectGroup: _selectGroup,
        );
      case AdminMapsMode.muthawwif:
        if (_selectedGroup == null) return const SizedBox.shrink();
        return AdminMuthawwifSheet(
          group: _selectedGroup!,
          onSelectMember: _selectMember,
          onCallMuthawwif: _callSelectedMuthawwif,
        );
      case AdminMapsMode.jemaah:
        if (_selectedMember == null || _selectedGroup == null) return const SizedBox.shrink();
        return AdminJemaahDetailSheet(
          member: _selectedMember!,
          group: _selectedGroup!,
          onClose: () {
            setState(() => _mode = AdminMapsMode.muthawwif);
          },
          onCallJemaah: () => ExternalLauncher.call(
            context,
            _selectedMember!.phone,
            name: _selectedMember!.name,
          ),
          onCallMuthawwif: _callSelectedMuthawwif,
        );
    }
  }

  void _callSelectedMuthawwif() {
    final group = _selectedGroup!;
    ExternalLauncher.call(
      context,
      group.muthawwifPhone,
      name: group.hasMuthawwif ? group.muthawwifName! : 'muthawwif',
    );
  }
}

