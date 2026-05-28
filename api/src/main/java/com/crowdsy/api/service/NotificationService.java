package com.crowdsy.api.service;

import com.google.firebase.messaging.*;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

@Service
public class NotificationService {

    private static final Logger log = LoggerFactory.getLogger(NotificationService.class);

    /**
     * Send a push notification to a specific user via their FCM topic (user_{userId}).
     */
    public void sendToUser(String userId, String title, String body) {
        String topic = "user_" + userId;
        sendToTopic(topic, title, body);
    }

    /**
     * Send a push notification to a topic.
     */
    public void sendToTopic(String topic, String title, String body) {
        try {
            Message message = Message.builder()
                    .setTopic(topic)
                    .setNotification(Notification.builder()
                            .setTitle(title)
                            .setBody(body)
                            .build())
                    .build();

            String response = FirebaseMessaging.getInstance().send(message);
            log.info("FCM message sent to topic {}: {}", topic, response);
        } catch (FirebaseMessagingException e) {
            log.error("Failed to send FCM message to topic {}: {}", topic, e.getMessage(), e);
        }
    }

    /**
     * Send a push notification to all users in a city via the city topic.
     */
    public void sendToCity(String city, String title, String body) {
        String topic = "city_" + city.toLowerCase().replace(" ", "_");
        sendToTopic(topic, title, body);
    }

    /**
     * Send SOS notification to PSU personnel in a city.
     */
    public void sendSOSNotification(String emergencyType, double lat, double lon, String city) {
        String topic = "psu_" + city.toLowerCase().replace(" ", "_");
        String title = "SOS Alert: " + emergencyType;
        String body = String.format("Emergency %s reported at (%.6f, %.6f) in %s. Immediate response required.",
                emergencyType, lat, lon, city);

        try {
            Message message = Message.builder()
                    .setTopic(topic)
                    .setNotification(Notification.builder()
                            .setTitle(title)
                            .setBody(body)
                            .build())
                    .putData("type", "SOS")
                    .putData("emergencyType", emergencyType)
                    .putData("lat", String.valueOf(lat))
                    .putData("lon", String.valueOf(lon))
                    .putData("city", city)
                    .setAndroidConfig(AndroidConfig.builder()
                            .setPriority(AndroidConfig.Priority.HIGH)
                            .build())
                    .build();

            String response = FirebaseMessaging.getInstance().send(message);
            log.info("SOS notification sent to PSU in {}: {}", city, response);
        } catch (FirebaseMessagingException e) {
            log.error("Failed to send SOS notification to PSU in {}: {}", city, e.getMessage(), e);
        }
    }

    /**
     * Broadcast lost person alert to all users in a city.
     */
    public void sendLostPersonAlert(String personName, String description, String city) {
        String title = "Lost Person Alert";
        String body = String.format("Missing: %s - %s. If found, please report via the app.", personName, description);
        sendToCity(city, title, body);
    }

    /**
     * Warn a moving user about the crowd level in their predicted next tile.
     */
    public void sendCrowdAheadAlert(String userId, String densityLevel,
                                    double predictedLat, double predictedLon, String predictedTileId) {
        String title = "Crowd Alert Ahead";
        String body = switch (densityLevel) {
            case "RED", "HIGH" -> "🔴 Red Alert ahead";
            case "YELLOW", "MEDIUM" -> "🟡 Medium crowd ahead";
            default -> "🟢 Clear path ahead";
        };

        try {
            Message message = Message.builder()
                    .setTopic("user_" + userId)
                    .setNotification(Notification.builder()
                            .setTitle(title)
                            .setBody(body)
                            .build())
                    .putData("type", "CROWD_AHEAD")
                    .putData("densityLevel", densityLevel)
                    .putData("predictedTileId", predictedTileId)
                    .putData("predictedLat", String.valueOf(predictedLat))
                    .putData("predictedLon", String.valueOf(predictedLon))
                    .setAndroidConfig(AndroidConfig.builder()
                            .setPriority(AndroidConfig.Priority.HIGH)
                            .build())
                    .build();

            String response = FirebaseMessaging.getInstance().send(message);
            log.info("Crowd-ahead alert sent to user {} for tile {}: {}", userId, predictedTileId, response);
        } catch (FirebaseMessagingException e) {
            log.error("Failed to send crowd-ahead alert to user {}: {}", userId, e.getMessage(), e);
        }
    }
}
