package com.crowdsy.api.controller;

import com.crowdsy.api.dto.RouteRequestDTO;
import com.crowdsy.api.dto.RouteResponseDTO;
import com.crowdsy.api.service.MLService;
import jakarta.validation.Valid;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/api/routes")
public class RouteController {

    private static final Logger log = LoggerFactory.getLogger(RouteController.class);

    private final MLService mlService;

    public RouteController(MLService mlService) {
        this.mlService = mlService;
    }

    /**
     * GET /api/routes/safe?originLat=&originLon=&destLat=&destLon=&preference=
     * Compute a safe/optimal route via the Python ML service.
     */
    @GetMapping("/safe")
    public ResponseEntity<RouteResponseDTO> getSafeRoute(
            @RequestParam double originLat,
            @RequestParam double originLon,
            @RequestParam double destLat,
            @RequestParam double destLon,
            @RequestParam(defaultValue = "safest") String preference) {

        RouteRequestDTO request = RouteRequestDTO.builder()
                .originLat(originLat)
                .originLon(originLon)
                .destLat(destLat)
                .destLon(destLon)
                .preference(preference)
                .build();

        RouteResponseDTO response = mlService.computeRoute(request);
        return ResponseEntity.ok(response);
    }
}
