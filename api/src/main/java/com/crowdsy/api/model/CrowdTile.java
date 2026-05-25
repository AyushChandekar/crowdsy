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
public class CrowdTile {

    private String tileId;
    private double lat;
    private double lon;
    private int userCount;
    private int opencvCount;
    private String densityLevel;
    private double densityValue;
    private Instant updatedAt;
}
