import 'dart:convert';

import 'package:http/http.dart' as http;

// ---------------------------------------------------------------------------
// Data classes
// ---------------------------------------------------------------------------

class WeatherData {
  final double temperature;
  final double humidity;
  final double rain;
  final int weatherCode;
  final double windSpeed;
  final double uvIndex;
  final DateTime timestamp;

  const WeatherData({
    required this.temperature,
    required this.humidity,
    required this.rain,
    required this.weatherCode,
    required this.windSpeed,
    required this.uvIndex,
    required this.timestamp,
  });

  /// Human-readable label derived from the WMO weather code.
  String get description => _wmoDescription(weatherCode);

  Map<String, dynamic> toJson() => {
        'temperature': temperature,
        'humidity': humidity,
        'rain': rain,
        'weatherCode': weatherCode,
        'windSpeed': windSpeed,
        'uvIndex': uvIndex,
        'description': description,
        'timestamp': timestamp.toIso8601String(),
      };

  static String _wmoDescription(int code) {
    if (code == 0) return 'Clear sky';
    if (code <= 3) return 'Partly cloudy';
    if (code <= 49) return 'Fog';
    if (code <= 59) return 'Drizzle';
    if (code <= 69) return 'Rain';
    if (code <= 79) return 'Snow';
    if (code <= 84) return 'Rain showers';
    if (code <= 89) return 'Snow showers';
    if (code <= 99) return 'Thunderstorm';
    return 'Unknown';
  }
}

class AirQualityData {
  final int aqi;
  final double pm25;
  final double pm10;
  final DateTime timestamp;

  const AirQualityData({
    required this.aqi,
    required this.pm25,
    required this.pm10,
    required this.timestamp,
  });

  /// AQI category per US EPA breakpoints.
  String get category {
    if (aqi <= 50) return 'Good';
    if (aqi <= 100) return 'Moderate';
    if (aqi <= 150) return 'Unhealthy for Sensitive Groups';
    if (aqi <= 200) return 'Unhealthy';
    if (aqi <= 300) return 'Very Unhealthy';
    return 'Hazardous';
  }

  Map<String, dynamic> toJson() => {
        'aqi': aqi,
        'pm25': pm25,
        'pm10': pm10,
        'category': category,
        'timestamp': timestamp.toIso8601String(),
      };
}

class EnvironmentData {
  final WeatherData weather;
  final AirQualityData airQuality;
  final String riskLevel; // LOW, MODERATE, HIGH, CRITICAL

  const EnvironmentData({
    required this.weather,
    required this.airQuality,
    required this.riskLevel,
  });

  Map<String, dynamic> toJson() => {
        'weather': weather.toJson(),
        'airQuality': airQuality.toJson(),
        'riskLevel': riskLevel,
      };
}

// ---------------------------------------------------------------------------
// Service
// ---------------------------------------------------------------------------

/// Free weather and air-quality data via Open-Meteo (no API key required).
class WeatherService {
  final http.Client _client;

  static const String _weatherBaseUrl =
      'https://api.open-meteo.com/v1/forecast';
  static const String _airQualityBaseUrl =
      'https://air-quality-api.open-meteo.com/v1/air-quality';

  WeatherService({http.Client? client}) : _client = client ?? http.Client();

  // ---------------------------------------------------------------------------
  // Public API
  // ---------------------------------------------------------------------------

  /// Fetch current weather for the given coordinates.
  Future<WeatherData> getWeather(double lat, double lon) async {
    final uri = Uri.parse(_weatherBaseUrl).replace(queryParameters: {
      'latitude': lat.toString(),
      'longitude': lon.toString(),
      'current':
          'temperature_2m,relative_humidity_2m,rain,weather_code,wind_speed_10m,uv_index',
      'timezone': 'auto',
    });

    final response = await _client.get(uri);
    if (response.statusCode != 200) {
      throw WeatherServiceException(
        'Weather API returned ${response.statusCode}',
      );
    }

    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final current = json['current'] as Map<String, dynamic>;

    return WeatherData(
      temperature: _toDouble(current['temperature_2m']),
      humidity: _toDouble(current['relative_humidity_2m']),
      rain: _toDouble(current['rain']),
      weatherCode: _toInt(current['weather_code']),
      windSpeed: _toDouble(current['wind_speed_10m']),
      uvIndex: _toDouble(current['uv_index']),
      timestamp: DateTime.tryParse(current['time']?.toString() ?? '') ??
          DateTime.now(),
    );
  }

  /// Fetch current air quality for the given coordinates.
  Future<AirQualityData> getAirQuality(double lat, double lon) async {
    final uri = Uri.parse(_airQualityBaseUrl).replace(queryParameters: {
      'latitude': lat.toString(),
      'longitude': lon.toString(),
      'current': 'us_aqi,pm2_5,pm10',
      'timezone': 'auto',
    });

    final response = await _client.get(uri);
    if (response.statusCode != 200) {
      throw WeatherServiceException(
        'Air quality API returned ${response.statusCode}',
      );
    }

    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final current = json['current'] as Map<String, dynamic>;

    return AirQualityData(
      aqi: _toInt(current['us_aqi']),
      pm25: _toDouble(current['pm2_5']),
      pm10: _toDouble(current['pm10']),
      timestamp: DateTime.tryParse(current['time']?.toString() ?? '') ??
          DateTime.now(),
    );
  }

  /// Fetch both weather and air quality, derive a risk level.
  Future<EnvironmentData> getFullEnvironment(double lat, double lon) async {
    final results = await Future.wait([
      getWeather(lat, lon),
      getAirQuality(lat, lon),
    ]);

    final weather = results[0] as WeatherData;
    final airQuality = results[1] as AirQualityData;
    final risk = getRiskLevel(weather, airQuality);

    return EnvironmentData(
      weather: weather,
      airQuality: airQuality,
      riskLevel: risk,
    );
  }

  /// Compute an environmental risk level from weather + air-quality data.
  ///
  /// Thresholds:
  /// - CRITICAL: AQI > 300, or weather code >= 95 (thunderstorm with hail)
  /// - HIGH:     AQI > 150, or rain > 10 mm/h, or UV > 8, or wind > 80 km/h
  /// - MODERATE: AQI > 100, or rain > 2.5 mm/h, or UV > 6, or wind > 50 km/h
  /// - LOW:      everything else
  String getRiskLevel(WeatherData weather, AirQualityData airQuality) {
    // CRITICAL
    if (airQuality.aqi > 300) return 'CRITICAL';
    if (weather.weatherCode >= 95) return 'CRITICAL';

    // HIGH
    if (airQuality.aqi > 150) return 'HIGH';
    if (weather.rain > 10) return 'HIGH';
    if (weather.uvIndex > 8) return 'HIGH';
    if (weather.windSpeed > 80) return 'HIGH';

    // MODERATE
    if (airQuality.aqi > 100) return 'MODERATE';
    if (weather.rain > 2.5) return 'MODERATE';
    if (weather.uvIndex > 6) return 'MODERATE';
    if (weather.windSpeed > 50) return 'MODERATE';

    return 'LOW';
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  static double _toDouble(dynamic v) => (v as num?)?.toDouble() ?? 0.0;
  static int _toInt(dynamic v) => (v as num?)?.toInt() ?? 0;

  void dispose() {
    _client.close();
  }
}

/// Thrown when a weather/air-quality API call fails.
class WeatherServiceException implements Exception {
  final String message;
  const WeatherServiceException(this.message);

  @override
  String toString() => 'WeatherServiceException: $message';
}
