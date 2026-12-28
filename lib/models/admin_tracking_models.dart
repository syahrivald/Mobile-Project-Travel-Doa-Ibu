import 'dart:math' as math;

/// Utilitas perhitungan geodesik dan navigasi jarak lapangan.
class GeodesicHelper {
  static const double earthRadiusMeters = 6371000.0;

  /// Menghitung jarak lurus (lingkaran besar) antara dua koordinat GPS dalam meter (Rumus Haversine).
  static double calculateDistanceMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    final dLat = _toRadians(lat2 - lat1);
    final dLon = _toRadians(lon2 - lon1);

    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_toRadians(lat1)) *
            math.cos(_toRadians(lat2)) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);

    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return earthRadiusMeters * c;
  }

  /// Menghitung sudut arah (azimuth / bearing) dari koordinat asal ke target (0° - 360°).
  static double calculateBearing(
    double fromLat,
    double fromLon,
    double toLat,
    double toLon,
  ) {
    final dLon = _toRadians(toLon - fromLon);
    final y = math.sin(dLon) * math.cos(_toRadians(toLat));
    final x = math.cos(_toRadians(fromLat)) * math.sin(_toRadians(toLat)) -
        math.sin(_toRadians(fromLat)) *
            math.cos(_toRadians(toLat)) *
            math.cos(dLon);

    final degrees = _toDegrees(math.atan2(y, x));
    return (degrees + 360) % 360;
  }

  /// Memetakan sudut derajat ke arah mata angin dalam Bahasa Indonesia.
  static String getBearingDirection(double bearingDegrees) {
    final normalized = (bearingDegrees % 360 + 360) % 360;
    if (normalized >= 337.5 || normalized < 22.5) return 'Utara';
    if (normalized >= 22.5 && normalized < 67.5) return 'Timur Laut';
    if (normalized >= 67.5 && normalized < 112.5) return 'Timur';
    if (normalized >= 112.5 && normalized < 157.5) return 'Tenggara';
    if (normalized >= 157.5 && normalized < 202.5) return 'Selatan';
    if (normalized >= 202.5 && normalized < 247.5) return 'Barat Daya';
    if (normalized >= 247.5 && normalized < 292.5) return 'Barat';
    return 'Barat Laut';
  }

  /// Memformat meter ke teks string yang ramah pembaca ("650 m" atau "1,2 km").
  static String formatDistance(double meters) {
    if (meters < 1000) {
      return '${meters.round()} m';
    }
    final km = meters / 1000.0;
    return '${km.toStringAsFixed(1).replaceAll('.', ',')} km';
  }

  /// Estimasi waktu tempuh jalan kaki (kecepatan rata-rata jamaah ~4.5 km/jam atau ~75 meter/menit).
  static int estimateWalkingMinutes(double meters) {
    if (meters <= 0) return 1;
    return math.max(1, (meters / 75.0).round());
  }

  static double _toRadians(double degrees) => degrees * (math.pi / 180.0);
  static double _toDegrees(double radians) => radians * (180.0 / math.pi);
}

/// Representasi data laporan SOS untuk UI Admin (Banner atas & Modal Alert).
class AdminSosAlert {
  final int id;
  final int jemaahId;
  final String jemaahName;
  final String? phone;
  final String groupName;

  /// Null bila grup tidak punya muthawwif — UI menampilkan
  /// "Belum ada muthawwif", bukan nama karangan.
  final String? muthawwifName;
  final String? muthawwifPhone;
  final String locationText;
  final double? latitude;
  final double? longitude;
  final double? distanceToMuthawwifMeters;
  final DateTime? createdAt;
  final String status;

  const AdminSosAlert({
    required this.id,
    required this.jemaahId,
    required this.jemaahName,
    this.phone,
    required this.groupName,
    required this.muthawwifName,
    this.muthawwifPhone,
    required this.locationText,
    this.latitude,
    this.longitude,
    this.distanceToMuthawwifMeters,
    this.createdAt,
    required this.status,
  });

