package com.crowdsy.api.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;
import lombok.NoArgsConstructor;

@Data
@Builder
@NoArgsConstructor
@AllArgsConstructor
public class SOSCreateDTO {

    @NotBlank(message = "Emergency type is required (Police/Fire/Ambulance)")
    private String emergencyType;

    @NotNull(message = "Latitude is required")
    private Double lat;

    @NotNull(message = "Longitude is required")
    private Double lon;

    @NotBlank(message = "User ID is required")
    private String userId;

    @NotBlank(message = "City is required")
    private String city;
}
