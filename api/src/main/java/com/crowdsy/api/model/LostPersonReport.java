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
public class LostPersonReport {

    private String reportId;
    private String reporterUserId;
    private String name;
    private String description;
    private String imageUrl;
    private double lat;
    private double lon;
    private String city;
    private String status;
    private Instant approvedAt;
    private Instant createdAt;
}