  /// Format keterangan selisih waktu pelaporan ("2 mnt lalu", "Baru saja").
  String get timeAgo {
    if (createdAt == null) return 'Baru saja';
    final diff = DateTime.now().difference(createdAt!);
    if (diff.inSeconds < 60) return 'Baru saja';
    if (diff.inMinutes < 60) return '${diff.inMinutes} mnt lalu';
    if (diff.inHours < 24) return '${diff.inHours} jam lalu';
    return '${diff.inDays} hari lalu';
  }

  /// Konversi dari JSON response `GET /api/v1/sos` backend Laravel.
  factory AdminSosAlert.fromJson(
    Map<String, dynamic> json, {
    String? fallbackMuthawwif,
    String? fallbackMuthawwifPhone,
    double? muthawwifLat,
    double? muthawwifLon,
  }) {
    final reporter = json['reporter'] as Map<String, dynamic>? ?? {};
    final group = json['group'] as Map<String, dynamic>? ?? {};
    final muthawwif = json['muthawwif'] as Map<String, dynamic>? ?? {};
    final muthawwifName = ((muthawwif['name'] as String?) ?? fallbackMuthawwif)?.trim() ?? '';
    final location = json['location'] as Map<String, dynamic>? ?? {};
    final delivery = json['delivery'] as Map<String, dynamic>? ?? {};

    final double? lat = location['latitude'] != null ? (location['latitude'] as num).toDouble() : null;
    final double? lon = location['longitude'] != null ? (location['longitude'] as num).toDouble() : null;

    DateTime? createdAt;
    if (delivery['received_at'] != null) {
      createdAt = DateTime.tryParse(delivery['received_at'] as String);
    } else if (location['recorded_at'] != null) {
      createdAt = DateTime.tryParse(location['recorded_at'] as String);
    }

    final groupName = (group['departure_group'] as String?) ??
        (group['group_name'] as String?) ??
        (group['package'] as String?) ??
        'Rombongan Umrah';

    double? dist;
    if (lat != null && lon != null && muthawwifLat != null && muthawwifLon != null) {
      dist = GeodesicHelper.calculateDistanceMeters(lat, lon, muthawwifLat, muthawwifLon);
    }

    // Jangan mengarang landmark: hanya status lokasi yang benar-benar dikirim.
    String locText = 'Lokasi tidak tersedia';
    if (location['available'] == true && lat != null && lon != null) {
      locText = 'Lokasi terkirim';
    } else if (location['unavailable_reason'] != null) {
      locText = 'Lokasi GPS Tidak Tersedia (${location['unavailable_reason']})';
    }

    return AdminSosAlert(
      id: (json['id'] as num?)?.toInt() ?? 0,
      jemaahId: (reporter['id'] as num?)?.toInt() ?? 0,
      jemaahName: (reporter['name'] as String?) ?? 'Jemaah',
      phone: reporter['phone'] as String?,
      groupName: groupName,
      muthawwifName: muthawwifName.isEmpty ? null : muthawwifName,
      muthawwifPhone: (muthawwif['phone'] as String?) ?? fallbackMuthawwifPhone,
      locationText: locText,
      latitude: lat,
      longitude: lon,
      distanceToMuthawwifMeters: dist,
      createdAt: createdAt,
      status: (json['status'] as String?) ?? 'received',
    );
  }
}

/// Anggota rombongan yang dilacak posisinya dalam satu grup keberangkatan.
/// Status radius anggota terhadap posisi pembanding (muthawwif).
///
/// [unknown] wajib dibedakan dari [inRadius]: jarak null berarti pembanding
/// tidak diketahui, BUKAN "aman". Sebelumnya `distance == null` membuat
/// `isOutOfRadius == false` sehingga anggota tanpa jarak dihitung aman.
enum RadiusStatus { inRadius, outOfRadius, unknown }

class AdminTrackingMember {
  final int id;
  final String name;
  final String? phone;
  final double? latitude;
  final double? longitude;
  final String locationText;
  final DateTime? updatedAt;
  final bool hasActiveSos;
  final double? distanceToMuthawwifMeters;

  const AdminTrackingMember({
    required this.id,
    required this.name,
    this.phone,
    this.latitude,
    this.longitude,
    required this.locationText,
    this.updatedAt,
    this.hasActiveSos = false,
    this.distanceToMuthawwifMeters,
  });

