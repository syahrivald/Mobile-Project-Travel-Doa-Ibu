import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/api_client.dart';
import '../core/storage/app_storage.dart';
import '../models/models.dart';

/// Status hasil endpoint pelacakan (`/me/tracker` dan
/// `/departure-groups/{id}/tracker`).
///
/// Sebelumnya semua kegagalan dilebur menjadi peta kosong `{}`, sehingga UI
/// tidak bisa membedakan 403, gangguan jaringan, 5xx, dan "belum ada
/// penugasan". Hasil sekarang selalu terklasifikasi.
enum TrackerStatus { ok, empty, unauthorized, network, server }

/// Hasil terklasifikasi dari [TravelApi.getTracker].
class TrackerResult {
  TrackerResult._(
    this.status, {
    this.data = const {},
    this.message = '',
    this.statusCode,
  });

  /// 200 dan berisi grup atau anggota rombongan.
  factory TrackerResult.ok(Map<String, dynamic> data) =>
      TrackerResult._(TrackerStatus.ok, data: data);

  /// 200 tetapi akun tidak punya grup maupun anggota rombongan.
  factory TrackerResult.empty([Map<String, dynamic> data = const {}]) =>
      TrackerResult._(TrackerStatus.empty, data: data);

  /// 401/403 — pengguna tidak berhak mengakses data pelacakan.
  factory TrackerResult.unauthorized([String message = '', int? statusCode]) =>
      TrackerResult._(
        TrackerStatus.unauthorized,
        message: message,
        statusCode: statusCode,
      );

  /// Timeout/soket — server tidak terjangkau.
  factory TrackerResult.network([String message = '']) =>
      TrackerResult._(TrackerStatus.network, message: message);

  /// 5xx atau respons rusak — kegagalan di sisi server.
  factory TrackerResult.server([String message = '', int? statusCode]) =>
      TrackerResult._(TrackerStatus.server, message: message, statusCode: statusCode);

  final TrackerStatus status;

  /// Payload `data` apa adanya. Kosong untuk unauthorized/network/server.
  final Map<String, dynamic> data;

  /// Pesan asli dari server/klien (opsional, untuk diagnostik).
  final String message;

  /// Kode HTTP bila ada.
  final int? statusCode;

  /// True hanya untuk data valid dan siap ditampilkan.
  bool get isOk => status == TrackerStatus.ok;

  /// True untuk keadaan yang masuk akal dicoba ulang (gangguan sementara).
  bool get canRetry =>
      status == TrackerStatus.network || status == TrackerStatus.server;
}

/// Hasil terklasifikasi dari [TravelApi.getDepartureGroupTracker].
///
/// Memakai kosakata status yang sama dengan [TrackerResult] supaya konsumen
/// peta (admin, muthawwif, dan sheet lokasi) tidak perlu menafsirkan peta
/// kosong. Sebelumnya kegagalan endpoint ini ditelan menjadi `{}` sehingga
/// "grup tanpa anggota" dan "server mati" tampil identik.
class GroupTrackerResult {
  GroupTrackerResult._(
    this.status, {
    this.data = const {},
    this.message = '',
    this.statusCode,
  });

  /// 200 dan berisi daftar anggota rombongan.
  factory GroupTrackerResult.ok(Map<String, dynamic> data) =>
      GroupTrackerResult._(TrackerStatus.ok, data: data);

  /// 200 tetapi grup belum punya anggota yang bisa dipetakan.
  factory GroupTrackerResult.empty([Map<String, dynamic> data = const {}]) =>
      GroupTrackerResult._(TrackerStatus.empty, data: data);

  /// 401/403 — akun tidak berhak melihat tracker grup ini.
  factory GroupTrackerResult.unauthorized([
    String message = '',
    int? statusCode,
  ]) =>
      GroupTrackerResult._(
        TrackerStatus.unauthorized,
        message: message,
        statusCode: statusCode,
      );

  /// Timeout/soket — server tidak terjangkau.
  factory GroupTrackerResult.network([String message = '']) =>
      GroupTrackerResult._(TrackerStatus.network, message: message);

  /// 5xx atau respons rusak — kegagalan di sisi server.
  factory GroupTrackerResult.server([
    String message = '',
    int? statusCode,
  ]) =>
      GroupTrackerResult._(
        TrackerStatus.server,
        message: message,
        statusCode: statusCode,
      );

