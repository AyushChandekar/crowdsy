import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../models/lost_person_report.dart';
import '../models/sos_request.dart';

/// HTTP client for the unified CrowdNavia Rust backend.
///
/// Every call carries the Firebase ID token as `Bearer` auth. The backend
/// runs on the developer machine at `http://localhost:8080/api` (web /
/// desktop / mobile with `adb reverse tcp:8080 tcp:8080` — see the
/// repository README). Override with `--dart-define=CROWDNAVIA_API_BASE_URL=…`.
class ApiService {
  final String baseUrl;
  final http.Client _client;

  static const _configuredBaseUrl = String.fromEnvironment(
    'CROWDNAVIA_API_BASE_URL',
  );

  static String get defaultBaseUrl =>
      _configuredBaseUrl.isNotEmpty ? _configuredBaseUrl : 'http://localhost:8080/api';

  ApiService({
    String? baseUrl,
    http.Client? client,
  })  : baseUrl = baseUrl ?? defaultBaseUrl,
        _client = client ?? http.Client();

  Future<Map<String, String>> _getHeaders() async {
    final user = FirebaseAuth.instance.currentUser;
    final token = user != null ? await user.getIdToken() : null;
    return {
      'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  // ---------------------------------------------------------------------------
  // Crowd estimation (native Rust PET SafeTensors model)
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> estimateCrowd(
      List<int> imageBytes, String fileName) async {
    final uri = Uri.parse('$baseUrl/crowd/estimate');

    final request = http.MultipartRequest('POST', uri);
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      final token = await user.getIdToken();
      if (token != null) {
        request.headers['Authorization'] = 'Bearer $token';
      }
    }
    request.files.add(
      http.MultipartFile.fromBytes(
        'file',
        imageBytes,
        filename: fileName,
        contentType: MediaType('image', 'jpeg'),
      ),
    );

    try {
      // 300 s timeout: PET runs on CPU — ~20-40 s when warm, longer cold.
      final streamedResponse = await _client.send(request).timeout(
            const Duration(seconds: 300),
          );
      final response = await http.Response.fromStream(streamedResponse).timeout(
            const Duration(seconds: 60),
          );

      if (response.statusCode == 200) {
        return json.decode(response.body) as Map<String, dynamic>;
      }
      throw ApiException('Failed to estimate crowd count', response.statusCode);
    } on TimeoutException catch (e) {
      throw ApiException('Request timed out: $e', 408);
    } catch (e) {
      rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // SOS
  // ---------------------------------------------------------------------------

  Future<List<SOSRequest>> getSOSRequests({
    String? city,
    String? status,
  }) async {
    final queryParams = <String, String>{};
    if (city != null && city.isNotEmpty) queryParams['city'] = city;
    if (status != null && status.isNotEmpty) queryParams['status'] = status;

    final uri = Uri.parse('$baseUrl/sos')
        .replace(queryParameters: queryParams.isNotEmpty ? queryParams : null);
    final headers = await _getHeaders();
    final response = await _client.get(uri, headers: headers);

    if (response.statusCode == 200) {
      final List<dynamic> jsonList = json.decode(response.body);
      return jsonList
          .map((j) => SOSRequest.fromJson(j as Map<String, dynamic>))
          .toList();
    }
    throw ApiException('Failed to fetch SOS requests', response.statusCode);
  }

  Future<SOSRequest?> createSos({
    required String emergencyType,
    required double lat,
    required double lon,
    required String city,
    String status = 'NEW',
  }) async {
    final uri = Uri.parse('$baseUrl/sos/create');
    final headers = await _getHeaders();
    final response = await _client.post(
      uri,
      headers: headers,
      body: json.encode({
        'emergencyType': emergencyType,
        'lat': lat,
        'lon': lon,
        'city': city,
        'status': status,
      }),
    );
    if (response.statusCode == 200 || response.statusCode == 201) {
      return SOSRequest.fromJson(json.decode(response.body));
    }
    throw ApiException('Failed to create SOS request', response.statusCode);
  }

  Future<bool> updateSOSStatus(String sosId, String status) async {
    final uri = Uri.parse('$baseUrl/sos/$sosId/status');
    final headers = await _getHeaders();
    final response = await _client.put(
      uri,
      headers: headers,
      body: json.encode({'status': status}),
    );
    return response.statusCode == 200;
  }

  Future<Map<String, dynamic>> getSOSStats() async {
    final uri = Uri.parse('$baseUrl/sos/stats');
    final headers = await _getHeaders();
    final response = await _client.get(uri, headers: headers);

    if (response.statusCode == 200) {
      return json.decode(response.body) as Map<String, dynamic>;
    }
    throw ApiException('Failed to fetch SOS stats', response.statusCode);
  }

  // ---------------------------------------------------------------------------
  // Lost persons
  // ---------------------------------------------------------------------------

  /// `status` filter: PENDING / APPROVED / REJECTED (omit for all).
  Future<List<LostPersonReport>> getLostPersons({
    String? status,
    String? city,
  }) async {
    final queryParams = <String, String>{};
    if (status != null && status.isNotEmpty) queryParams['status'] = status;
    if (city != null && city.isNotEmpty) queryParams['city'] = city;

    final uri = Uri.parse('$baseUrl/lost-persons')
        .replace(queryParameters: queryParams.isNotEmpty ? queryParams : null);
    final headers = await _getHeaders();
    final response = await _client.get(uri, headers: headers);

    if (response.statusCode == 200) {
      final List<dynamic> jsonList = json.decode(response.body);
      return jsonList
          .map((j) => LostPersonReport.fromJson(j as Map<String, dynamic>))
          .toList();
    }
    throw ApiException('Failed to fetch lost person reports', response.statusCode);
  }

  /// Approved-only list (public feed).
  Future<List<LostPersonReport>> getApprovedLostPersons({String? city}) async {
    final queryParams = <String, String>{};
    if (city != null && city.isNotEmpty) queryParams['city'] = city;

    final uri = Uri.parse('$baseUrl/lost-person/list')
        .replace(queryParameters: queryParams.isNotEmpty ? queryParams : null);
    final headers = await _getHeaders();
    final response = await _client.get(uri, headers: headers);

    if (response.statusCode == 200) {
      final List<dynamic> jsonList = json.decode(response.body);
      return jsonList
          .map((j) => LostPersonReport.fromJson(j as Map<String, dynamic>))
          .toList();
    }
    throw ApiException('Failed to fetch lost person reports', response.statusCode);
  }

  Future<List<LostPersonReport>> getPendingLostPersons() async {
    final uri = Uri.parse('$baseUrl/lost-persons/pending');
    final headers = await _getHeaders();
    final response = await _client.get(uri, headers: headers);

    if (response.statusCode == 200) {
      final List<dynamic> jsonList = json.decode(response.body);
      return jsonList
          .map((j) => LostPersonReport.fromJson(j as Map<String, dynamic>))
          .toList();
    }
    throw ApiException(
        'Failed to fetch lost person reports', response.statusCode);
  }

  Future<LostPersonReport?> createLostPerson({
    required String name,
    required String description,
    required String city,
    required double lat,
    required double lon,
    required String reporterName,
    List<int>? imageBytes,
    String? imageFileName,
  }) async {
    final uri = Uri.parse('$baseUrl/lost-person/create');
    final request = http.MultipartRequest('POST', uri);
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      final token = await user.getIdToken();
      if (token != null) request.headers['Authorization'] = 'Bearer $token';
    }
    request.fields['name'] = name;
    request.fields['description'] = description;
    request.fields['city'] = city;
    request.fields['lat'] = lat.toString();
    request.fields['lon'] = lon.toString();
    request.fields['reporterName'] = reporterName;
    if (imageBytes != null && imageBytes.isNotEmpty) {
      request.files.add(
        http.MultipartFile.fromBytes(
          'image',
          imageBytes,
          filename: imageFileName ?? 'report.jpg',
          contentType: MediaType('image', 'jpeg'),
        ),
      );
    }

    final streamed = await _client.send(request).timeout(
          const Duration(seconds: 120),
        );
    final response = await http.Response.fromStream(streamed);
    if (response.statusCode == 200 || response.statusCode == 201) {
      return LostPersonReport.fromJson(json.decode(response.body));
    }
    throw ApiException('Failed to create lost person report',
        response.statusCode);
  }

  Future<bool> approveLostPerson(String reportId) async {
    final uri = Uri.parse('$baseUrl/lost-persons/$reportId/approve');
    final headers = await _getHeaders();
    final response = await _client.put(uri, headers: headers);
    return response.statusCode == 200;
  }

  Future<bool> rejectLostPerson(String reportId) async {
    final uri = Uri.parse('$baseUrl/lost-persons/$reportId/reject');
    final headers = await _getHeaders();
    final response = await _client.put(uri, headers: headers);
    return response.statusCode == 200;
  }

  Future<bool> deleteLostPerson(String reportId) async {
    final uri = Uri.parse('$baseUrl/lost-persons/$reportId');
    final headers = await _getHeaders();
    final response = await _client.delete(uri, headers: headers);
    return response.statusCode == 200;
  }

  // ---------------------------------------------------------------------------
  // Alert broadcasts
  // ---------------------------------------------------------------------------

  Future<List<Map<String, dynamic>>> getAlerts({String? city}) async {
    final queryParams = <String, String>{};
    if (city != null && city.isNotEmpty) queryParams['city'] = city;

    final uri = Uri.parse('$baseUrl/alerts')
        .replace(queryParameters: queryParams.isNotEmpty ? queryParams : null);
    final headers = await _getHeaders();
    final response = await _client.get(uri, headers: headers);

    if (response.statusCode == 200) {
      final List<dynamic> jsonList = json.decode(response.body);
      return jsonList.cast<Map<String, dynamic>>();
    }
    throw ApiException('Failed to fetch alerts', response.statusCode);
  }

  Future<bool> broadcastAlert({
    required String title,
    required String message,
    required String city,
    String? zone,
    double? lat,
    double? lon,
  }) async {
    final uri = Uri.parse('$baseUrl/alerts');
    final headers = await _getHeaders();
    final body = {
      'title': title,
      'message': message,
      'targetCity': city,
      if (zone != null && zone.isNotEmpty) 'targetZone': zone,
      if (lat != null) 'lat': lat,
      if (lon != null) 'lon': lon,
    };
    final response = await _client.post(
      uri,
      headers: headers,
      body: json.encode(body),
    );
    return response.statusCode == 200 || response.statusCode == 201;
  }

  Future<bool> updateAlert(
    String alertId, {
    String? title,
    String? message,
    String? city,
    String? zone,
    double? lat,
    double? lon,
  }) async {
    final uri = Uri.parse('$baseUrl/alerts/$alertId');
    final headers = await _getHeaders();
    final body = <String, dynamic>{
      if (title != null) 'title': title,
      if (message != null) 'message': message,
      if (city != null) 'targetCity': city,
      if (zone != null) 'targetZone': zone,
      if (lat != null) 'lat': lat,
      if (lon != null) 'lon': lon,
    };
    final response = await _client.put(
      uri,
      headers: headers,
      body: json.encode(body),
    );
    return response.statusCode == 200;
  }

  Future<bool> deleteAlert(String alertId) async {
    final uri = Uri.parse('$baseUrl/alerts/$alertId');
    final headers = await _getHeaders();
    final response = await _client.delete(uri, headers: headers);
    return response.statusCode == 200;
  }

  // ---------------------------------------------------------------------------
  // Per-user crowd-surge alerts
  // ---------------------------------------------------------------------------

  /// Unread crowd alerts for the signed-in user (newest first).
  Future<List<Map<String, dynamic>>> getUserAlerts() async {
    final uri = Uri.parse('$baseUrl/user-alerts');
    final headers = await _getHeaders();
    final response = await _client.get(uri, headers: headers);

    if (response.statusCode == 200) {
      final List<dynamic> jsonList = json.decode(response.body);
      return jsonList.cast<Map<String, dynamic>>();
    }
    throw ApiException('Failed to fetch crowd alerts', response.statusCode);
  }

  Future<bool> dismissUserAlert(String alertId) async {
    final uri = Uri.parse('$baseUrl/user-alerts/$alertId/dismiss');
    final headers = await _getHeaders();
    final response = await _client.put(uri, headers: headers);
    return response.statusCode == 200;
  }

  // ---------------------------------------------------------------------------
  // Crowd tiles / live users (map data)
  // ---------------------------------------------------------------------------

  /// All crowd tiles (density map data).
  Future<List<Map<String, dynamic>>> getTiles() async {
    final uri = Uri.parse('$baseUrl/crowd/heatmap');
    final headers = await _getHeaders();
    final response = await _client.get(uri, headers: headers);

    if (response.statusCode == 200) {
      final List<dynamic> jsonList = json.decode(response.body);
      return jsonList.cast<Map<String, dynamic>>();
    }
    throw ApiException('Failed to fetch crowd tiles', response.statusCode);
  }

  /// Anonymised live user dots for the map.
  Future<List<Map<String, dynamic>>> getLiveUsers() async {
    final uri = Uri.parse('$baseUrl/location/users');
    final headers = await _getHeaders();
    final response = await _client.get(uri, headers: headers);

    if (response.statusCode == 200) {
      final List<dynamic> jsonList = json.decode(response.body);
      return jsonList.cast<Map<String, dynamic>>();
    }
    throw ApiException('Failed to fetch live users', response.statusCode);
  }

  // ---------------------------------------------------------------------------
  // Environment (weather + AQI)
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> getEnvironmentStatus(
      double lat, double lon) async {
    final uri = Uri.parse('$baseUrl/environment/status').replace(
      queryParameters: {
        'lat': lat.toString(),
        'lon': lon.toString(),
      },
    );
    final headers = await _getHeaders();
    final response = await _client.get(uri, headers: headers);

    if (response.statusCode == 200) {
      return json.decode(response.body) as Map<String, dynamic>;
    }
    throw ApiException('Failed to fetch environment status', response.statusCode);
  }

  // ---------------------------------------------------------------------------
  // Location updates (10 s GPS pings)
  // ---------------------------------------------------------------------------

  Future<void> updateLocation({
    required String userId,
    required double lat,
    required double lon,
    required String city,
  }) async {
    final uri = Uri.parse('$baseUrl/location/update');
    final headers = await _getHeaders();
    final body = {
      'userId': userId,
      'lat': lat,
      'lon': lon,
      'city': city,
    };
    final response = await _client.post(
      uri,
      headers: headers,
      body: json.encode(body),
    );

    if (response.statusCode != 200) {
      throw ApiException('Failed to update location', response.statusCode);
    }
  }

  void dispose() {
    _client.close();
  }
}

/// Emits [fetch]'s result immediately and then every [interval] — the local
/// replacement for Firestore's `snapshots()` streams (the Rust backend serves
/// plain HTTP). Errors are logged and the last good value is kept so a flaky
/// network never blanks the UI.
Stream<T> pollStream<T>(
  Duration interval,
  Future<T> Function() fetch,
) async* {
  while (true) {
    try {
      yield await fetch();
    } catch (e) {
      debugPrint('poll error: $e');
    }
    await Future<void>.delayed(interval);
  }
}

class ApiException implements Exception {
  final String message;
  final int statusCode;

  ApiException(this.message, this.statusCode);

  @override
  String toString() => 'ApiException($statusCode): $message';
}
