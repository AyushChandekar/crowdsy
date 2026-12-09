package com.crowdsy.api.service;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

@Service
public class GeohashService {

    private static final String BASE32 = "0123456789bcdefghjkmnpqrstuvwxyz";

    @Value("${density.threshold.low}")
    private double thresholdLow;

    @Value("${density.threshold.high}")
    private double thresholdHigh;

    @Value("${density.tile.area}")
    private double tileArea;

    /**
     * Encode latitude and longitude into a geohash string of given precision.
     */
    public String encode(double lat, double lon, int precision) {
        double minLat = -90.0, maxLat = 90.0;
        double minLon = -180.0, maxLon = 180.0;
        boolean isLon = true;
        int bit = 0;
        int hashValue = 0;
        StringBuilder geohash = new StringBuilder();

        while (geohash.length() < precision) {
            if (isLon) {
                double mid = (minLon + maxLon) / 2;
                if (lon >= mid) {
                    hashValue |= (1 << (4 - bit));
                    minLon = mid;
                } else {
                    maxLon = mid;
                }
            } else {
                double mid = (minLat + maxLat) / 2;
                if (lat >= mid) {
                    hashValue |= (1 << (4 - bit));
                    minLat = mid;
                } else {
                    maxLat = mid;
                }
            }

            isLon = !isLon;
            bit++;

            if (bit == 5) {
                geohash.append(BASE32.charAt(hashValue));
                bit = 0;
                hashValue = 0;
            }
        }

        return geohash.toString();
    }

    /**
     * Decode a geohash string back to latitude and longitude (center of the cell).
     */
    public double[] decode(String geohash) {
        double minLat = -90.0, maxLat = 90.0;
        double minLon = -180.0, maxLon = 180.0;
        boolean isLon = true;

        for (char c : geohash.toCharArray()) {
            int charIndex = BASE32.indexOf(c);
            for (int bit = 4; bit >= 0; bit--) {
                if (isLon) {
                    double mid = (minLon + maxLon) / 2;
                    if (((charIndex >> bit) & 1) == 1) {
                        minLon = mid;
                    } else {
                        maxLon = mid;
                    }
                } else {
                    double mid = (minLat + maxLat) / 2;
                    if (((charIndex >> bit) & 1) == 1) {
                        minLat = mid;
                    } else {
                        maxLat = mid;
                    }
                }
                isLon = !isLon;
            }
        }

        return new double[]{(minLat + maxLat) / 2, (minLon + maxLon) / 2};
    }

    /**
     * Calculate crowd density: D = (N + C) / A
     * where N = user count from GPS pings, C = OpenCV head count, A = tile area in m^2.
     */
    public double calculateDensity(int userCount, int opencvCount, double area) {
        if (area <= 0) {
            area = tileArea;
        }
        return (userCount + opencvCount) / area;
    }

    /**
     * Classify density level as GREEN, YELLOW, or RED.
     */
    public String classifyDensity(double density) {
        if (density < thresholdLow) {
            return "GREEN";
        } else if (density < thresholdHigh) {
            return "YELLOW";
        } else {
            return "RED";
        }
    }

    /**
     * Get 8 neighbors of a geohash tile.
     * (Simplified implementation: decodes and re-encodes with offsets)
     */
    public java.util.List<String> getNeighbors(String geohash) {
        double[] coords = decode(geohash);
        double lat = coords[0];
        double lon = coords[1];
        int precision = geohash.length();

        // Approximate offsets for geohash precision 6 (~1km)
        double latOffset = 0.01;
        double lonOffset = 0.01;

        java.util.List<String> neighbors = new java.util.ArrayList<>();
        double[][] offsets = {
            {-latOffset, -lonOffset}, {-latOffset, 0}, {-latOffset, lonOffset},
            {0, -lonOffset}, {0, lonOffset},
            {latOffset, -lonOffset}, {latOffset, 0}, {latOffset, lonOffset}
        };

        for (double[] offset : offsets) {
            neighbors.add(encode(lat + offset[0], lon + offset[1], precision));
        }

        return neighbors;
    }
}
