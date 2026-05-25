package com.crowdsy.api.controller;

import com.crowdsy.api.dto.LocationUpdateDTO;
import com.crowdsy.api.model.CrowdTile;
import com.crowdsy.api.service.LocationService;
import jakarta.validation.Valid;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutionException;

@RestController
@RequestMapping("/api/location")
public class LocationController {

    private static final Logger log = LoggerFactory.getLogger(LocationController.class);

    private final LocationService locationService;

    public LocationController(LocationService locationService) {
        this.locationService = locationService;
    }

    /**
     * POST /api/location/update
     * Receive a location update from a user, recalculate crowd tile density.
     */
    @PostMapping("/update")
    public ResponseEntity<CrowdTile> updateLocation(@Valid @RequestBody LocationUpdateDTO dto) {
        try {
            CrowdTile tile = locationService.updateLocation(dto);
            return ResponseEntity.ok(tile);
        } catch (ExecutionException | InterruptedException e) {
            log.error("Error updating location: {}", e.getMessage(), e);
            Thread.currentThread().interrupt();
            return ResponseEntity.internalServerError().build();
        }
    }

    /**
     * GET /api/location/tiles?min_lat=&min_lon=&max_lat=&max_lon=
     * Query crowd tiles within a bounding box.
     */
    @GetMapping("/tiles")
    public ResponseEntity<List<CrowdTile>> getTiles(
            @RequestParam("min_lat") double minLat,
            @RequestParam("min_lon") double minLon,
            @RequestParam("max_lat") double maxLat,
            @RequestParam("max_lon") double maxLon) {
        try {
            List<CrowdTile> tiles = locationService.getTilesInBounds(minLat, minLon, maxLat, maxLon);
            return ResponseEntity.ok(tiles);
        } catch (ExecutionException | InterruptedException e) {
            log.error("Error fetching tiles: {}", e.getMessage(), e);
            Thread.currentThread().interrupt();
            return ResponseEntity.internalServerError().build();
        }
    }
}
