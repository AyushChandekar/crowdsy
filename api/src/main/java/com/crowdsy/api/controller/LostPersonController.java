package com.crowdsy.api.controller;

import com.crowdsy.api.dto.LostPersonCreateDTO;
import com.crowdsy.api.model.LostPersonReport;
import com.crowdsy.api.service.LostPersonService;
import jakarta.validation.Valid;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.util.List;
import java.util.concurrent.ExecutionException;

@RestController
@RequestMapping("/api/lost-person")
public class LostPersonController {

    private static final Logger log = LoggerFactory.getLogger(LostPersonController.class);

    private final LostPersonService lostPersonService;

    public LostPersonController(LostPersonService lostPersonService) {
        this.lostPersonService = lostPersonService;
    }

    /**
     * POST /api/lost-person/create
     * Submit a new lost person report.
     */
    @PostMapping("/create")
    public ResponseEntity<LostPersonReport> createReport(@Valid @RequestBody LostPersonCreateDTO dto) {
        try {
            LostPersonReport report = lostPersonService.createReport(dto);
            return ResponseEntity.ok(report);
        } catch (ExecutionException | InterruptedException e) {
            log.error("Error creating lost person report: {}", e.getMessage(), e);
            Thread.currentThread().interrupt();
            return ResponseEntity.internalServerError().build();
        }
    }

    /**
     * GET /api/lost-person/list?city=
     * Get approved lost person reports, optionally filtered by city.
     */
    @GetMapping("/list")
    public ResponseEntity<List<LostPersonReport>> listReports(
            @RequestParam(required = false) String city) {
        try {
            List<LostPersonReport> reports = lostPersonService.getApprovedReports(city);
            return ResponseEntity.ok(reports);
        } catch (ExecutionException | InterruptedException e) {
            log.error("Error listing lost person reports: {}", e.getMessage(), e);
            Thread.currentThread().interrupt();
            return ResponseEntity.internalServerError().build();
        }
    }

    /**
     * GET /api/lost-person/{reportId}
     * Get a single lost person report by ID.
     */
    @GetMapping("/{reportId}")
    public ResponseEntity<LostPersonReport> getReport(@PathVariable String reportId) {
        try {
            LostPersonReport report = lostPersonService.getReport(reportId);
            return ResponseEntity.ok(report);
        } catch (IllegalArgumentException e) {
            return ResponseEntity.notFound().build();
        } catch (ExecutionException | InterruptedException e) {
            log.error("Error fetching lost person report: {}", e.getMessage(), e);
            Thread.currentThread().interrupt();
            return ResponseEntity.internalServerError().build();
        }
    }
}
