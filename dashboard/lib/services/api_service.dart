import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import '../models/lost_person_report.dart';
import '../models/sos_request.dart';

class ApiService {
  final String baseUrl;
  final http.Client _client;

  ApiService({
    this.baseUrl = const String.fromEnvironment(
      'API_BASE_URL',
      defaultValue: 'http://localhost:8080/api',
    ),
    http.Client? client,
  }) : _client = client ?? http.Client();

  Future<Map<String, String>> _getHeaders() async {
    final user = FirebaseAuth.instance.currentUser;
    final token = user != null ? await user.getIdToken() : null;
    return {
      'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  Future<List<SOSRequest>> getSOSRequests({
    String? city,
    String? status,
  }) async {
    final queryParams = <String, String>{};
    if (city != null && city.isNotEmpty) queryParams['city'] = city;
    if (status != null && status.isNotEmpty) queryParams['status'] = status;

    final uri = Uri.parse('$baseUrl/sos').replace(queryParameters: queryParams.isNotEmpty ? queryParams : null);
    final headers = await _getHeaders();
    final response = await _client.get(uri, headers: headers);

    if (response.statusCode == 200) {
      final List<dynamic> jsonList = json.decode(response.body);
      return jsonList.map((j) => SOSRequest.fromJson(j as Map<String, dynamic>)).toList();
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
      return jsonList.map((j) => LostPersonReport.fromJson(j as Map<String, dynamic>)).toList();
    }
    throw ApiException('Failed to fetch lost person reports', response.statusCode);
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

  Future<Map<String, dynamic>> getEnvironmentStatus(double lat, double lon) async {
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

  Future<bool> updateLocation({
    required double lat,
    required double lon,
    required String userId,
    required String city,
    double? speed,
    double? heading,
  }) async {
    final uri = Uri.parse('$baseUrl/location/update');
    final headers = await _getHeaders();
    final response = await _client.post(
      uri,
      headers: headers,
      body: json.encode({
        'lat': lat,
        'lon': lon,
        'userId': userId,
        'city': city,
        if (speed != null) 'speed': speed,
        if (heading != null) 'heading': heading,
      }),
    );
    return response.statusCode == 200;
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