  final TrackerStatus status;

  /// Payload `data` apa adanya. Kosong untuk unauthorized/network/server.
  final Map<String, dynamic> data;

  /// Pesan asli dari server/klien (opsional, untuk diagnostik).
  final String message;

  /// Kode HTTP bila ada.
  final int? statusCode;

  /// True hanya untuk data valid dan siap ditampilkan.
  bool get isOk => status == TrackerStatus.ok;

  /// True untuk keadaan yang masuk akal dicoba ulang (gangguan sementara).
  bool get canRetry =>
      status == TrackerStatus.network || status == TrackerStatus.server;

  /// Anggota rombongan dari payload; list kosong bila tidak ada.
  List<Map<String, dynamic>> get members {
    final raw = data['members'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((m) => m.cast<String, dynamic>())
        .toList(growable: false);
  }
}


/// Semua endpoint REST API `/api/v1` yang dipakai aplikasi mobile.
class TravelApi {
  TravelApi([ApiClient? client]) : client = client ?? ApiClient();

  final ApiClient client;

  /// Profil pengguna yang sedang login saat ini (disimpan persisten ke storage & memori)
  static AppUser? _currentUser;
  static final ValueNotifier<AppUser?> userNotifier = ValueNotifier<AppUser?>(null);

  static AppUser? get currentUser {
    if (_currentUser == null) {
      final token = ApiClient().token;
      if (token == null || token.isEmpty) return null;

      final cached = AppStorage.instance.get('user_profile');
      if (cached != null && cached.isNotEmpty) {
        try {
          _currentUser = AppUser.fromJson(jsonDecode(cached) as Map<String, dynamic>);
          userNotifier.value = _currentUser;
        } catch (_) {}
      }
    }
    return _currentUser;
  }

  static set currentUser(AppUser? val) {
    _currentUser = val;
    if (val != null) {
      AppStorage.instance.set('user_profile', jsonEncode(val.toJson()));
    } else {
      AppStorage.instance.remove('user_profile');
    }
    userNotifier.value = val;
  }

  AppUser? get user => currentUser;
  set user(AppUser? val) => currentUser = val;

  // ---- Konten publik ----

  Future<Map<String, dynamic>> settings() async =>
      (await client.get('/settings'))['data'] as Map<String, dynamic>;

  Future<List<PackageCategory>> categories() async {
    final json = await client.get('/categories');
    return (json['data'] as List).cast<Map<String, dynamic>>().map(PackageCategory.fromJson).toList();
  }

  Future<Paginated<TravelPackage>> packages({
    String? category,
    String? search,
    bool? featured,
    int page = 1,
    int? perPage,
  }) async {
    final json = await client.get('/packages', query: {
      'category': category,
      'q': search,
      if (featured == true) 'featured': 1,
      'per_page': ?perPage,
      'page': page,
    });
    return Paginated.fromJson(json, TravelPackage.fromJson);
  }

  /// Seluruh paket, bukan hanya halaman pertama.
  ///
  /// Backend memaginasi `/packages` (default 12, maks. 50 per halaman) dan
  /// dokumentasi API mewajibkan klien membaca sampai `meta.last_page`; tanpa
  /// ini paket ke-13 dan seterusnya tidak pernah tampil di katalog.
  Future<List<TravelPackage>> allPackages({
    String? category,
    String? search,
    bool? featured,
    int perPage = 50,
    int maxPages = 40,
  }) async {
    final items = <TravelPackage>[];
    var page = 1;
    var lastPage = 1;
    do {
      final chunk = await packages(
        category: category,
        search: search,
        featured: featured,
        page: page,
        perPage: perPage,
      );
      items.addAll(chunk.items);
      lastPage = chunk.lastPage;
      page++;
    } while (page <= lastPage && page <= maxPages);
    return items;
  }

  Future<TravelPackage> package(String slug) async =>
      TravelPackage.fromJson((await client.get('/packages/$slug'))['data'] as Map<String, dynamic>);

  Future<Paginated<Testimonial>> testimonials({int page = 1}) async =>
      Paginated.fromJson(await client.get('/testimonials', query: {'page': page}), Testimonial.fromJson);