  /// Inisial dua huruf untuk lingkaran avatar (misal: "Siti Aminah" -> "SA").
  String get initials {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty) return 'J';
    if (parts.length == 1) return parts[0].substring(0, math.min(2, parts[0].length)).toUpperCase();
    return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }

  /// Usia lokasi terakhir, dibedakan dari indikator live.
  String get locationAgeLabel {
    final ts = updatedAt;
    if (ts == null) return 'Waktu lokasi belum tersedia';
    final d = DateTime.now().difference(ts.toLocal());
    if (d.inSeconds < 60) return 'Baru diperbarui';
    if (d.inMinutes < 60) return '${d.inMinutes} menit lalu';
    if (d.inHours < 24) return '${d.inHours} jam lalu';
    return '${d.inDays} hari lalu';
  }

  /// Ambang "Live" yang sama dengan kartu peta jemaah (60 detik).
  static const Duration liveThreshold = Duration(seconds: 60);

  /// True hanya bila fix lokasi masih segar; koordinat lama tidak boleh
  /// berlabel "Live" (F-03).
  bool isLiveAt(DateTime now) {
    final ts = updatedAt;
    if (ts == null) return false;
    return now.difference(ts.toLocal()) < liveThreshold;
  }

  /// Label status lokasi untuk detail admin: "Live" atau
  /// "Lokasi terakhir · X lalu".
  String liveStatusAt(DateTime now) {
    final ts = updatedAt;
    if (ts == null) return 'Lokasi terakhir · waktu tidak diketahui';
    final age = now.difference(ts.toLocal());
    if (age < liveThreshold) return 'Live';
    String ageLabel;
    if (age.inMinutes < 60) {
      ageLabel = '${age.inMinutes} menit lalu';
    } else if (age.inHours < 24) {
      ageLabel = '${age.inHours} jam lalu';
    } else {
      ageLabel = '${age.inDays} hari lalu';
    }
    return 'Lokasi terakhir · $ageLabel';
  }

  bool get isLive => isLiveAt(DateTime.now());

  String get liveStatusLabel => liveStatusAt(DateTime.now());

  /// Apakah anggota memiliki koordinat lokasi yang valid.
  bool get hasLocation => latitude != null && longitude != null;

  /// Radius 2000 m terhadap muthawwif pembanding.
  static const double radiusMeters = 2000.0;

  String _ageLabelAt(DateTime now) {
    final ts = updatedAt;
    if (ts == null) return 'waktu lokasi belum tersedia';
    final d = now.difference(ts.toLocal());
    if (d.inSeconds < 60) return 'baru diperbarui';
    if (d.inMinutes < 60) return '${d.inMinutes} menit lalu';
    if (d.inHours < 24) return '${d.inHours} jam lalu';
    return '${d.inDays} hari lalu';
  }

  /// Status radius: butuh koordinat anggota DAN jarak pembanding.
  RadiusStatus get radiusStatus {
    if (!hasLocation) return RadiusStatus.unknown;
    final d = distanceToMuthawwifMeters;
    if (d == null) return RadiusStatus.unknown;
    return d > radiusMeters ? RadiusStatus.outOfRadius : RadiusStatus.inRadius;
  }

  /// Dipertahankan untuk pemanggil lama; [radiusStatus] yang menentukan.
  bool get isOutOfRadius => radiusStatus == RadiusStatus.outOfRadius;

  /// Apakah jarak ke pembanding diketahui.
  bool get hasKnownRadius => radiusStatus != RadiusStatus.unknown;

  /// "Aman" HANYA bila posisi segar, jarak diketahui, di dalam radius, dan
  /// tidak ada SOS. Posisi lama bukan keadaan saat ini.
  bool isSafeNowAt(DateTime now) =>
      !hasActiveSos &&
      radiusStatus == RadiusStatus.inRadius &&
      isLiveAt(now);

  bool get isSafeNow => isSafeNowAt(DateTime.now());

  /// Keterangan status lokasi. Posisi lama ditampilkan sebagai lokasi
  /// terakhir, bukan "Aman" terkini; jarak tak diketahui tidak pernah "Aman".
  String get statusBadgeLabel => statusBadgeAt(DateTime.now());

  /// Varian dengan waktu acuan eksplisit (dipakai test dan UI konsisten).
  String statusBadgeAt(DateTime now) {
    if (hasActiveSos) return 'SOS';
    if (!hasLocation) return 'Belum tersedia';
    final distance = distanceToMuthawwifMeters;
    final live = isLiveAt(now);
    switch (radiusStatus) {
      case RadiusStatus.unknown:
        return 'Radius belum pasti';
      case RadiusStatus.outOfRadius:
        final km = GeodesicHelper.formatDistance(distance!);
        return live ? 'Di luar · $km' : 'Lokasi terakhir · di luar';
      case RadiusStatus.inRadius:
        return live ? 'Aman' : 'Lokasi terakhir · ${_ageLabelAt(now)}';
    }
  }

  /// Factory untuk parsing dari item members `/departure-groups/{id}/tracker`.
  factory AdminTrackingMember.fromJson(
    Map<String, dynamic> json, {
    double? muthawwifLat,
    double? muthawwifLon,
    bool isSos = false,
  }) {
    final identity = json['identity'] as Map<String, dynamic>? ?? {};
    final lastLoc = json['last_location'] as Map<String, dynamic>?;

    final double? lat = lastLoc?['latitude'] != null ? (lastLoc!['latitude'] as num).toDouble() : null;
    final double? lon = lastLoc?['longitude'] != null ? (lastLoc!['longitude'] as num).toDouble() : null;

    DateTime? updated;
    if (lastLoc?['updated_at'] != null) {
      updated = DateTime.tryParse(lastLoc!['updated_at'] as String);
    }

    double? dist;
    if (lat != null && lon != null && muthawwifLat != null && muthawwifLon != null) {
      dist = GeodesicHelper.calculateDistanceMeters(lat, lon, muthawwifLat, muthawwifLon);
    }

    return AdminTrackingMember(
      id: (identity['id'] as num?)?.toInt() ?? (json['id'] as num?)?.toInt() ?? 0,
      name: (identity['name'] as String?) ?? (json['name'] as String?) ?? 'Jemaah',
      phone: (identity['phone'] as String?) ?? (json['phone'] as String?),
      latitude: lat ?? (json['latitude'] != null ? (json['latitude'] as num).toDouble() : null),
      longitude: lon ?? (json['longitude'] != null ? (json['longitude'] as num).toDouble() : null),
      // Tidak ada klaim "terbaru" dari data: label umur yang menentukan.
      locationText: (json['location_text'] as String?)?.trim() ?? '',
      updatedAt: updated,
      hasActiveSos: isSos,
      distanceToMuthawwifMeters: dist ?? (json['distance_meters'] as num?)?.toDouble(),
    );
  }
}

