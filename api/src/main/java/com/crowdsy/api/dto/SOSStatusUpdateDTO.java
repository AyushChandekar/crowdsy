package com.crowdsy.api.dto;

import jakarta.validation.constraints.NotBlank;
import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;
import lombok.NoArgsConstructor;

@Data
@Builder
@NoArgsConstructor
@AllArgsConstructor
public class SOSStatusUpdateDTO {

    @NotBlank(message = "SOS ID is required")
    private String sosId;

    @NotBlank(message = "Status is required")
    private String status;
}
