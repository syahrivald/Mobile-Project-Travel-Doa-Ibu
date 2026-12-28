import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_config.dart';
import 'storage/app_storage.dart';

/// Error dari API. [errors] berisi pesan validasi per field (HTTP 422).
class ApiException implements Exception {
  ApiException(
    this.message, {
    this.statusCode,
    this.errors = const {},
    this.errorCode,
    this.retryAfterSeconds,
  });

  final String message;
  final int? statusCode;
  final Map<String, List<String>> errors;

  /// Kode mesin dari backend (`code`/`error`), bila ada. Dipakai untuk
  /// membedakan penyebab tanpa menebak dari teks pesan.
  final String? errorCode;

  /// Nilai `Retry-After` (detik) bila server mengirimkannya dan bisa dibaca.
  final int? retryAfterSeconds;

  @override
  String toString() => message;
}

/// Wrapper tipis di atas package:http: JSON, token Bearer, dan error handling.
class ApiClient {
  ApiClient({http.Client? httpClient, String? baseUrl})
      : _http = httpClient ?? http.Client(),
        _baseUrl = baseUrl ?? ApiConfig.baseUrl {
    _token = AppStorage.instance.get('auth_token');
  }

  final http.Client _http;
  final String _baseUrl;


  String? _token;

  /// Dipanggil saat server menolak token yang sedang dipakai: token
  /// kedaluwarsa/dicabut (401) atau akunnya dinonaktifkan admin (403).
  void Function(String message)? onSessionExpired;

  /// Token Sanctum hasil login; tersimpan persisten di AppStorage.
  String? get token => _token;
  set token(String? val) {
    _token = val;
    if (val != null && val.isNotEmpty) {
      AppStorage.instance.set('auth_token', val);
    } else {
      AppStorage.instance.remove('auth_token');
    }
  }

  Future<Map<String, dynamic>> get(String path, {Map<String, dynamic>? query}) {
    final params = query?.map((k, v) => MapEntry(k, '$v'))
      ?..removeWhere((_, v) => v == 'null' || v.isEmpty);
    return _send(() => _http.get(_uri(path, params), headers: _headers()));
  }

  Future<Map<String, dynamic>> post(String path, [Map<String, dynamic>? body]) {
    return _send(() => _http.post(_uri(path), headers: _headers(), body: jsonEncode(body ?? {}),
      ),
    );
  }

  /// POST dengan header tambahan (mis. Idempotency-Key untuk SOS).
  Future<Map<String, dynamic>> postWithHeaders(
    String path,
    Map<String, dynamic> body,
    Map<String, String> headers,
  ) {
    return _send(() => _http.post(
          _uri(path),
          headers: {..._headers(), ...headers},
          body: jsonEncode(body),
        ),
    );
  }

  Future<Map<String, dynamic>> patch(String path, Map<String, dynamic> body) {
    return _send(() => _http.patch(_uri(path), headers: _headers(), body: jsonEncode(body)),
    );
  }

  Future<Map<String, dynamic>> put(String path, [Map<String, dynamic>? body]) {
    return _send(() => _http.put(_uri(path), headers: _headers(), body: jsonEncode(body ?? {}),
      ),
    );
  }

  Future<Map<String, dynamic>> delete(String path) {
    return _send(() => _http.delete(_uri(path), headers: _headers()));
  }


  /// Unggah berkas multipart (dokumen). Mengembalikan JSON seperti [_send].
  Future<Map<String, dynamic>> postMultipart(
    String path, {
    required String field,
    required String filePath,
    required String filename,
    Map<String, String> fields = const {},
  }) async {
    final sentToken = token;
    final request = http.MultipartRequest('POST', _uri(path))
      ..headers.addAll({
        'Accept': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      })
      ..fields.addAll(fields)
      ..files.add(await http.MultipartFile.fromPath(field, filePath, filename: filename),
      );

    final http.Response response;
    try {
      // Lewat client yang sama dengan request lain (dulu `request.send()` memakai
      // client baru, sehingga unggahan tidak bisa diuji). Foto/PDF beberapa MB di
      // jaringan seluler butuh waktu lebih lama daripada request biasa.
      final streamed = await _http.send(request).timeout(ApiConfig.uploadTimeout);
      response = await http.Response.fromStream(streamed).timeout(ApiConfig.timeout);
    } on TimeoutException {
      throw ApiException('Unggahan melewati batas waktu. Coba lagi.');
    } catch (_) {
      throw ApiException('Tidak dapat mengunggah berkas ke server.');
    }

    final success = response.statusCode >= 200 && response.statusCode < 300;
    dynamic decoded;
    try {
      decoded = response.body.isEmpty ? <String, dynamic>{} : jsonDecode(response.body);
    } on FormatException {
      // Server/proxy bisa membalas halaman HTML (mis. 413 berkas terlalu besar, 502).
      if (success) throw ApiException('Respons server tidak valid. Coba lagi.');
      decoded = <String, dynamic>{};
    }
    final body = decoded is Map<String, dynamic> ? decoded : <String, dynamic>{'data': decoded};
    if (success) return body;

    _throwApiError(
      response,
      body,
      sentToken: sentToken,
      fallback: response.statusCode == 413
          ? 'Ukuran berkas terlalu besar untuk server. Perkecil berkas lalu coba lagi.'
          : 'Gagal mengunggah berkas (${response.statusCode}).',
    );
  }