/// Data grup keberangkatan untuk peta cluster dan sheet "Grup Berangkat".
class AdminDepartureGroupTrack {
  final int id;
  final String code; // misal: "AGR-12"
  final String packageName; // misal: "Umrah Plus Turki"
  final String city; // "Makkah", "Madinah", "Istanbul"
  final int muthawwifId;

  /// Null bila grup belum punya muthawwif (backend `muthawwif: null`).
  final String? muthawwifName;
  final String? muthawwifPhone;
  final double? muthawwifLat;
  final double? muthawwifLon;
  final int totalJemaah;
  final int safeCount;
  final int outOfRadiusCount;
  final int sosCount;

  /// Anggota yang radiusnya belum dapat ditentukan (jarak/timestamp tidak ada).
  /// Anggota ini TIDAK dihitung aman.
  final int unknownRadiusCount;
  final List<AdminTrackingMember> members;

  const AdminDepartureGroupTrack({
    required this.id,
    required this.code,
    required this.packageName,
    required this.city,
    required this.muthawwifId,
    required this.muthawwifName,
    this.muthawwifPhone,
    this.muthawwifLat,
    this.muthawwifLon,
    required this.totalJemaah,
    required this.safeCount,
    required this.outOfRadiusCount,
    required this.sosCount,
    this.unknownRadiusCount = 0,
    this.members = const [],
  });

