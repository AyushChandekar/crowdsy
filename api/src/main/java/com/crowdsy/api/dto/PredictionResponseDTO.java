package com.crowdsy.api.dto;

import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;
import lombok.NoArgsConstructor;

import java.time.Instant;

@Data
@Builder
@NoArgsConstructor
@AllArgsConstructor
public class PredictionResponseDTO {

    private String tileId;
    private double currentDensity;
    private double predictedDensity;
    private Instant predictionTime;
    private String modelUsed;
}
