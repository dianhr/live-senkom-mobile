import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class ApiException implements Exception {
  final String message;
  final int statusCode;
  final Map<String, dynamic>? data;

  ApiException(this.message, this.statusCode, [this.data]);

  @override
  String toString() => message;
}

class ApiService {
  ApiService._();
  static final ApiService instance = ApiService._();

  static const _kServerUrl = 'live_server_url';
  static const _kToken = 'live_api_token';

  String baseUrl = '';
  String? token;
  Map<String, dynamic>? currentUser;

  bool get hasToken => token != null && token!.isNotEmpty && baseUrl.isNotEmpty;

  Future<void> loadSavedSession() async {
    final prefs = await SharedPreferences.getInstance();
    baseUrl = prefs.getString(_kServerUrl) ?? '';
    token = prefs.getString(_kToken);
  }

  Future<void> setBaseUrl(String rawUrl) async {
    var clean = rawUrl.trim();
    while (clean.endsWith('/')) {
      clean = clean.substring(0, clean.length - 1);
    }
    baseUrl = clean;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kServerUrl, baseUrl);
  }

  Future<void> _saveToken(String? newToken) async {
    token = newToken;
    final prefs = await SharedPreferences.getInstance();
    if (newToken == null || newToken.isEmpty) {
      await prefs.remove(_kToken);
    } else {
      await prefs.setString(_kToken, newToken);
    }
  }

  Map<String, String> _headers({bool jsonBody = false}) {
    final h = <String, String>{
      'Accept': 'application/json',
    };
    if (jsonBody) {
      h['Content-Type'] = 'application/json';
    }
    if (token != null && token!.isNotEmpty) {
      h['Authorization'] = 'Bearer $token';
    }
    return h;
  }

  Uri _uri(String path) => Uri.parse('$baseUrl/$path');

  Future<Map<String, dynamic>> _get(String path) async {
    final res = await http
        .get(_uri(path), headers: _headers())
        .timeout(const Duration(seconds: 12));
    return _decode(res);
  }

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body) async {
    final res = await http
        .post(_uri(path), headers: _headers(jsonBody: true), body: jsonEncode(body))
        .timeout(const Duration(seconds: 12));
    return _decode(res);
  }

  Map<String, dynamic> _decode(http.Response res) {
    Map<String, dynamic> data;
    try {
      data = jsonDecode(res.body) as Map<String, dynamic>;
    } catch (_) {
      throw ApiException('Respon server tidak valid (HTTP ${res.statusCode}).', res.statusCode);
    }
    if (res.statusCode < 200 || res.statusCode >= 300 || data['ok'] == false) {
      throw ApiException(
        (data['error'] ?? 'Terjadi kesalahan server').toString(),
        res.statusCode,
        data,
      );
    }
    return data;
  }

  Future<Map<String, dynamic>?> me() async {
    final data = await _get('api/auth.php?action=me');
    final u = data['user'] as Map<String, dynamic>?;
    currentUser = u;
    return u;
  }

  Future<Map<String, dynamic>> login(String username, String password) async {
    final data = await _post('api/auth.php?action=login', {
      'username': username.trim(),
      'password': password,
      'device_name': 'Flutter Android',
    });
    await _saveToken(data['token']?.toString());
    currentUser = data['user'] as Map<String, dynamic>?;
    return currentUser!;
  }

  Future<void> logout() async {
    try {
      await _post('api/auth.php?action=logout', {});
    } catch (_) {}
    currentUser = null;
    await _saveToken(null);
  }

  Future<List<Map<String, dynamic>>> getRooms() async {
    final data = await _get('api/rooms.php?action=list');
    final list = (data['rooms'] as List<dynamic>? ?? []);
    return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<Map<String, dynamic>> joinRoom(int roomId, {String pin = ''}) {
    return _post('api/rooms.php?action=join', {'room_id': roomId, 'pin': pin});
  }

  Future<void> leaveRoom(int roomId) async {
    await _post('api/rooms.php?action=leave', {'room_id': roomId});
  }

  Future<Map<String, dynamic>> pollState(int roomId, int lastSignalId, bool holdingPtt) {
    final h = holdingPtt ? 1 : 0;
    return _get('api/state.php?room_id=$roomId&last_signal_id=$lastSignalId&holding_ptt=$h');
  }

  Future<Map<String, dynamic>> pttDown(int roomId) {
    return _post('api/floor.php?action=ptt_down', {'room_id': roomId});
  }

  Future<void> pttUp(int roomId) async {
    await _post('api/floor.php?action=ptt_up', {'room_id': roomId});
  }

  Future<Map<String, dynamic>> overridePtt(int roomId) {
    return _post('api/floor.php?action=override_ptt', {'room_id': roomId});
  }

  Future<void> forceMute(int roomId) async {
    await _post('api/floor.php?action=force_mute', {'room_id': roomId});
  }

  Future<void> queueJoin(int roomId) async {
    await _post('api/floor.php?action=queue_join', {'room_id': roomId});
  }

  Future<void> queueLeave(int roomId) async {
    await _post('api/floor.php?action=queue_leave', {'room_id': roomId});
  }

  Future<void> sendSignal(int roomId, int toUserId, String signalType, dynamic payload) async {
    await _post('api/signal.php', {
      'room_id': roomId,
      'to_user_id': toUserId,
      'signal_type': signalType,
      'payload': payload,
    });
  }
}
