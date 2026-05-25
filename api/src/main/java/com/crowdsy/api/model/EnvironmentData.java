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
public class EnvironmentData {

    private double aqi;
    private double temperature;
    private double humidity;
    private double rainfall;
    private double uvIndex;
    private String city;
    private Instant timestamp;
}
