package com.crowdsy.api.service;

import com.twilio.Twilio;
import com.twilio.rest.api.v2010.account.Message;
import com.twilio.type.PhoneNumber;
import jakarta.annotation.PostConstruct;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;
import org.springframework.util.StringUtils;

import java.util.List;

@Service
public class TwilioService {

    private static final Logger log = LoggerFactory.getLogger(TwilioService.class);

    @Value("${twilio.account.sid}")
    private String accountSid;

    @Value("${twilio.auth.token}")
    private String authToken;

    @Value("${twilio.phone.number}")
    private String fromPhoneNumber;

    @Value("${twilio.whatsapp.number}")
    private String whatsappNumber;

    private boolean initialized = false;

    @PostConstruct
    public void init() {
        if (StringUtils.hasText(accountSid) && StringUtils.hasText(authToken)) {
            Twilio.init(accountSid, authToken);
            initialized = true;
            log.info("Twilio initialized successfully");
        } else {
            log.warn("Twilio credentials not configured. SMS/WhatsApp functionality disabled.");
        }
    }

    /**
     * Send an SMS message.
     */
    public String sendSMS(String to, String messageBody) {
        if (!initialized) {
            log.warn("Twilio not initialized. Skipping SMS to {}", to);
            return "SKIPPED";
        }

        try {
            Message message = Message.creator(
                    new PhoneNumber(to),
                    new PhoneNumber(fromPhoneNumber),
                    messageBody
            ).create();

            log.info("SMS sent to {}: SID={}", to, message.getSid());
            return message.getStatus().toString();
        } catch (Exception e) {
            log.error("Failed to send SMS to {}: {}", to, e.getMessage(), e);
            return "FAILED";
        }
    }

    /**
     * Send a WhatsApp message.
     */
    public String sendWhatsApp(String to, String messageBody) {
        if (!initialized) {
            log.warn("Twilio not initialized. Skipping WhatsApp to {}", to);
            return "SKIPPED";
        }

        try {
            Message message = Message.creator(
                    new PhoneNumber("whatsapp:" + to),
                    new PhoneNumber("whatsapp:" + whatsappNumber),
                    messageBody
            ).create();

            log.info("WhatsApp sent to {}: SID={}", to, message.getSid());
            return message.getStatus().toString();
        } catch (Exception e) {
            log.error("Failed to send WhatsApp to {}: {}", to, e.getMessage(), e);
            return "FAILED";
        }
    }

    /**
     * Send SOS alerts via SMS and WhatsApp to emergency contacts.
     * Includes a Google Maps link to the location.
     */
    public void sendSOSAlerts(String emergencyType, double lat, double lon,
                              String userName, List<String> contacts) {
        String mapsLink = String.format("https://maps.google.com/?q=%.6f,%.6f", lat, lon);
        String messageBody = String.format(
                "EMERGENCY SOS from %s!\nType: %s\nLocation: %s\nPlease respond immediately or call emergency services.",
                userName, emergencyType, mapsLink
        );

        for (String contact : contacts) {
            sendSMS(contact, messageBody);
            sendWhatsApp(contact, messageBody);
        }

        log.info("SOS alerts sent to {} contacts for {} emergency at ({}, {})",
                contacts.size(), emergencyType, lat, lon);
    }
}
