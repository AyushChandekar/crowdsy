import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../models/lost_person_report.dart';
import '../models/sos_request.dart';

class ApiService {
  final String baseUrl;
  final String mlBaseUrl;
  final http.Client _client;

  static const _configuredMlBaseUrl = String.fromEnvironment(
    'CROWDSY_ML_BASE_URL',
  );

  static String get defaultBaseUrl => 'http://localhost:8080/api';
  static String get defaultMlBaseUrl {
    if (_configuredMlBaseUrl.isNotEmpty) return _configuredMlBaseUrl;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return 'http://10.0.2.2:8000/ml';
    }
    return 'http://localhost:8000/ml';
  }

  ApiService({
    String? baseUrl,
    String? mlBaseUrl,
    http.Client? client,
  })  : baseUrl = baseUrl ?? defaultBaseUrl,
        mlBaseUrl = mlBaseUrl ?? defaultMlBaseUrl,
        _client = client ?? http.Client();

  Future<Map<String, String>> _getHeaders() async {
    final user = FirebaseAuth.instance.currentUser;
    final token = user != null ? await user.getIdToken() : null;
    return {
      'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  Future<Map<String, dynamic>> estimateCrowd(
      List<int> imageBytes, String fileName) async {
    final uri = Uri.parse('$mlBaseUrl/estimate');

    final request = http.MultipartRequest('POST', uri);
    request.files.add(
      http.MultipartFile.fromBytes(
        'file',
        imageBytes,
        filename: fileName,
        contentType: MediaType('image', 'jpeg'),
      ),
    );

    try {
      // 300 s timeout: PET runs on CPU — ~20-40 s when warm, up to ~90 s cold start.
      // The server-side pre-downscale (512 px cap) keeps inference tractable.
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

  Future<bool> broadcastAlert({
    required String title,
    required String message,
    required String city,
    String? zone,
  }) async {
    final uri = Uri.parse('$baseUrl/alerts/broadcast');
    final headers = await _getHeaders();
    final body = {
      'title': title,
      'message': message,
      'targetCity': city,
      if (zone != null && zone.isNotEmpty) 'targetZone': zone,
    };
    final response = await _client.post(
      uri,
      headers: headers,
      body: json.encode(body),
    );
    return response.statusCode == 200 || response.statusCode == 201;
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
    throw ApiException(
        'Failed to fetch environment status', response.statusCode);
  }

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

class ApiException implements Exception {
  final String message;
  final int statusCode;

  ApiException(this.message, this.statusCode);

  @override
  String toString() => 'ApiException($statusCode): $message';
}
