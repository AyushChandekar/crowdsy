package com.crowdsy.api.service;

import com.crowdsy.api.dto.LocationUpdateDTO;
import com.crowdsy.api.model.CrowdTile;
import com.google.api.core.ApiFuture;
import com.google.cloud.Timestamp;
import com.google.cloud.firestore.*;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

import java.time.Instant;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutionException;

@Service
public class LocationService {

    private static final Logger log = LoggerFactory.getLogger(LocationService.class);
    private static final String COLLECTION_CROWD_TILES = "crowd_tiles";
    private static final String COLLECTION_USER_LOCATIONS = "user_locations";
    private static final int GEOHASH_PRECISION = 6;
    private static final double DEFAULT_LOOKAHEAD_SECONDS = 90.0;
    private static final double MIN_LOOKAHEAD_METERS = 75.0;
    private static final double MAX_LOOKAHEAD_METERS = 500.0;
    private static final long ALERT_COOLDOWN_SECONDS = 300L;
    private static final double EARTH_RADIUS_METERS = 6_371_000.0;

    private final Firestore firestore;
    private final GeohashService geohashService;
    private final NotificationService notificationService;

    @Value("${density.tile.area}")
    private double tileArea;

    public LocationService(Firestore firestore,
                           GeohashService geohashService,
                           NotificationService notificationService) {
        this.firestore = firestore;
        this.geohashService = geohashService;
        this.notificationService = notificationService;
    }

    /**
     * Update user location: compute geohash tile, update user_locations,
     * recalculate crowd_tile density.
     */
    public CrowdTile updateLocation(LocationUpdateDTO dto) throws ExecutionException, InterruptedException {
        String tileId = geohashService.encode(dto.getLat(), dto.getLon(), GEOHASH_PRECISION);
        Instant now = Instant.now();

        DocumentReference userLocationRef = firestore.collection(COLLECTION_USER_LOCATIONS)
                .document(dto.getUserId());
        DocumentSnapshot previousLocation = userLocationRef.get().get();

        // Update user location record
        Map<String, Object> userLocData = new HashMap<>();
        userLocData.put("userId", dto.getUserId());
        userLocData.put("lat", dto.getLat());
        userLocData.put("lon", dto.getLon());
        userLocData.put("city", dto.getCity());
        userLocData.put("tileId", tileId);
        userLocData.put("speed", dto.getSpeed());
        userLocData.put("heading", dto.getHeading());
        userLocData.put("updatedAt", now.toString());

        userLocationRef.set(userLocData, SetOptions.merge()).get();

        // Count users in this tile
        ApiFuture<QuerySnapshot> userCountQuery = firestore.collection(COLLECTION_USER_LOCATIONS)
                .whereEqualTo("tileId", tileId)
                .get();
        int userCount = userCountQuery.get().size();

        // Get existing tile to preserve opencvCount
        DocumentSnapshot tileDoc = firestore.collection(COLLECTION_CROWD_TILES)
                .document(tileId)
                .get()
                .get();

        int opencvCount = 0;
        if (tileDoc.exists() && tileDoc.getLong("opencvCount") != null) {
            opencvCount = tileDoc.getLong("opencvCount").intValue();
        }

        // Calculate density
        double density = geohashService.calculateDensity(userCount, opencvCount, tileArea);
        String densityLevel = geohashService.classifyDensity(density);

        double[] center = geohashService.decode(tileId);

        // Update crowd tile
        Map<String, Object> tileData = new HashMap<>();
        tileData.put("tileId", tileId);
        tileData.put("lat", center[0]);
        tileData.put("lon", center[1]);
        tileData.put("userCount", userCount);
        tileData.put("opencvCount", opencvCount);
        tileData.put("densityLevel", densityLevel);
        tileData.put("densityValue", density);
        tileData.put("updatedAt", now.toString());

        firestore.collection(COLLECTION_CROWD_TILES)
                .document(tileId)
                .set(tileData, SetOptions.merge())
                .get();

        // Record density history for ML predictions
        Map<String, Object> historyEntry = new HashMap<>();
        historyEntry.put("densityValue", density);
        historyEntry.put("userCount", userCount);
        historyEntry.put("timestamp", now.toString());
        firestore.collection(COLLECTION_CROWD_TILES)
                .document(tileId)
                .collection("density_history")
                .add(historyEntry);

        maybeSendCrowdAheadAlert(dto, previousLocation, now);

        log.info("Updated tile {} - users: {}, density: {}, level: {}", tileId, userCount, density, densityLevel);

        return CrowdTile.builder()
                .tileId(tileId)
                .lat(center[0])
                .lon(center[1])
                .userCount(userCount)
                .opencvCount(opencvCount)
                .densityLevel(densityLevel)
                .densityValue(density)
                .updatedAt(now)
                .build();
    }