  /// Unduh isi berkas (dokumen) dengan token Bearer.
  Future<List<int>> getBytes(String path) async {
    final sentToken = token;
    final http.Response response;
    try {
      response = await _http.get(_uri(path), headers: {
        'Accept': '*/*',
        if (token != null) 'Authorization': 'Bearer $token',
      },
          ).timeout(ApiConfig.timeout);
    } on TimeoutException {
      throw ApiException('Unduhan melewati batas waktu.');
    } catch (_) {
      throw ApiException('Tidak dapat mengunduh berkas.');
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return response.bodyBytes;
    }
    _notifyIfSessionExpired(response.statusCode, sentToken);
    throw ApiException('Gagal mengunduh berkas (${response.statusCode}).', statusCode: response.statusCode,
    );
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final uri = Uri.parse('$_baseUrl$path');
    return query == null || query.isEmpty ? uri : uri.replace(queryParameters: query);
  }

  Map<String, String> _headers() => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  Future<Map<String, dynamic>> _send(Future<http.Response> Function() request,
  ) async {
    final sentToken = token;
    final http.Response response;
    try {
      response = await request().timeout(ApiConfig.timeout);
    } on TimeoutException {
      throw ApiException('Server tidak merespons. Coba lagi.');
    } catch (_) {
      // Jangan bocorkan URL internal/server ke pesan pengguna.
      throw ApiException(
        'Tidak dapat terhubung ke server. Periksa koneksi lalu coba lagi.',
      );
    }

    final dynamic decoded;
    try {
      decoded = response.body.isEmpty ? <String, dynamic>{} : jsonDecode(response.body);
    } on FormatException {
      // Proxy/gateway bisa membalas HTML (mis. 502/503/504), bukan JSON.
      // Untuk respons error, jangan biarkan kegagalan parse menutupi kode
      // status; untuk respons sukses, body rusak tetap harus terlihat.
      if (response.statusCode >= 200 && response.statusCode < 300) rethrow;
      return _throwApiError(response, <String, dynamic>{}, sentToken: sentToken);
    }
    final body = decoded is Map<String, dynamic> ? decoded : <String, dynamic>{'data': decoded};

    if (response.statusCode >= 200 && response.statusCode < 300) return body;

    return _throwApiError(response, body, sentToken: sentToken);
  }

  /// Sesi berakhir bila server menolak token (401) atau akunnya dinonaktifkan admin
  /// (403 `account_inactive`). Hanya berlaku bila request tadi memang membawa token
  /// dan token itu masih yang aktif (bukan token lama dari sebelum login ulang).
  void _notifyIfSessionExpired(int statusCode, String? sentToken, {String? code, String? message}) {
    if (sentToken == null || sentToken.isEmpty || sentToken != token) return;
    if (statusCode == 403 && code == 'account_inactive') {
      onSessionExpired?.call(message ?? 'Akun Anda sedang dinonaktifkan.');
    } else if (statusCode == 401) {
      onSessionExpired?.call('Sesi Anda sudah berakhir. Silakan masuk kembali.');
    }
  }

  Never _throwApiError(
    http.Response response,
    Map<String, dynamic> body, {
    String? sentToken,
    String? fallback,
  }) {
    final errors = <String, List<String>>{};
    if (body['errors'] is Map) {
      (body['errors'] as Map).forEach((key, value) {
        errors['$key'] = value is List ? value.map((e) => '$e').toList() : ['$value'];
      });
    }
    final status = response.statusCode;
    final bodyMessage = body['message'];
    final rawCode = body['code'] ?? body['error_code'] ?? body['error'];
    // BUG-039: 5xx tidak boleh menampilkan detail internal (SQL, stack trace, nama file),
    // dan kegagalan server harus terbaca "gangguan server" — bukan "server tidak merespons"
    // (yang berarti timeout / tidak ada koneksi).
    final technical = bodyMessage is String &&
        ((status >= 500 &&
                RegExp(
                  r'^(Server Error|Internal Server Error|Service Unavailable|Bad Gateway|Gateway Timeout)\.?$',
                  caseSensitive: false,
                ).hasMatch(bodyMessage.trim())) ||
            RegExp(r'SQLSTATE|Stack trace|Exception|\.php\b|#\d+\s|App\\')
                .hasMatch(bodyMessage));
    final fallbackMessage = fallback ??
        (status >= 500
            ? 'Terjadi gangguan pada server ($status). Coba lagi beberapa saat.'
            : 'Terjadi kesalahan ($status).');
    final message = bodyMessage is String &&
            bodyMessage.trim().isNotEmpty &&
            !technical
        ? bodyMessage
        : fallbackMessage;
    _notifyIfSessionExpired(status, sentToken, code: rawCode?.toString(), message: message);
    final retryHeader = response.headers['retry-after'];
    throw ApiException(
      message,
      statusCode: status,
      errors: errors,
      errorCode: rawCode is String ? rawCode : (rawCode?.toString()),
      retryAfterSeconds: retryHeader == null ? null : int.tryParse(retryHeader.trim()),
    );
  }
}
