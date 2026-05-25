package com.crowdsy.api.model;

import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;
import lombok.NoArgsConstructor;

import java.time.Instant;

@Data
@Builder
@NoArgsConstructor
@AllArgsConstructor
public class SOSRequest {

    private String sosId;
    private String userId;
    private String emergencyType;
    private double lat;
    private double lon;
    private String city;
    private String status;
    private String smsStatus;
    private String whatsappStatus;
    private Instant createdAt;
}
