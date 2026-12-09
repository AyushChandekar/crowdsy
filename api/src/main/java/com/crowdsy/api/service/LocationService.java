package com.crowdsy.api.service;

import com.crowdsy.api.dto.LocationUpdateDTO;
import com.crowdsy.api.dto.MovementAnalysisRequestDTO;
import com.crowdsy.api.dto.MovementAnalysisResponseDTO;
import com.crowdsy.api.dto.UserVectorDTO;
import com.crowdsy.api.model.CrowdTile;
import com.google.api.core.ApiFuture;
import com.google.cloud.firestore.*;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutionException;
import java.util.stream.Collectors;

@Service
public class LocationService {

    private static final Logger log = LoggerFactory.getLogger(LocationService.class);
    private static final String COLLECTION_CROWD_TILES = "crowd_tiles";
    private static final String COLLECTION_USER_LOCATIONS = "user_locations";
    private static final String COLLECTION_USER_ALERTS = "user_alerts";
    private static final int GEOHASH_PRECISION = 6;

    private final Firestore firestore;
    private final GeohashService geohashService;
    private final MLService mlService;

    @Value("${density.tile.area}")
    private double tileArea;

    @Value("${crowd.alert.threshold:5}")
    private int alertThreshold;

    public LocationService(Firestore firestore, GeohashService geohashService, MLService mlService) {
        this.firestore = firestore;
        this.geohashService = geohashService;
        this.mlService = mlService;
    }

    /**
     * Update user location: compute geohash tile, update user_locations,
     * recalculate crowd_tile density.
     */
    public CrowdTile updateLocation(LocationUpdateDTO dto) throws ExecutionException, InterruptedException {
        String tileId = geohashService.encode(dto.getLat(), dto.getLon(), GEOHASH_PRECISION);

        // 1. Get previous location to calculate velocity
        DocumentSnapshot prevLocDoc = firestore.collection(COLLECTION_USER_LOCATIONS)
                .document(dto.getUserId())
                .get()
                .get();

        double vx = 0;
        double vy = 0;
        if (prevLocDoc.exists()) {
            Double prevLat = prevLocDoc.getDouble("lat");
            Double prevLon = prevLocDoc.getDouble("lon");
            String prevTimeStr = prevLocDoc.getString("updatedAt");
            
            if (prevLat != null && prevLon != null && prevTimeStr != null) {
                Instant prevTime = Instant.parse(prevTimeStr);
                long seconds = Duration.between(prevTime, Instant.now()).getSeconds();
                if (seconds > 0 && seconds < 60) { // Only if update is recent
                    vx = (dto.getLon() - prevLon) / seconds;
                    vy = (dto.getLat() - prevLat) / seconds;
                }
            }
        }

        // 2. Update user location record with velocity
        Map<String, Object> userLocData = new HashMap<>();
        userLocData.put("userId", dto.getUserId());
        userLocData.put("lat", dto.getLat());
        userLocData.put("lon", dto.getLon());
        userLocData.put("vx", vx);
        userLocData.put("vy", vy);
        userLocData.put("city", dto.getCity());
        userLocData.put("tileId", tileId);
        userLocData.put("updatedAt", Instant.now().toString());

        firestore.collection(COLLECTION_USER_LOCATIONS)
                .document(dto.getUserId())
                .set(userLocData, SetOptions.merge())
                .get();

        // 3. Find nearby users (same tile and neighboring tiles)
        List<String> neighborTiles = geohashService.getNeighbors(tileId);
        List<String> targetTiles = new ArrayList<>(neighborTiles);
        targetTiles.add(tileId);

        List<UserVectorDTO> nearbyUserVectors = new ArrayList<>();
        for (String tId : targetTiles) {
            ApiFuture<QuerySnapshot> query = firestore.collection(COLLECTION_USER_LOCATIONS)
                    .whereEqualTo("tileId", tId)
                    .get();
            for (DocumentSnapshot doc : query.get().getDocuments()) {
                if (doc.getId().equals(dto.getUserId())) continue;
                
                Double uLat = doc.getDouble("lat");
                Double uLon = doc.getDouble("lon");
                Double uVx = doc.getDouble("vx");
                Double uVy = doc.getDouble("vy");
                
                if (uLat != null && uLon != null && uVx != null && uVy != null) {
                    nearbyUserVectors.add(UserVectorDTO.builder()
                            .userId(doc.getId())
                            .lat(uLat)
                            .lon(uLon)
                            .vx(uVx)
                            .vy(uVy)
                            .build());
                }
            }
        }

        // 4. Analyze movement if we have nearby users
        if (!nearbyUserVectors.isEmpty()) {
            MovementAnalysisRequestDTO analysisReq = MovementAnalysisRequestDTO.builder()
                    .targetUserId(dto.getUserId())
                    .targetLat(dto.getLat())
                    .targetLon(dto.getLon())
                    .nearbyUsers(nearbyUserVectors)
                    .threshold(alertThreshold)
                    .build();
            
            MovementAnalysisResponseDTO analysisRes = mlService.analyzeMovement(analysisReq);
            
            if (analysisRes != null && analysisRes.isAlert()) {
                // Save alert to Firestore
                Map<String, Object> alertData = new HashMap<>();
                alertData.put("userId", dto.getUserId());
                alertData.put("message", analysisRes.getMessage());
                alertData.put("intensity", analysisRes.getSurgeIntensity());
                alertData.put("suggestedDirection", analysisRes.getSuggestedDirection());
                alertData.put("timestamp", Instant.now().toString());
                alertData.put("read", false);
                
                firestore.collection(COLLECTION_USER_ALERTS).add(alertData);
                log.info("Crowd alert triggered for user {}: {}", dto.getUserId(), analysisRes.getMessage());
            }
        }

        // 5. Recalculate tile density (existing logic)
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
        tileData.put("updatedAt", Instant.now().toString());

        firestore.collection(COLLECTION_CROWD_TILES)
                .document(tileId)
                .set(tileData, SetOptions.merge())
                .get();

        // Record density history for ML predictions
        Map<String, Object> historyEntry = new HashMap<>();
        historyEntry.put("densityValue", density);
        historyEntry.put("userCount", userCount);
        historyEntry.put("timestamp", Instant.now().toString());
        firestore.collection(COLLECTION_CROWD_TILES)
                .document(tileId)
                .collection("density_history")
                .add(historyEntry);

        log.info("Updated tile {} - users: {}, density: {}, level: {}", tileId, userCount, density, densityLevel);

        return CrowdTile.builder()
                .tileId(tileId)
                .lat(center[0])
                .lon(center[1])
                .userCount(userCount)
                .opencvCount(opencvCount)
                .densityLevel(densityLevel)
                .densityValue(density)
                .updatedAt(Instant.now())
                .build();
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
