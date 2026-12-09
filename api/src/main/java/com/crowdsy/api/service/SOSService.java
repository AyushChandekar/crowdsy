package com.crowdsy.api.service;

import com.crowdsy.api.dto.SOSCreateDTO;
import com.crowdsy.api.model.SOSRequest;
import com.google.api.core.ApiFuture;
import com.google.cloud.firestore.*;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

import java.time.Instant;
import java.util.*;
import java.util.concurrent.ExecutionException;

@Service
public class SOSService {

    private static final Logger log = LoggerFactory.getLogger(SOSService.class);
    private static final String COLLECTION_SOS = "sos_requests";
    private static final String COLLECTION_USERS = "users";

    private final Firestore firestore;
    private final TwilioService twilioService;
    private final NotificationService notificationService;

    public SOSService(Firestore firestore, TwilioService twilioService,
                      NotificationService notificationService) {
        this.firestore = firestore;
        this.twilioService = twilioService;
        this.notificationService = notificationService;
    }

    /**
     * Create a new SOS request, send Twilio alerts to emergency contacts,
     * and send FCM notification to PSU.
     */
    public SOSRequest createSOS(SOSCreateDTO dto) throws ExecutionException, InterruptedException {
        String sosId = UUID.randomUUID().toString();
        Instant now = Instant.now();

        // Fetch user info for emergency contacts
        DocumentSnapshot userDoc = firestore.collection(COLLECTION_USERS)
                .document(dto.getUserId())
                .get()
                .get();

        String userName = "Unknown User";
        List<String> emergencyContacts = new ArrayList<>();

        if (userDoc.exists()) {
            userName = userDoc.getString("name") != null ? userDoc.getString("name") : userName;
            @SuppressWarnings("unchecked")
            List<String> contacts = (List<String>) userDoc.get("emergencyContacts");
            if (contacts != null) {
                emergencyContacts = contacts;
            }
        }

        // Send Twilio SMS/WhatsApp alerts
        String smsStatus = "PENDING";
        String whatsappStatus = "PENDING";

        if (!emergencyContacts.isEmpty()) {
            twilioService.sendSOSAlerts(
                    dto.getEmergencyType(), dto.getLat(), dto.getLon(),
                    userName, emergencyContacts
            );
            smsStatus = "SENT";
            whatsappStatus = "SENT";
        } else {
            smsStatus = "NO_CONTACTS";
            whatsappStatus = "NO_CONTACTS";
        }

        // Save SOS request to Firestore
        Map<String, Object> sosData = new HashMap<>();
        sosData.put("sosId", sosId);
        sosData.put("userId", dto.getUserId());
        sosData.put("emergencyType", dto.getEmergencyType());
        sosData.put("lat", dto.getLat());
        sosData.put("lon", dto.getLon());
        sosData.put("city", dto.getCity());
        sosData.put("status", "ACTIVE");
        sosData.put("smsStatus", smsStatus);
        sosData.put("whatsappStatus", whatsappStatus);
        sosData.put("createdAt", now.toString());

        firestore.collection(COLLECTION_SOS).document(sosId).set(sosData).get();

        // Send FCM notification to PSU
        notificationService.sendSOSNotification(
                dto.getEmergencyType(), dto.getLat(), dto.getLon(), dto.getCity()
        );

        log.info("SOS created: id={}, type={}, city={}", sosId, dto.getEmergencyType(), dto.getCity());

        return SOSRequest.builder()
                .sosId(sosId)
                .userId(dto.getUserId())
                .emergencyType(dto.getEmergencyType())
                .lat(dto.getLat())
                .lon(dto.getLon())
                .city(dto.getCity())
                .status("ACTIVE")
                .smsStatus(smsStatus)
                .whatsappStatus(whatsappStatus)
                .createdAt(now)
                .build();
    }

    /**
     * Get SOS requests filtered by city and/or status.
     */
    public List<SOSRequest> getSOSRequests(String city, String status)
            throws ExecutionException, InterruptedException {

        CollectionReference collection = firestore.collection(COLLECTION_SOS);
        Query query = collection.orderBy("createdAt", Query.Direction.DESCENDING);

        if (city != null && !city.isBlank()) {
            query = query.whereEqualTo("city", city);
        }
        if (status != null && !status.isBlank()) {
            query = query.whereEqualTo("status", status);
        }

        ApiFuture<QuerySnapshot> future = query.get();
        List<SOSRequest> results = new ArrayList<>();

        for (DocumentSnapshot doc : future.get().getDocuments()) {
            results.add(documentToSOS(doc));
        }

        return results;
    }

    /**
     * Update the status of an SOS request.
     */
    public SOSRequest updateStatus(String sosId, String status)
            throws ExecutionException, InterruptedException {

        DocumentReference docRef = firestore.collection(COLLECTION_SOS).document(sosId);
        DocumentSnapshot doc = docRef.get().get();

        if (!doc.exists()) {
            throw new IllegalArgumentException("SOS request not found: " + sosId);
        }

        docRef.update("status", status).get();
        log.info("SOS {} status updated to {}", sosId, status);

        DocumentSnapshot updated = docRef.get().get();
        return documentToSOS(updated);
    }

    /**
     * Get SOS statistics for a city (admin use).
     */
    public Map<String, Object> getSOSStats(String city) throws ExecutionException, InterruptedException {
        CollectionReference collection = firestore.collection(COLLECTION_SOS);
        Query query = collection;

        if (city != null && !city.isBlank()) {
            query = query.whereEqualTo("city", city);
        }

        List<QueryDocumentSnapshot> docs = query.get().get().getDocuments();

        long total = docs.size();
        long active = docs.stream().filter(d -> "ACTIVE".equals(d.getString("status"))).count();
        long resolved = docs.stream().filter(d -> "RESOLVED".equals(d.getString("status"))).count();
        long cancelled = docs.stream().filter(d -> "CANCELLED".equals(d.getString("status"))).count();

        Map<String, Long> byType = new HashMap<>();
        for (DocumentSnapshot doc : docs) {
            String type = doc.getString("emergencyType");
            if (type != null) {
                byType.merge(type, 1L, Long::sum);
            }
        }

        Map<String, Object> stats = new HashMap<>();
        stats.put("total", total);
        stats.put("active", active);
        stats.put("resolved", resolved);
        stats.put("cancelled", cancelled);
        stats.put("byType", byType);
        stats.put("city", city);

        return stats;
    }

    private SOSRequest documentToSOS(DocumentSnapshot doc) {
        return SOSRequest.builder()
                .sosId(doc.getString("sosId"))
                .userId(doc.getString("userId"))
                .emergencyType(doc.getString("emergencyType"))
                .lat(doc.getDouble("lat") != null ? doc.getDouble("lat") : 0)
                .lon(doc.getDouble("lon") != null ? doc.getDouble("lon") : 0)
                .city(doc.getString("city"))
                .status(doc.getString("status"))
                .smsStatus(doc.getString("smsStatus"))
                .whatsappStatus(doc.getString("whatsappStatus"))
                .createdAt(doc.getString("createdAt") != null ? Instant.parse(doc.getString("createdAt")) : null)
                .build();
    }
}
