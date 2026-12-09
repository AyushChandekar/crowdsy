package com.crowdsy.api.dto;

import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;
import lombok.NoArgsConstructor;

@Data
@Builder
@NoArgsConstructor
@AllArgsConstructor
public class UserVectorDTO {
    private String userId;
    private double lat;
    private double lon;
    private double vx;
    private double vy;
}