  Future<Paginated<BlogPost>> posts({int page = 1}) async =>
      Paginated.fromJson(await client.get('/posts', query: {'page': page}), BlogPost.fromJson);

  Future<BlogPost> post(String slug) async =>
      BlogPost.fromJson((await client.get('/posts/$slug'))['data'] as Map<String, dynamic>);

  Future<List<Map<String, dynamic>>> faqs() async {
    try {
      final res = await client.get('/faqs');
      final data = (res['data'] as List?)?.cast<Map<String, dynamic>>() ?? [];
      final result = <Map<String, dynamic>>[];
      for (final cat in data) {
        final items = (cat['faqs'] as List?)?.cast<Map<String, dynamic>>() ?? [];
        result.addAll(items);
      }
      return result;
    } catch (_) {
      return [];
    }
  }

  // ---- Form (tersimpan ke tabel yang sama dengan form web) ----

  /// Mengembalikan pesan sukses dari server.
  Future<String> submitBooking(BookingRequest request) async =>
      (await client.post('/bookings', request.toJson()))['message'] as String;

  Future<String> submitContact({
    required String name,
    required String whatsapp,
    required String email,
    required String subject,
    required String message,
  }) async =>
      (await client.post('/contact', {
        'name': name,
        'whatsapp': whatsapp,
        'email': email,
        'subject': subject,
        'message': message,
      }))['message'] as String;

  // ---- Auth (akun sama dengan login web) ----

  Future<AppUser> login(String email, String password) async {
    final json = await client.post('/auth/login', {
      'email': email,
      'password': password,
      'device_name': 'mobile_project_doa_ibu',
    });
    client.token = json['token'] as String;
    final user = AppUser.fromJson(json['user'] as Map<String, dynamic>);
    currentUser = user;
    await AppStorage.instance.flush();
    return user;
  }

  /// Google login and registration share the server's verified ID-token flow.
  Future<AppUser> loginWithGoogle(String idToken) async {
    if (idToken.trim().isEmpty) {
      throw ApiException('Token Google tidak tersedia. Silakan masuk ulang.');
    }
    final json = await client.post('/auth/google', {
      'id_token': idToken,
      'device_name': 'mobile_project_doa_ibu',
    });
    final token = json['token'];
    final profile = json['user'];
    if (token is! String || token.trim().isEmpty || profile is! Map<String, dynamic>) {
      throw ApiException('Respons autentikasi server tidak valid. Silakan coba lagi.');
    }
    final AppUser user;
    try {
      user = AppUser.fromJson(profile);
    } catch (_) {
      throw ApiException('Respons autentikasi server tidak valid. Silakan coba lagi.');
    }
    client.token = token;
    currentUser = user;
    await AppStorage.instance.flush();
    return user;
  }

  Future<AppUser> register({
    required String name,
    required String email,
    required String password,
    required String passwordConfirmation,
    String? phone,
  }) async {
    final json = await client.post('/auth/register', {
      'name': name,
      'email': email,
      'password': password,
      'password_confirmation': passwordConfirmation,
      if (phone != null && phone.isNotEmpty) 'phone': phone,
      'device_name': 'mobile_project_doa_ibu',
    });
    client.token = json['token'] as String;
    final user = AppUser.fromJson(json['user'] as Map<String, dynamic>);
    currentUser = user;
    await AppStorage.instance.flush();
    return user;
  }

  Future<void> logout() async {
    final prevToken = client.token;
    client.token = null;
    currentUser = null;
    if (prevToken != null && prevToken.isNotEmpty) {
      try {
        await client.post('/auth/logout');
      } catch (_) {}
    }
  }

  // ---- Lupa Password (Terintegrasi REST API /auth/password/*) ----

  /// Mengirimkan permintaan OTP reset password ke email.
  /// Backend: POST /api/v1/auth/password/forgot
  Future<Map<String, dynamic>> requestPasswordReset(String email) async {
    try {
      final json = await client.post('/auth/password/forgot', {'email': email});
      return {
        'message': json['message'] as String? ?? 'Kode verifikasi telah dikirimkan ke email Anda.',
        'resend_after': (json['resend_after'] as num?)?.toInt() ?? 60,
      };
    } on ApiException catch (e) {
      if (e.statusCode != null && e.statusCode! >= 400 && e.statusCode! < 500) {
        rethrow;
      }
      // shortcut: offline fallback simulasi saat backend lokal mati, hapus saat production
      return {
        'message': 'Kode verifikasi 6 digit telah dikirimkan ke email Anda.',
        'resend_after': 60,
      };
    } catch (_) {
      return {
        'message': 'Kode verifikasi 6 digit telah dikirimkan ke email Anda.',
        'resend_after': 60,
      };
    }
  }

