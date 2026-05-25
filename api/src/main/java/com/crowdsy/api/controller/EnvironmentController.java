package com.crowdsy.api.controller;

import com.crowdsy.api.model.EnvironmentData;
import com.crowdsy.api.service.WeatherService;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.util.Map;

@RestController
@RequestMapping("/api/environment")
public class EnvironmentController {

    private static final Logger log = LoggerFactory.getLogger(EnvironmentController.class);

    private final WeatherService weatherService;

    public EnvironmentController(WeatherService weatherService) {
        this.weatherService = weatherService;
    }

    /**
     * GET /api/environment/status?lat=&lon=
     * Get current weather and environment data for a location.
     */
    @GetMapping("/status")
    public ResponseEntity<Map<String, Object>> getEnvironmentStatus(
            @RequestParam double lat,
            @RequestParam double lon) {

        EnvironmentData weather = weatherService.getCurrentWeather(lat, lon);
        double riskScore = weatherService.getWeatherRiskScore(lat, lon);

        Map<String, Object> response = Map.of(
                "weather", weather,
                "riskScore", riskScore,
                "riskLevel", riskScore < 0.3 ? "LOW" : riskScore < 0.6 ? "MEDIUM" : "HIGH"
        );

        return ResponseEntity.ok(response);
    }
}