  /// Inisial muthawwif untuk avatar map/sheet. "?" bila belum ada muthawwif.
  String get muthawwifInitials {
    final name = muthawwifName?.replaceAll('Ust.', '').trim() ?? '';
    if (name.isEmpty) return '?';
    final parts = name.split(RegExp(r'\s+'));
    if (parts.length == 1) return parts[0].substring(0, math.min(2, parts[0].length)).toUpperCase();
    return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }

  bool get hasMuthawwif => (muthawwifName?.trim() ?? '').isNotEmpty;

  String get muthawwifDisplayName {
    final value = muthawwifName?.trim() ?? '';
    return value.isEmpty ? 'Belum ada muthawwif' : value;
  }

  /// Koordinat tengah cluster: posisi muthawwif bila ada, selain itu
  /// rata-rata posisi anggota yang punya koordinat (F-04).
  ///
  /// Grup tanpa muthawwif tetap bisa tampil di overview selama minimal satu
  /// anggota punya lokasi. Tidak ada fallback ke Ka'bah: grup tanpa koordinat
  /// sama sekali tetap tidak digambar.
  double? get clusterLatitude {
    final muthLat = muthawwifLat;
    if (muthLat != null && muthawwifLon != null) return muthLat;
    final points = members
        .where((m) => m.latitude != null && m.longitude != null)
        .toList();
    if (points.isEmpty) return null;
    var sum = 0.0;
    for (final m in points) {
      sum += m.latitude!;
    }
    return sum / points.length;
  }

  double? get clusterLongitude {
    final muthLon = muthawwifLon;
    if (muthLon != null && muthawwifLat != null) return muthLon;
    final points = members
        .where((m) => m.latitude != null && m.longitude != null)
        .toList();
    if (points.isEmpty) return null;
    var sum = 0.0;
    for (final m in points) {
      sum += m.longitude!;
    }
    return sum / points.length;
  }

  /// Koordinat tengah grup untuk peta: muthawwif bila ada, selain itu
  /// rata-rata posisi anggota (lihat [clusterLatitude]).
  /// Tidak ada fallback ke titik Ka'bah — pemanggil wajib menangani null.
  double? get centerLatitude => clusterLatitude;
  double? get centerLongitude => clusterLongitude;

  AdminDepartureGroupTrack copyWithMembers({
    required List<AdminTrackingMember> members,
    int? safeCount,
    int? outOfRadiusCount,
    int? sosCount,
  }) {
    return AdminDepartureGroupTrack(
      id: id,
      code: code,
      packageName: packageName,
      city: city,
      muthawwifId: muthawwifId,
      muthawwifName: muthawwifName,
      muthawwifPhone: muthawwifPhone,
      muthawwifLat: muthawwifLat,
      muthawwifLon: muthawwifLon,
      totalJemaah: members.isNotEmpty ? members.length : totalJemaah,
      safeCount: safeCount ?? this.safeCount,
      outOfRadiusCount: outOfRadiusCount ?? this.outOfRadiusCount,
      sosCount: sosCount ?? this.sosCount,
      members: members,
    );
  }
}

/// Ringkasan keseluruhan sistem pemantauan Admin (Counter Aman, Luar Radius, SOS).
class AdminMapsOverview {
  final int totalGroups;
  final int totalJemaah;
  final int safeCount;
  final int outOfRadiusCount;
  final int sosActiveCount;
  final List<AdminDepartureGroupTrack> groups;
  final List<AdminSosAlert> activeAlerts;

  const AdminMapsOverview({
    required this.totalGroups,
    required this.totalJemaah,
    required this.safeCount,
    required this.outOfRadiusCount,
    required this.sosActiveCount,
    required this.groups,
    this.activeAlerts = const [],
  });

  static const empty = AdminMapsOverview(
    totalGroups: 0,
    totalJemaah: 0,
    safeCount: 0,
    outOfRadiusCount: 0,
    sosActiveCount: 0,
    groups: [],
    activeAlerts: [],
  );
}
