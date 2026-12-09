package com.crowdsy.api.service;

import com.crowdsy.api.model.EnvironmentData;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;
import org.springframework.web.reactive.function.client.WebClient;

import java.time.Instant;
import java.util.Map;

@Service
public class WeatherService {

    private static final Logger log = LoggerFactory.getLogger(WeatherService.class);

    private final WebClient webClient;

    @Value("${openweather.api.key}")
    private String apiKey;

    public WeatherService(WebClient.Builder webClientBuilder) {
        this.webClient = webClientBuilder
                .baseUrl("https://api.openweathermap.org")
                .build();
    }

    /**
     * Fetch current weather data from OpenWeatherMap API.
     */
    @SuppressWarnings("unchecked")
    public EnvironmentData getCurrentWeather(double lat, double lon) {
        try {
            Map<String, Object> response = webClient.get()
                    .uri(uriBuilder -> uriBuilder
                            .path("/data/2.5/weather")
                            .queryParam("lat", lat)
                            .queryParam("lon", lon)
                            .queryParam("appid", apiKey)
                            .queryParam("units", "metric")
                            .build())
                    .retrieve()
                    .bodyToMono(Map.class)
                    .block();

            if (response == null) {
                log.warn("Empty response from OpenWeatherMap for ({}, {})", lat, lon);
                return getDefaultEnvironmentData(lat, lon);
            }

            Map<String, Object> main = (Map<String, Object>) response.get("main");
            double temperature = main != null ? toDouble(main.get("temp")) : 0;
            double humidity = main != null ? toDouble(main.get("humidity")) : 0;

            // Extract rainfall (last 1h, if present)
            double rainfall = 0;
            Map<String, Object> rain = (Map<String, Object>) response.get("rain");
            if (rain != null && rain.get("1h") != null) {
                rainfall = toDouble(rain.get("1h"));
            }

            // City name
            String city = response.get("name") != null ? response.get("name").toString() : "";

            return EnvironmentData.builder()
                    .temperature(temperature)
                    .humidity(humidity)
                    .rainfall(rainfall)
                    .aqi(0) // AQI requires a separate API call
                    .uvIndex(0) // UV index requires a separate API call
                    .city(city)
                    .timestamp(Instant.now())
                    .build();

        } catch (Exception e) {
            log.error("Failed to fetch weather data for ({}, {}): {}", lat, lon, e.getMessage(), e);
            return getDefaultEnvironmentData(lat, lon);
        }
    }

    /**
     * Compute a weather risk score (0-1) based on environmental conditions.
     * Higher scores indicate worse conditions for outdoor gatherings.
     */
    public double getWeatherRiskScore(double lat, double lon) {
        EnvironmentData data = getCurrentWeather(lat, lon);
        double score = 0;

        // Temperature risk: extreme heat (>40) or cold (<5)
        if (data.getTemperature() > 40) {
            score += 0.3;
        } else if (data.getTemperature() > 35) {
            score += 0.15;
        } else if (data.getTemperature() < 5) {
            score += 0.2;
        }

        // Humidity risk: high humidity (>80%)
        if (data.getHumidity() > 80) {
            score += 0.15;
        }

        // Rainfall risk
        if (data.getRainfall() > 5) {
            score += 0.3;
        } else if (data.getRainfall() > 1) {
            score += 0.15;
        }

        // AQI risk
        if (data.getAqi() > 200) {
            score += 0.3;
        } else if (data.getAqi() > 100) {
            score += 0.15;
        }

        // UV index risk
        if (data.getUvIndex() > 8) {
            score += 0.2;
        } else if (data.getUvIndex() > 5) {
            score += 0.1;
        }

        return Math.min(score, 1.0);
    }

    private EnvironmentData getDefaultEnvironmentData(double lat, double lon) {
        return EnvironmentData.builder()
                .temperature(0)
                .humidity(0)
                .rainfall(0)
                .aqi(0)
                .uvIndex(0)
                .city("")
                .timestamp(Instant.now())
                .build();
    }

    private double toDouble(Object value) {
        if (value instanceof Number) {
            return ((Number) value).doubleValue();
        }
        return 0;
    }
}
