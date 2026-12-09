package com.crowdsy.api.dto;

import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;
import lombok.NoArgsConstructor;
import java.util.List;

@Data
@Builder
@NoArgsConstructor
@AllArgsConstructor
public class MovementAnalysisRequestDTO {
    private String targetUserId;
    private double targetLat;
    private double targetLon;
    private List<UserVectorDTO> nearbyUsers;
    private int threshold;
}