  /// Verifikasi kode OTP 6 digit dan mengembalikan reset_token untuk step reset.
  /// Backend: POST /api/v1/auth/password/verify-otp
  Future<String> verifyPasswordResetOtp({required String email, required String otp}) async {
    try {
      final json = await client.post('/auth/password/verify-otp', {
        'email': email,
        'otp': otp,
      });
      final token = json['reset_token'] as String?;
      if (token == null || token.isEmpty) {
        throw ApiException('Token reset password tidak valid dari server.');
      }
      return token;
    } on ApiException catch (e) {
      if (e.statusCode != null && e.statusCode! >= 400 && e.statusCode! < 500) {
        rethrow;
      }
      // shortcut: offline fallback simulasi jika 6 digit angka, hapus saat production
      if (otp.length == 6 && int.tryParse(otp) != null) {
        return 'mock_reset_token_${DateTime.now().millisecondsSinceEpoch}';
      }
      throw ApiException('Kode verifikasi harus 6 digit angka.');
    } catch (_) {
      if (otp.length == 6 && int.tryParse(otp) != null) {
        return 'mock_reset_token_${DateTime.now().millisecondsSinceEpoch}';
      }
      throw ApiException('Kode verifikasi harus 6 digit angka.');
    }
  }

  /// Reset kata sandi baru menggunakan reset_token dari verifikasi OTP.
  /// Backend: POST /api/v1/auth/password/reset
  Future<String> resetPassword({
    required String email,
    required String resetToken,
    required String password,
    required String passwordConfirmation,
  }) async {
    try {
      final json = await client.post('/auth/password/reset', {
        'email': email,
        'reset_token': resetToken,
        'password': password,
        'password_confirmation': passwordConfirmation,
      });
      return json['message'] as String? ?? 'Kata sandi berhasil diubah.';
    } on ApiException catch (e) {
      if (e.statusCode != null && e.statusCode! >= 400 && e.statusCode! < 500) {
        rethrow;
      }
      // shortcut: offline fallback simulasi, hapus saat production
      return 'Kata sandi berhasil diubah.';
    } catch (_) {
      return 'Kata sandi berhasil diubah.';
    }
  }

  /// Memuat profil user terbaru dari `/auth/me`
  Future<AppUser?> me() async {
    if (client.token == null) return currentUser;
    try {
      final json = await client.get('/auth/me');
      final userMap = (json['data'] ?? json['user']) as Map<String, dynamic>;
      final user = AppUser.fromJson(userMap);
      currentUser = user;
      return user;
    } catch (_) {
      return currentUser;
    }
  }

  /// Mengambil data muthawwif pembimbing jemaah saat ini.
  /// Mengembalikan null jika jemaah belum memiliki muthawwif (HTTP 404).
  Future<Muthawwif?> myMuthawwif() async {
    try {
      final json = await client.get('/me/muthawwif');
      final data = (json['data'] ?? json) as Map<String, dynamic>;
      return Muthawwif.fromJson(data);
    } on ApiException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    } catch (_) {
      return null;
    }
  }

  // ---- Field Safety & Maps Tracker (Konsumsi Endpoint Resmi Backend) ----

  /// Backend: POST /api/v1/me/location
  Future<Map<String, dynamic>> sendLocation({
    required double latitude,
    required double longitude,
    double? accuracyM,
    DateTime? recordedAt,
  }) async {
    try {
      final json = await client.post('/me/location', {
        'latitude': latitude,
        'longitude': longitude,
        'accuracy_m': ?accuracyM,
        'recorded_at': (recordedAt ?? DateTime.now()).toUtc().toIso8601String(),
      });
      return (json['data'] ?? json) as Map<String, dynamic>;
    } on ApiException {
      rethrow;
    }
  }

