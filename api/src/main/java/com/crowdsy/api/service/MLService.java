package com.crowdsy.api.service;

import com.crowdsy.api.dto.*;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.core.io.ByteArrayResource;
import org.springframework.http.MediaType;
import org.springframework.http.client.MultipartBodyBuilder;
import org.springframework.stereotype.Service;
import org.springframework.web.reactive.function.BodyInserters;
import org.springframework.web.reactive.function.client.WebClient;
import org.springframework.web.reactive.function.client.WebClientResponseException;

import java.time.Instant;
import java.util.List;
import java.util.Map;

@Service
public class MLService {

    private static final Logger log = LoggerFactory.getLogger(MLService.class);

    private final WebClient webClient;

    public MLService(@Value("${ml.service.url}") String mlServiceUrl, WebClient.Builder webClientBuilder) {
        this.webClient = webClientBuilder
                .baseUrl(mlServiceUrl)
                .build();
    }

    /**
     * Get crowd density prediction for a tile from the Python ML service.
     *
     * @param tileId         the tile identifier
     * @param densityHistory list of recent density readings for the tile
     */
    @SuppressWarnings("unchecked")
    public PredictionResponseDTO predictDensity(String tileId, List<Double> densityHistory) {
        try {
            Map<String, Object> response = webClient.post()
                    .uri("/ml/predict")
                    .contentType(MediaType.APPLICATION_JSON)
                    .bodyValue(Map.of("tile_id", tileId, "density_history", densityHistory != null ? densityHistory : List.of()))
                    .retrieve()
                    .bodyToMono(Map.class)
                    .block();

            if (response == null) {
                log.warn("Empty prediction response for tile {}", tileId);
                return getDefaultPrediction(tileId);
            }

            return PredictionResponseDTO.builder()
                    .tileId(tileId)
                    .currentDensity(toDouble(response.get("current_density")))
                    .predictedDensity(toDouble(response.get("predicted_density")))
                    .predictionTime(Instant.now())
                    .modelUsed(response.get("model_used") != null ? response.get("model_used").toString() : "unknown")
                    .build();

        } catch (WebClientResponseException e) {
            log.error("ML service prediction failed for tile {}: {} {}", tileId, e.getStatusCode(), e.getMessage());
            return getDefaultPrediction(tileId);
        } catch (Exception e) {
            log.error("ML service prediction error for tile {}: {}", tileId, e.getMessage(), e);
            return getDefaultPrediction(tileId);
        }
    }

    /**
     * Send an image to the Python ML service for OpenCV-based crowd estimation.
     */
    @SuppressWarnings("unchecked")
    public Map<String, Object> estimateCrowd(byte[] imageBytes) {
        try {
            MultipartBodyBuilder bodyBuilder = new MultipartBodyBuilder();
            bodyBuilder.part("file", new ByteArrayResource(imageBytes) {
                @Override
                public String getFilename() {
                    return "crowd_image.jpg";
                }
            }).contentType(MediaType.IMAGE_JPEG);

            Map<String, Object> response = webClient.post()
                    .uri("/ml/estimate")
                    .contentType(MediaType.MULTIPART_FORM_DATA)
                    .body(BodyInserters.fromMultipartData(bodyBuilder.build()))
                    .retrieve()
                    .bodyToMono(Map.class)
                    .block();

            if (response == null) {
                return Map.of("error", "Empty response from ML service", "count", 0);
            }

            return response;
        } catch (WebClientResponseException e) {
            log.error("ML service estimation failed: {} {}", e.getStatusCode(), e.getMessage());
            return Map.of("error", "ML service error: " + e.getStatusCode(), "count", 0);
        } catch (Exception e) {
            log.error("ML service estimation error: {}", e.getMessage(), e);
            return Map.of("error", "ML service unavailable", "count", 0);
        }
    }

    /**
     * Call Python ML service to analyze movement and detect crowd surges.
     */
    public MovementAnalysisResponseDTO analyzeMovement(MovementAnalysisRequestDTO request) {
        try {
            return webClient.post()
                    .uri("/ml/analyze-movement")
                    .contentType(MediaType.APPLICATION_JSON)
                    .bodyValue(request)
                    .retrieve()
                    .bodyToMono(MovementAnalysisResponseDTO.class)
                    .block();
        } catch (Exception e) {
            log.error("Error calling movement analysis: {}", e.getMessage());
            return MovementAnalysisResponseDTO.builder()
                    .isAlert(false)
                    .message("ML service error")
                    .build();
        }
    }

    /**
     * Compute a safe/optimal route via the Python ML service.
     */
    @SuppressWarnings("unchecked")
    public RouteResponseDTO computeRoute(RouteRequestDTO request) {
        try {
            Map<String, Object> requestBody = Map.of(
                    "origin_lat", request.getOriginLat(),
                    "origin_lon", request.getOriginLon(),
                    "dest_lat", request.getDestLat(),
                    "dest_lon", request.getDestLon(),
                    "preference", request.getPreference()
            );

            Map<String, Object> response = webClient.post()
                    .uri("/ml/route")
                    .contentType(MediaType.APPLICATION_JSON)
                    .bodyValue(requestBody)
                    .retrieve()
                    .bodyToMono(Map.class)
                    .block();

            if (response == null) {
                log.warn("Empty route response from ML service");
                return getDefaultRoute(request);
            }

            List<Map<String, Double>> route = (List<Map<String, Double>>) response.get("route");
            double totalDistance = toDouble(response.get("total_distance"));
            double totalCost = toDouble(response.get("total_cost"));
            String preference = response.get("preference") != null
                    ? response.get("preference").toString()
                    : request.getPreference();

            return RouteResponseDTO.builder()
                    .route(route != null ? route : List.of())
                    .totalDistance(totalDistance)
                    .totalCost(totalCost)
                    .preference(preference)
                    .build();

        } catch (WebClientResponseException e) {
            log.error("ML service route computation failed: {} {}", e.getStatusCode(), e.getMessage());
            return getDefaultRoute(request);
        } catch (Exception e) {
            log.error("ML service route computation error: {}", e.getMessage(), e);
            return getDefaultRoute(request);
        }
    }

    private PredictionResponseDTO getDefaultPrediction(String tileId) {
        return PredictionResponseDTO.builder()
                .tileId(tileId)
                .currentDensity(0)
                .predictedDensity(0)
                .predictionTime(Instant.now())
                .modelUsed("unavailable")
                .build();
    }

    private RouteResponseDTO getDefaultRoute(RouteRequestDTO request) {
        return RouteResponseDTO.builder()
                .route(List.of(
                        Map.of("lat", request.getOriginLat(), "lon", request.getOriginLon()),
                        Map.of("lat", request.getDestLat(), "lon", request.getDestLon())
                ))
                .totalDistance(0)
                .totalCost(0)
                .preference(request.getPreference())
                .build();
    }

    private double toDouble(Object value) {
        if (value instanceof Number) {
            return ((Number) value).doubleValue();
        }
        return 0;
    }
}
