package com.crowdsy.api.dto;

import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;
import lombok.NoArgsConstructor;

@Data
@Builder
@NoArgsConstructor
@AllArgsConstructor
public class MovementAnalysisResponseDTO {
    private boolean isAlert;
    private double surgeIntensity;
    private String suggestedDirection;
    private String message;
}