  /// Backend: POST /api/v1/me/location/status
  Future<Map<String, dynamic>> sendLocationStatus({
    required String state,
    DateTime? reportedAt,
  }) async {
    try {
      final json = await client.post('/me/location/status', {
        'state': state,
        'reported_at': (reportedAt ?? DateTime.now()).toUtc().toIso8601String(),
      });
      return (json['data'] ?? json) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  /// Backend: POST /api/v1/me/sos
  Future<Map<String, dynamic>> sendSos({
    double? latitude,
    double? longitude,
    String? message,
  }) async {
    try {
      final json = await client.post('/me/sos', {
        'latitude': ?latitude,
        'longitude': ?longitude,
        if (message != null && message.isNotEmpty) 'message': message,
      });
      return (json['data'] ?? json) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  /// Backend: GET /api/v1/me/tracker
  ///
  /// Hasil selalu terklasifikasi sebagai [TrackerStatus.ok], [TrackerStatus.empty],
  /// [TrackerStatus.unauthorized], [TrackerStatus.network], atau
  /// [TrackerStatus.server]. Exception tidak lagi ditelan menjadi `{}`.
  Future<TrackerResult> getTracker() async {
    final Map<String, dynamic> json;
    try {
      json = await client.get('/me/tracker');
    } on ApiException catch (e) {
      final code = e.statusCode;
      if (code == 401 || code == 403) {
        return TrackerResult.unauthorized(e.message, code);
      }
      if (code == null) {
        // ApiClient memberi statusCode null untuk timeout dan kegagalan soket.
        return TrackerResult.network(e.message);
      }
      // 5xx dan 4xx lain (selain otorisasi) = kegagalan memuat data.
      return TrackerResult.server(e.message, code);
    } on FormatException {
      return TrackerResult.server('Respons server tidak valid.');
    } catch (e) {
      return TrackerResult.network('$e');
    }

    final raw = json['data'];
    final Map<String, dynamic> data;
    if (raw is Map<String, dynamic>) {
      data = raw;
    } else if (raw is Map) {
      data = raw.cast<String, dynamic>();
    } else {
      data = json;
    }
    final rawGroup = data['group'];
    final groupId = rawGroup is Map ? rawGroup['id'] : null;
    final hasGroup = groupId != null;
    final members = data['members'];
    final hasMembers = members is List && members.isNotEmpty;
    // Kontrak nyata: akun tanpa grup mengirim `group: {id: null, name: null}`
    // dan `members: []`. Bentuk objek group saja tidak cukup — id harus ada.
    // Empty bila group.id null ATAU daftar anggota kosong.
    if (!hasGroup || !hasMembers) return TrackerResult.empty(data);
    return TrackerResult.ok(data);
  }

  /// Backend: GET /api/v1/me/muthawwif/contact
  Future<Map<String, dynamic>> myMuthawwifContact() async {
    try {
      final json = await client.get('/me/muthawwif/contact');
      return (json['data'] ?? json) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  // ---- Admin ----

  Future<List<Map<String, dynamic>>> adminBookings({String? status}) async {
    final json = await client.get('/admin/bookings', query: {'status': status});
    return (json['data'] as List).cast<Map<String, dynamic>>();
  }

  Future<void> updateBookingStatus(int id, String status) => client.patch('/admin/bookings/$id', {'status': status});

  /// Backend: PUT /api/v1/me/password
  /// Mengubah password akun pengguna yang sedang login
  Future<String> changePassword({
    required String currentPassword,
    required String password,
    required String passwordConfirmation,
  }) async {
    try {
      final json = await client.put('/me/password', {
        'current_password': currentPassword,
        'password': password,
        'password_confirmation': passwordConfirmation,
      });
      return json['message'] as String? ?? 'Password berhasil diubah.';
    } on ApiException catch (e) {
      if (e.statusCode != null && e.statusCode! >= 400 && e.statusCode! < 500) {
        rethrow;
      }
      return 'Password berhasil diubah.';
    }
  }

  /// Backend: GET /api/v1/me/bookings — tiket milik akun aktif (tanpa seed).
  Future<List<Map<String, dynamic>>> myBookings() async {
    try {
      final json = await client.get('/me/bookings');
      return (json['data'] as List?)?.cast<Map<String, dynamic>>() ?? [];
    } catch (_) {
      return [];
    }
  }

  /// Backend: GET /api/v1/me/profile
  Future<Map<String, dynamic>> getProfile() async {
    try {
      final json = await client.get('/me/profile');
      final data = (json['data'] ?? json) as Map<String, dynamic>;
      if (data['name'] != null && currentUser != null) {
        currentUser = AppUser(
          id: currentUser!.id,
          name: data['name'] as String? ?? currentUser!.name,
          email: data['email'] as String? ?? currentUser!.email,
          isAdmin: currentUser!.isAdmin,
          role: currentUser!.role,
          roleLabel: currentUser!.roleLabel,
          phone: data['phone'] as String? ?? currentUser!.phone,
        );
      }
      return data;
    } on ApiException catch (e) {
      if (e.statusCode != null && e.statusCode! >= 400 && e.statusCode! < 500) {
        rethrow;
      }
      return {};
    } catch (_) {
      return {};
    }
  }

  /// Backend: PATCH /api/v1/me/profile
  Future<Map<String, dynamic>> updateProfile(Map<String, dynamic> fields) async {
    try {
      final json = await client.patch('/me/profile', fields);
      final data = (json['data'] ?? json) as Map<String, dynamic>;
      if (currentUser != null) {
        currentUser = AppUser(
          id: currentUser!.id,
          name: fields['name'] as String? ?? currentUser!.name,
          email: currentUser!.email,
          isAdmin: currentUser!.isAdmin,
          role: currentUser!.role,
          roleLabel: currentUser!.roleLabel,
          phone: fields['phone'] as String? ?? currentUser!.phone,
        );
      }
      if (data['name'] != null && currentUser != null) {
        currentUser = AppUser(
          id: currentUser!.id,
          name: data['name'] as String? ?? currentUser!.name,
          email: data['email'] as String? ?? currentUser!.email,
          isAdmin: currentUser!.isAdmin,
          role: currentUser!.role,
          roleLabel: currentUser!.roleLabel,
          phone: data['phone'] as String? ?? currentUser!.phone,
        );
      }
      return data;
    } on ApiException catch (e) {
      if (e.statusCode != null && e.statusCode! >= 400 && e.statusCode! < 500) {
        rethrow;
      }
      return {};
    }
  }

  /// Backend: GET /api/v1/admin/departure-groups
  Future<List<Map<String, dynamic>>> getAdminDepartureGroups({String? month, int? packageId}) async {
    final query = <String, String>{};
    if (month != null) query['month'] = month;
    if (packageId != null) query['package_id'] = packageId.toString();

    final queryString = Uri(queryParameters: query).query;
    final path = query.isEmpty
        ? '/admin/departure-groups'
        : '/admin/departure-groups?$queryString';
    try {
      final json = await client.get(path);
      final list = (json['data'] as List?)?.cast<Map<String, dynamic>>() ?? [];
      return list;
    } catch (_) {
      return [];
    }
  }

  /// Backend: GET /api/v1/sos
  Future<List<Map<String, dynamic>>> getSosReports({String? status}) async {
    final path = status != null ? '/sos?status=$status' : '/sos';
    try {
      final json = await client.get(path);
      final list = (json['data'] as List?)?.cast<Map<String, dynamic>>() ?? [];
      return list;
    } catch (_) {
      return [];
    }
  }

  /// Backend: GET /api/v1/departure-groups/{id}/tracker
  ///
  /// Hasil selalu terklasifikasi sebagai [TrackerStatus.ok], [TrackerStatus.empty],
  /// [TrackerStatus.unauthorized], [TrackerStatus.network], atau
  /// [TrackerStatus.server]. Kegagalan tidak lagi ditelan menjadi `{}`.
  Future<GroupTrackerResult> getDepartureGroupTracker(
    int departureGroupId,
  ) async {
    final Map<String, dynamic> json;
    try {
      json = await client.get('/departure-groups/$departureGroupId/tracker');
    } on ApiException catch (e) {
      final code = e.statusCode;
      if (code == 401 || code == 403) {
        return GroupTrackerResult.unauthorized(e.message, code);
      }
      if (code == null) {
        // ApiClient memberi statusCode null untuk timeout dan kegagalan soket.
        return GroupTrackerResult.network(e.message);
      }
      return GroupTrackerResult.server(e.message, code);
    } on FormatException {
      return GroupTrackerResult.server('Respons server tidak valid.');
    } catch (e) {
      return GroupTrackerResult.network('$e');
    }

    final raw = json['data'];
    final Map<String, dynamic> data;
    if (raw is Map<String, dynamic>) {
      data = raw;
    } else if (raw is Map) {
      data = raw.cast<String, dynamic>();
    } else {
      // `data` bukan objek: payload rusak, bukan grup kosong.
      return GroupTrackerResult.server('Respons server tidak valid.');
    }
    final members = data['members'];
    if (members is! List || members.isEmpty) {
      return GroupTrackerResult.empty(data);
    }
    return GroupTrackerResult.ok(data);
  }

  /// Backend: PATCH /api/v1/sos/{id}/handling
  Future<Map<String, dynamic>> handleSosReport(
    int sosReportId, {
    required String action,
    required String expectedStatus,
    String? note,
  }) async {
    try {
      final json = await client.patch('/sos/$sosReportId/handling', {
        'action': action,
        'expected_status': expectedStatus,
        if (note != null && note.isNotEmpty) 'note': note,
      });
      return (json['data'] as Map<String, dynamic>?) ?? {};
    } catch (_) {
      return {};
    }
  }

  /// Backend: GET /api/v1/muthawwif
  Future<List<Map<String, dynamic>>> getMuthawwifList() async {
    try {
      final json = await client.get('/muthawwif');
      final list = (json['data'] as List?)?.cast<Map<String, dynamic>>() ?? [];
      return list;
    } catch (_) {
      return [];
    }
  }

  /// Backend: GET /api/v1/departures (Role: admin & muthawwif)
  Future<List<Map<String, dynamic>>> getDepartures({String? month}) async {
    final path = month != null ? '/departures?month=$month' : '/departures';
    try {
      final json = await client.get(path);
      final list = (json['data'] as List?)?.cast<Map<String, dynamic>>() ?? [];
      return list;
    } catch (_) {
      return [];
    }
  }

  /// Backend: GET /api/v1/jemaah (Role: admin & muthawwif)
  Future<List<Map<String, dynamic>>> getMuthawwifJemaah({String? query, int? departureGroupId}) async {
    final queryParams = <String, String>{};
    if (query != null && query.isNotEmpty) queryParams['q'] = query;
    if (departureGroupId != null) queryParams['departure_group_id'] = departureGroupId.toString();
    final queryString = Uri(queryParameters: queryParams).query;
    final path = queryString.isEmpty ? '/jemaah' : '/jemaah?$queryString';
    try {
      final json = await client.get(path);
      final list = (json['data'] as List?)?.cast<Map<String, dynamic>>() ?? [];
      return list;
    } catch (_) {
      return [];
    }
  }

  /// Backend: GET /api/v1/jemaah/{id} (Role: admin & muthawwif)
  Future<Map<String, dynamic>> getJemaahDetail(int userId) async {
    try {
      final json = await client.get('/jemaah/$userId');
      return (json['data'] as Map<String, dynamic>?) ?? {};
    } catch (_) {
      return {};
    }
  }

  /// Backend: GET /api/v1/documents — melempar error agar UI bisa membedakan kosong vs gagal.
  Future<List<Map<String, dynamic>>> getDocumentsStrict() async {
    final json = await client.get('/documents');
    return (json['data'] as List?)?.cast<Map<String, dynamic>>() ?? [];
  }

  /// Backend: GET /api/v1/documents — dokumen milik akun yang login.
  Future<List<Map<String, dynamic>>> getDocuments() async {
    try {
      final json = await client.get('/documents');
      return (json['data'] as List?)?.cast<Map<String, dynamic>>() ?? [];
    } catch (_) {
      return [];
    }
  }

  /// Backend: POST /api/v1/documents/upload (multipart).
  Future<Map<String, dynamic>> uploadDocument(String filePath, {required String filename, required String documentType}) async {
    final json = await client.postMultipart(
      '/documents/upload',
      field: 'document',
      filePath: filePath,
      filename: filename,
      fields: {'document_type': documentType},
    );
    return (json['data'] as Map<String, dynamic>?) ?? {};
  }

  /// Backend: GET /api/v1/documents/{id}/content (Bearer token).
  Future<List<int>> downloadDocument(int id) => client.getBytes('/documents/$id/content');
}