    private void maybeSendCrowdAheadAlert(LocationUpdateDTO current,
                                          DocumentSnapshot previousLocation,
                                          Instant now) {
        try {
            if (!previousLocation.exists()) {
                return;
            }

            Double previousLat = getDouble(previousLocation, "lat", "latitude");
            Double previousLon = getDouble(previousLocation, "lon", "longitude");
            if (previousLat == null || previousLon == null) {
                return;
            }

            double distanceFromLastPoint = distanceMeters(
                    previousLat, previousLon, current.getLat(), current.getLon());
            if (distanceFromLastPoint < 3.0) {
                return;
            }

            double bearing = resolveBearing(current, previousLat, previousLon);
            double speed = resolveSpeedMetersPerSecond(current, previousLocation, distanceFromLastPoint, now);
            double lookaheadMeters = Math.min(
                    MAX_LOOKAHEAD_METERS,
                    Math.max(MIN_LOOKAHEAD_METERS, speed * DEFAULT_LOOKAHEAD_SECONDS));

            double[] predictedPoint = destinationPoint(
                    current.getLat(), current.getLon(), bearing, lookaheadMeters);
            String predictedTileId = geohashService.encode(
                    predictedPoint[0], predictedPoint[1], GEOHASH_PRECISION);

            DocumentSnapshot predictedTile = firestore.collection(COLLECTION_CROWD_TILES)
                    .document(predictedTileId)
                    .get()
                    .get();
            String densityLevel = "GREEN";
            double densityValue = 0.0;
            if (predictedTile.exists()) {
                densityLevel = normalizeDensityLevel(predictedTile.getString("densityLevel"));
                Double storedDensity = predictedTile.getDouble("densityValue");
                densityValue = storedDensity != null ? storedDensity : 0.0;
            }

            String alertKey = predictedTileId + ":" + densityLevel;
            if (!shouldSendAlert(previousLocation, alertKey, now)) {
                return;
            }

            notificationService.sendCrowdAheadAlert(
                    current.getUserId(),
                    densityLevel,
                    predictedPoint[0],
                    predictedPoint[1],
                    predictedTileId);

            Map<String, Object> alertData = new HashMap<>();
            alertData.put("predictedTileId", predictedTileId);
            alertData.put("predictedLat", predictedPoint[0]);
            alertData.put("predictedLon", predictedPoint[1]);
            alertData.put("predictedDensityLevel", densityLevel);
            alertData.put("predictedDensityValue", densityValue);
            alertData.put("lastCrowdAheadAlertKey", alertKey);
            alertData.put("lastCrowdAheadAlertAt", now.toString());
            firestore.collection(COLLECTION_USER_LOCATIONS)
                    .document(current.getUserId())
                    .set(alertData, SetOptions.merge())
                    .get();
        } catch (Exception e) {
            log.warn("Could not evaluate crowd-ahead alert for user {}: {}", current.getUserId(), e.getMessage());
        }
    }

    private double resolveBearing(LocationUpdateDTO current, double previousLat, double previousLon) {
        Double heading = current.getHeading();
        if (heading != null && heading >= 0.0 && heading <= 360.0) {
            return heading;
        }
        return bearingDegrees(previousLat, previousLon, current.getLat(), current.getLon());
    }

    private double resolveSpeedMetersPerSecond(LocationUpdateDTO current,
                                               DocumentSnapshot previousLocation,
                                               double distanceFromLastPoint,
                                               Instant now) {
        Double speed = current.getSpeed();
        if (speed != null && speed > 0.0) {
            return speed;
        }

        Instant previousUpdatedAt = getInstant(previousLocation, "updatedAt");
        if (previousUpdatedAt != null) {
            long seconds = Math.max(1L, now.getEpochSecond() - previousUpdatedAt.getEpochSecond());
            return Math.max(0.1, distanceFromLastPoint / seconds);
        }

        return 1.4;
    }

    private boolean shouldSendAlert(DocumentSnapshot previousLocation, String alertKey, Instant now) {
        String previousAlertKey = previousLocation.getString("lastCrowdAheadAlertKey");
        Instant previousAlertAt = getInstant(previousLocation, "lastCrowdAheadAlertAt");
        if (!alertKey.equals(previousAlertKey) || previousAlertAt == null) {
            return true;
        }

        long elapsedSeconds = now.getEpochSecond() - previousAlertAt.getEpochSecond();
        return elapsedSeconds >= ALERT_COOLDOWN_SECONDS;
    }

    private String normalizeDensityLevel(String densityLevel) {
        if ("RED".equalsIgnoreCase(densityLevel) || "HIGH".equalsIgnoreCase(densityLevel)) {
            return "RED";
        }
        if ("YELLOW".equalsIgnoreCase(densityLevel) || "MEDIUM".equalsIgnoreCase(densityLevel)) {
            return "YELLOW";
        }
        return "GREEN";
    }

    private Double getDouble(DocumentSnapshot doc, String primaryField, String fallbackField) {
        Double value = doc.getDouble(primaryField);
        if (value != null) {
            return value;
        }
        return doc.getDouble(fallbackField);
    }

    private Instant getInstant(DocumentSnapshot doc, String field) {
        Object value = doc.get(field);
        if (value instanceof String text && !text.isBlank()) {
            return Instant.parse(text);
        }
        if (value instanceof Timestamp timestamp) {
            return timestamp.toDate().toInstant();
        }
        return null;
    }

