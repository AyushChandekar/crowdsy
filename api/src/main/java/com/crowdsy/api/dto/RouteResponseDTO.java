package com.crowdsy.api.dto;

import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;
import lombok.NoArgsConstructor;

import java.util.List;
import java.util.Map;

@Data
@Builder
@NoArgsConstructor
@AllArgsConstructor
public class RouteResponseDTO {

    private List<Map<String, Double>> route;
    private double totalDistance;
    private double totalCost;
    private String preference;
}
