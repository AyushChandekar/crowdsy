package com.crowdsy.api.controller;

import com.crowdsy.api.dto.SOSCreateDTO;
import com.crowdsy.api.dto.SOSStatusUpdateDTO;
import com.crowdsy.api.model.SOSRequest;
import com.crowdsy.api.service.SOSService;
import jakarta.validation.Valid;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.util.List;
import java.util.concurrent.ExecutionException;

@RestController
@RequestMapping("/api/sos")
public class SOSController {

    private static final Logger log = LoggerFactory.getLogger(SOSController.class);

    private final SOSService sosService;

    public SOSController(SOSService sosService) {
        this.sosService = sosService;
    }

    /**
     * POST /api/sos/create
     * Create a new SOS request, trigger Twilio alerts and FCM notifications.
     */
    @PostMapping("/create")
    public ResponseEntity<SOSRequest> createSOS(@Valid @RequestBody SOSCreateDTO dto) {
        try {
            SOSRequest sos = sosService.createSOS(dto);
            return ResponseEntity.ok(sos);
        } catch (ExecutionException | InterruptedException e) {
            log.error("Error creating SOS: {}", e.getMessage(), e);
            Thread.currentThread().interrupt();
            return ResponseEntity.internalServerError().build();
        }
    }

    /**
     * GET /api/sos/list?city=&status=
     * Get SOS requests filtered by city and status (PSU/admin only).
     */
    @GetMapping("/list")
    public ResponseEntity<List<SOSRequest>> listSOS(
            @RequestParam(required = false) String city,
            @RequestParam(required = false) String status) {
        try {
            List<SOSRequest> requests = sosService.getSOSRequests(city, status);
            return ResponseEntity.ok(requests);
        } catch (ExecutionException | InterruptedException e) {
            log.error("Error listing SOS requests: {}", e.getMessage(), e);
            Thread.currentThread().interrupt();
            return ResponseEntity.internalServerError().build();
        }
    }

    /**
     * PATCH /api/sos/{sosId}/status
     * Update SOS request status (PSU only).
     */
    @PatchMapping("/{sosId}/status")
    public ResponseEntity<SOSRequest> updateStatus(
            @PathVariable String sosId,
            @Valid @RequestBody SOSStatusUpdateDTO dto) {
        try {
            SOSRequest updated = sosService.updateStatus(sosId, dto.getStatus());
            return ResponseEntity.ok(updated);
        } catch (IllegalArgumentException e) {
            return ResponseEntity.notFound().build();
        } catch (ExecutionException | InterruptedException e) {
            log.error("Error updating SOS status: {}", e.getMessage(), e);
            Thread.currentThread().interrupt();
            return ResponseEntity.internalServerError().build();
        }
    }
}