    private double distanceMeters(double lat1, double lon1, double lat2, double lon2) {
        double phi1 = Math.toRadians(lat1);
        double phi2 = Math.toRadians(lat2);
        double deltaPhi = Math.toRadians(lat2 - lat1);
        double deltaLambda = Math.toRadians(lon2 - lon1);
        double a = Math.sin(deltaPhi / 2.0) * Math.sin(deltaPhi / 2.0)
                + Math.cos(phi1) * Math.cos(phi2)
                * Math.sin(deltaLambda / 2.0) * Math.sin(deltaLambda / 2.0);
        double c = 2.0 * Math.atan2(Math.sqrt(a), Math.sqrt(1.0 - a));
        return EARTH_RADIUS_METERS * c;
    }

    private double bearingDegrees(double lat1, double lon1, double lat2, double lon2) {
        double phi1 = Math.toRadians(lat1);
        double phi2 = Math.toRadians(lat2);
        double deltaLambda = Math.toRadians(lon2 - lon1);
        double y = Math.sin(deltaLambda) * Math.cos(phi2);
        double x = Math.cos(phi1) * Math.sin(phi2)
                - Math.sin(phi1) * Math.cos(phi2) * Math.cos(deltaLambda);
        return (Math.toDegrees(Math.atan2(y, x)) + 360.0) % 360.0;
    }

    private double[] destinationPoint(double lat, double lon, double bearingDegrees, double distanceMeters) {
        double angularDistance = distanceMeters / EARTH_RADIUS_METERS;
        double bearing = Math.toRadians(bearingDegrees);
        double phi1 = Math.toRadians(lat);
        double lambda1 = Math.toRadians(lon);

        double phi2 = Math.asin(Math.sin(phi1) * Math.cos(angularDistance)
                + Math.cos(phi1) * Math.sin(angularDistance) * Math.cos(bearing));
        double lambda2 = lambda1 + Math.atan2(
                Math.sin(bearing) * Math.sin(angularDistance) * Math.cos(phi1),
                Math.cos(angularDistance) - Math.sin(phi1) * Math.sin(phi2));

        double predictedLon = ((Math.toDegrees(lambda2) + 540.0) % 360.0) - 180.0;
        return new double[]{Math.toDegrees(phi2), predictedLon};
    }

    /**
     * Get all crowd tiles within a geographic bounding box.
     */
    public List<CrowdTile> getTilesInBounds(double minLat, double minLon, double maxLat, double maxLon)
            throws ExecutionException, InterruptedException {

        // Query tiles by latitude range, then filter by longitude in memory
        ApiFuture<QuerySnapshot> query = firestore.collection(COLLECTION_CROWD_TILES)
                .whereGreaterThanOrEqualTo("lat", minLat)
                .whereLessThanOrEqualTo("lat", maxLat)
                .get();

        List<CrowdTile> tiles = new ArrayList<>();
        for (DocumentSnapshot doc : query.get().getDocuments()) {
            Double lon = doc.getDouble("lon");
            if (lon != null && lon >= minLon && lon <= maxLon) {
                tiles.add(documentToTile(doc));
            }
        }

        return tiles;
    }

    /**
     * Retrieve recent density values for a tile to feed into ML predictions.
     */
    public List<Double> getDensityHistory(String tileId, int limit) throws ExecutionException, InterruptedException {
        ApiFuture<QuerySnapshot> query = firestore.collection(COLLECTION_CROWD_TILES)
                .document(tileId)
                .collection("density_history")
                .orderBy("timestamp", Query.Direction.DESCENDING)
                .limit(limit)
                .get();

        List<Double> history = new ArrayList<>();
        for (DocumentSnapshot doc : query.get().getDocuments()) {
            Double density = doc.getDouble("densityValue");
            if (density != null) {
                history.add(density);
            }
        }

        // Reverse so oldest is first (chronological order for ML models)
        java.util.Collections.reverse(history);

        // If no history, fall back to current tile density
        if (history.isEmpty()) {
            DocumentSnapshot tileDoc = firestore.collection(COLLECTION_CROWD_TILES)
                    .document(tileId)
                    .get()
                    .get();
            if (tileDoc.exists() && tileDoc.getDouble("densityValue") != null) {
                history.add(tileDoc.getDouble("densityValue"));
            }
        }

        return history;
    }

    private CrowdTile documentToTile(DocumentSnapshot doc) {
        return CrowdTile.builder()
                .tileId(doc.getString("tileId"))
                .lat(doc.getDouble("lat") != null ? doc.getDouble("lat") : 0)
                .lon(doc.getDouble("lon") != null ? doc.getDouble("lon") : 0)
                .userCount(doc.getLong("userCount") != null ? doc.getLong("userCount").intValue() : 0)
                .opencvCount(doc.getLong("opencvCount") != null ? doc.getLong("opencvCount").intValue() : 0)
                .densityLevel(doc.getString("densityLevel"))
                .densityValue(doc.getDouble("densityValue") != null ? doc.getDouble("densityValue") : 0)
                .updatedAt(doc.getString("updatedAt") != null ? Instant.parse(doc.getString("updatedAt")) : null)
                .build();
    }
}
