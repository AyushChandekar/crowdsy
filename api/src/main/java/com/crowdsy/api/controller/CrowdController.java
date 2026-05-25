package com.crowdsy.api.controller;

import com.crowdsy.api.dto.PredictionResponseDTO;
import com.crowdsy.api.model.CrowdTile;
import com.crowdsy.api.service.LocationService;
import com.crowdsy.api.service.MLService;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.multipart.MultipartFile;

import java.io.IOException;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutionException;

@RestController
@RequestMapping("/api/crowd")
public class CrowdController {

    private static final Logger log = LoggerFactory.getLogger(CrowdController.class);

    private final LocationService locationService;
    private final MLService mlService;

    public CrowdController(LocationService locationService, MLService mlService) {
        this.locationService = locationService;
        this.mlService = mlService;
    }

    /**
     * GET /api/crowd/heatmap?min_lat=&min_lon=&max_lat=&max_lon=
     * Get crowd density tiles for heatmap rendering.
     */
    @GetMapping("/heatmap")
    public ResponseEntity<List<CrowdTile>> getHeatmap(
            @RequestParam("min_lat") double minLat,
            @RequestParam("min_lon") double minLon,
            @RequestParam("max_lat") double maxLat,
            @RequestParam("max_lon") double maxLon) {
        try {
            List<CrowdTile> tiles = locationService.getTilesInBounds(minLat, minLon, maxLat, maxLon);
            return ResponseEntity.ok(tiles);
        } catch (ExecutionException | InterruptedException e) {
            log.error("Error fetching heatmap tiles: {}", e.getMessage(), e);
            Thread.currentThread().interrupt();
            return ResponseEntity.internalServerError().build();
        }
    }

    /**
     * GET /api/crowd/predict/{tileId}
     * Get crowd density prediction for a specific tile from the ML service.
     * Fetches density history from Firestore and forwards to the Python ML service.
     */
    @GetMapping("/predict/{tileId}")
    public ResponseEntity<PredictionResponseDTO> predictDensity(@PathVariable String tileId) {
        try {
            List<Double> densityHistory = locationService.getDensityHistory(tileId, 24);
            PredictionResponseDTO prediction = mlService.predictDensity(tileId, densityHistory);
            return ResponseEntity.ok(prediction);
        } catch (ExecutionException | InterruptedException e) {
            log.error("Error fetching density history for tile {}: {}", tileId, e.getMessage(), e);
            Thread.currentThread().interrupt();
            PredictionResponseDTO prediction = mlService.predictDensity(tileId, List.of());
            return ResponseEntity.ok(prediction);
        }
    }

    /**
     * POST /api/crowd/estimate
     * Forward an image to the Python ML service for OpenCV-based crowd estimation.
     */
    @PostMapping(value = "/estimate", consumes = MediaType.MULTIPART_FORM_DATA_VALUE)
    public ResponseEntity<Map<String, Object>> estimateCrowd(@RequestParam("file") MultipartFile file) {
        if (file.isEmpty()) {
            return ResponseEntity.badRequest().body(Map.of("error", "Image file is required"));
        }

        try {
            byte[] imageBytes = file.getBytes();
            Map<String, Object> result = mlService.estimateCrowd(imageBytes);
            return ResponseEntity.ok(result);
        } catch (IOException e) {
            log.error("Error reading uploaded image: {}", e.getMessage(), e);
            return ResponseEntity.internalServerError()
                    .body(Map.of("error", "Failed to process image"));
        }
    }
}
