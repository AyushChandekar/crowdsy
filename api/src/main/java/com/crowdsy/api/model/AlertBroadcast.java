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
public class AlertBroadcast {

    private String alertId;
    private String title;
    private String message;
    private String targetCity;
    private String targetZone;
    private Instant createdAt;
    private String createdBy;
}
