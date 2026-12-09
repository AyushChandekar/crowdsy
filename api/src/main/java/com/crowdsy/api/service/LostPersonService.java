package com.crowdsy.api.service;

import com.crowdsy.api.dto.LostPersonCreateDTO;
import com.crowdsy.api.model.LostPersonReport;
import com.google.api.core.ApiFuture;
import com.google.cloud.firestore.*;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

import java.time.Instant;
import java.util.*;
import java.util.concurrent.ExecutionException;

@Service
public class LostPersonService {

    private static final Logger log = LoggerFactory.getLogger(LostPersonService.class);
    private static final String COLLECTION = "lost_person_reports";

    private final Firestore firestore;
    private final NotificationService notificationService;

    public LostPersonService(Firestore firestore, NotificationService notificationService) {
        this.firestore = firestore;
        this.notificationService = notificationService;
    }

    /**
     * Create a new lost person report with PENDING status.
     */
    public LostPersonReport createReport(LostPersonCreateDTO dto)
            throws ExecutionException, InterruptedException {

        String reportId = UUID.randomUUID().toString();
        Instant now = Instant.now();

        Map<String, Object> data = new HashMap<>();
        data.put("reportId", reportId);
        data.put("reporterUserId", dto.getReporterUserId());
        data.put("name", dto.getName());
        data.put("description", dto.getDescription());
        data.put("imageUrl", dto.getImageUrl());
        data.put("lat", dto.getLat());
        data.put("lon", dto.getLon());
        data.put("city", dto.getCity());
        data.put("status", "PENDING");
        data.put("createdAt", now.toString());

        firestore.collection(COLLECTION).document(reportId).set(data).get();

        log.info("Lost person report created: id={}, name={}, city={}", reportId, dto.getName(), dto.getCity());

        return LostPersonReport.builder()
                .reportId(reportId)
                .reporterUserId(dto.getReporterUserId())
                .name(dto.getName())
                .description(dto.getDescription())
                .imageUrl(dto.getImageUrl())
                .lat(dto.getLat())
                .lon(dto.getLon())
                .city(dto.getCity())
                .status("PENDING")
                .createdAt(now)
                .build();
    }

    /**
     * Get all approved lost person reports for a city.
     */
    public List<LostPersonReport> getApprovedReports(String city)
            throws ExecutionException, InterruptedException {

        Query query = firestore.collection(COLLECTION)
                .whereEqualTo("status", "APPROVED");

        if (city != null && !city.isBlank()) {
            query = query.whereEqualTo("city", city);
        }

        ApiFuture<QuerySnapshot> future = query.get();
        List<LostPersonReport> reports = new ArrayList<>();

        for (DocumentSnapshot doc : future.get().getDocuments()) {
            reports.add(documentToReport(doc));
        }

        return reports;
    }

    /**
     * Get a single lost person report by ID.
     */
    public LostPersonReport getReport(String reportId)
            throws ExecutionException, InterruptedException {

        DocumentSnapshot doc = firestore.collection(COLLECTION)
                .document(reportId)
                .get()
                .get();

        if (!doc.exists()) {
            throw new IllegalArgumentException("Report not found: " + reportId);
        }

        return documentToReport(doc);
    }

    /**
     * Get all pending reports (for admin review).
     */
    public List<LostPersonReport> getPendingReports()
            throws ExecutionException, InterruptedException {

        ApiFuture<QuerySnapshot> future = firestore.collection(COLLECTION)
                .whereEqualTo("status", "PENDING")
                .get();

        List<LostPersonReport> reports = new ArrayList<>();
        for (DocumentSnapshot doc : future.get().getDocuments()) {
            reports.add(documentToReport(doc));
        }

        return reports;
    }

    /**
     * Approve a lost person report and send notifications.
     */
    public LostPersonReport approveReport(String reportId)
            throws ExecutionException, InterruptedException {

        DocumentReference docRef = firestore.collection(COLLECTION).document(reportId);
        DocumentSnapshot doc = docRef.get().get();

        if (!doc.exists()) {
            throw new IllegalArgumentException("Report not found: " + reportId);
        }

        Instant now = Instant.now();
        Map<String, Object> updates = new HashMap<>();
        updates.put("status", "APPROVED");
        updates.put("approvedAt", now.toString());
        docRef.update(updates).get();

        // Send notification to city
        String city = doc.getString("city");
        String personName = doc.getString("name");
        String description = doc.getString("description");

        if (city != null && personName != null) {
            notificationService.sendLostPersonAlert(personName, description != null ? description : "", city);
        }

        // Notify the reporter
        String reporterUserId = doc.getString("reporterUserId");
        if (reporterUserId != null) {
            notificationService.sendToUser(reporterUserId,
                    "Report Approved",
                    "Your lost person report for " + personName + " has been approved and broadcast.");
        }

        log.info("Lost person report approved: id={}, name={}", reportId, personName);

        DocumentSnapshot updated = docRef.get().get();
        return documentToReport(updated);
    }

    /**
     * Reject a lost person report.
     */
    public LostPersonReport rejectReport(String reportId)
            throws ExecutionException, InterruptedException {

        DocumentReference docRef = firestore.collection(COLLECTION).document(reportId);
        DocumentSnapshot doc = docRef.get().get();

        if (!doc.exists()) {
            throw new IllegalArgumentException("Report not found: " + reportId);
        }

        docRef.update("status", "REJECTED").get();

        // Notify the reporter
        String reporterUserId = doc.getString("reporterUserId");
        String personName = doc.getString("name");
        if (reporterUserId != null) {
            notificationService.sendToUser(reporterUserId,
                    "Report Rejected",
                    "Your lost person report for " + (personName != null ? personName : "unknown") +
                            " was not approved. Please contact support for details.");
        }

        log.info("Lost person report rejected: id={}", reportId);

        DocumentSnapshot updated = docRef.get().get();
        return documentToReport(updated);
    }

    private LostPersonReport documentToReport(DocumentSnapshot doc) {
        return LostPersonReport.builder()
                .reportId(doc.getString("reportId"))
                .reporterUserId(doc.getString("reporterUserId"))
                .name(doc.getString("name"))
                .description(doc.getString("description"))
                .imageUrl(doc.getString("imageUrl"))
                .lat(doc.getDouble("lat") != null ? doc.getDouble("lat") : 0)
                .lon(doc.getDouble("lon") != null ? doc.getDouble("lon") : 0)
                .city(doc.getString("city"))
                .status(doc.getString("status"))
                .approvedAt(doc.getString("approvedAt") != null ? Instant.parse(doc.getString("approvedAt")) : null)
                .createdAt(doc.getString("createdAt") != null ? Instant.parse(doc.getString("createdAt")) : null)
                .build();
    }
}
