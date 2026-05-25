package com.crowdsy.api.controller;

import com.crowdsy.api.dto.AlertBroadcastDTO;
import com.crowdsy.api.model.AlertBroadcast;
import com.crowdsy.api.model.LostPersonReport;
import com.crowdsy.api.security.FirebaseAuthFilter.FirebasePrincipal;
import com.crowdsy.api.service.LostPersonService;
import com.crowdsy.api.service.NotificationService;
import com.crowdsy.api.service.SOSService;
import com.google.cloud.firestore.Firestore;
import jakarta.validation.Valid;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.Authentication;
import org.springframework.web.bind.annotation.*;

import java.time.Instant;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ExecutionException;

@RestController
@RequestMapping("/api/admin")
public class AdminController {

    private static final Logger log = LoggerFactory.getLogger(AdminController.class);
    private static final String COLLECTION_ALERTS = "alert_broadcasts";

    private final LostPersonService lostPersonService;
    private final NotificationService notificationService;
    private final SOSService sosService;
    private final Firestore firestore;

    public AdminController(LostPersonService lostPersonService,
                           NotificationService notificationService,
                           SOSService sosService,
                           Firestore firestore) {
        this.lostPersonService = lostPersonService;
        this.notificationService = notificationService;
        this.sosService = sosService;
        this.firestore = firestore;
    }

    /**
     * GET /api/admin/lost-person/pending
     * Get all pending lost person reports for admin review.
     */
    @GetMapping("/lost-person/pending")
    public ResponseEntity<?> getPendingReports(Authentication authentication) {
        if (!isAdmin(authentication)) {
            return ResponseEntity.status(HttpStatus.FORBIDDEN)
                    .body(Map.of("error", "Admin access required"));
        }

        try {
            List<LostPersonReport> reports = lostPersonService.getPendingReports();
            return ResponseEntity.ok(reports);
        } catch (ExecutionException | InterruptedException e) {
            log.error("Error fetching pending reports: {}", e.getMessage(), e);
            Thread.currentThread().interrupt();
            return ResponseEntity.internalServerError().build();
        }
    }

    /**
     * POST /api/admin/lost-person/approve?reportId=
     * Approve a lost person report and send notifications.
     */
    @PostMapping("/lost-person/approve")
    public ResponseEntity<?> approveReport(
            @RequestParam String reportId,
            Authentication authentication) {
        if (!isAdmin(authentication)) {
            return ResponseEntity.status(HttpStatus.FORBIDDEN)
                    .body(Map.of("error", "Admin access required"));
        }

        try {
            LostPersonReport report = lostPersonService.approveReport(reportId);
            return ResponseEntity.ok(report);
        } catch (IllegalArgumentException e) {
            return ResponseEntity.notFound().build();
        } catch (ExecutionException | InterruptedException e) {
            log.error("Error approving report: {}", e.getMessage(), e);
            Thread.currentThread().interrupt();
            return ResponseEntity.internalServerError().build();
        }
    }

    /**
     * POST /api/admin/lost-person/reject?reportId=
     * Reject a lost person report.
     */
    @PostMapping("/lost-person/reject")
    public ResponseEntity<?> rejectReport(
            @RequestParam String reportId,
            Authentication authentication) {
        if (!isAdmin(authentication)) {
            return ResponseEntity.status(HttpStatus.FORBIDDEN)
                    .body(Map.of("error", "Admin access required"));
        }

        try {
            LostPersonReport report = lostPersonService.rejectReport(reportId);
            return ResponseEntity.ok(report);
        } catch (IllegalArgumentException e) {
            return ResponseEntity.notFound().build();
        } catch (ExecutionException | InterruptedException e) {
            log.error("Error rejecting report: {}", e.getMessage(), e);
            Thread.currentThread().interrupt();
            return ResponseEntity.internalServerError().build();
        }
    }

    /**
     * POST /api/admin/alerts/broadcast
     * Broadcast an alert to all users in a city.
     */
    @PostMapping("/alerts/broadcast")
    public ResponseEntity<?> broadcastAlert(
            @Valid @RequestBody AlertBroadcastDTO dto,
            Authentication authentication) {
        if (!isAdmin(authentication)) {
            return ResponseEntity.status(HttpStatus.FORBIDDEN)
                    .body(Map.of("error", "Admin access required"));
        }

        try {
            FirebasePrincipal principal = (FirebasePrincipal) authentication.getPrincipal();
            String alertId = UUID.randomUUID().toString();
            Instant now = Instant.now();

            // Save alert to Firestore
            Map<String, Object> alertData = new HashMap<>();
            alertData.put("alertId", alertId);
            alertData.put("title", dto.getTitle());
            alertData.put("message", dto.getMessage());
            alertData.put("targetCity", dto.getTargetCity());
            alertData.put("targetZone", dto.getTargetZone());
            alertData.put("createdAt", now.toString());
            alertData.put("createdBy", principal.uid());

            firestore.collection(COLLECTION_ALERTS).document(alertId).set(alertData).get();

            // Send FCM notification to city
            notificationService.sendToCity(dto.getTargetCity(), dto.getTitle(), dto.getMessage());

            AlertBroadcast alert = AlertBroadcast.builder()
                    .alertId(alertId)
                    .title(dto.getTitle())
                    .message(dto.getMessage())
                    .targetCity(dto.getTargetCity())
                    .targetZone(dto.getTargetZone())
                    .createdAt(now)
                    .createdBy(principal.uid())
                    .build();

            log.info("Alert broadcast: id={}, city={}, by={}", alertId, dto.getTargetCity(), principal.uid());
            return ResponseEntity.ok(alert);

        } catch (ExecutionException | InterruptedException e) {
            log.error("Error broadcasting alert: {}", e.getMessage(), e);
            Thread.currentThread().interrupt();
            return ResponseEntity.internalServerError().build();
        }
    }

    /**
     * GET /api/admin/sos/stats?city=
     * Get SOS statistics for a city.
     */
    @GetMapping("/sos/stats")
    public ResponseEntity<?> getSOSStats(
            @RequestParam(required = false) String city,
            Authentication authentication) {
        if (!isAdmin(authentication)) {
            return ResponseEntity.status(HttpStatus.FORBIDDEN)
                    .body(Map.of("error", "Admin access required"));
        }

        try {
            Map<String, Object> stats = sosService.getSOSStats(city);
            return ResponseEntity.ok(stats);
        } catch (ExecutionException | InterruptedException e) {
            log.error("Error fetching SOS stats: {}", e.getMessage(), e);
            Thread.currentThread().interrupt();
            return ResponseEntity.internalServerError().build();
        }
    }

    private boolean isAdmin(Authentication authentication) {
        if (authentication == null || authentication.getPrincipal() == null) {
            return false;
        }
        FirebasePrincipal principal = (FirebasePrincipal) authentication.getPrincipal();
        return "ADMIN".equalsIgnoreCase(principal.role()) || "PSU".equalsIgnoreCase(principal.role());
    }
}
