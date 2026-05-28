package com.crowdsy.api.config;

import com.google.auth.oauth2.GoogleCredentials;
import com.google.cloud.firestore.Firestore;
import com.google.firebase.FirebaseApp;
import com.google.firebase.FirebaseOptions;
import com.google.firebase.cloud.FirestoreClient;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;

@Configuration
public class FirebaseConfig {

    private static final Logger log = LoggerFactory.getLogger(FirebaseConfig.class);

    @Value("${firebase.credentials.path}")
    private String credentialsPath;

    @Bean
    public FirebaseApp firebaseApp() throws IOException {
        if (!FirebaseApp.getApps().isEmpty()) {
            log.info("FirebaseApp already initialized");
            return FirebaseApp.getInstance();
        }

        Path resolvedPath = resolveCredentialsPath();
        GoogleCredentials credentials;
        if (Files.exists(resolvedPath)) {
            try (FileInputStream serviceAccount = new FileInputStream(resolvedPath.toFile())) {
                credentials = GoogleCredentials.fromStream(serviceAccount);
            }
            log.info("Using Firebase credentials at {}", resolvedPath.toAbsolutePath());
        } else {
            try {
                credentials = GoogleCredentials.getApplicationDefault();
                log.info("Using Google Application Default Credentials for Firebase");
            } catch (IOException adcError) {
                throw new IOException("Firebase credentials were not found at " + resolvedPath.toAbsolutePath()
                        + " and Google Application Default Credentials are not configured. Download a Firebase Admin "
                        + "SDK service account JSON and either place it at api/serviceAccountKey.json, set "
                        + "FIREBASE_CREDENTIALS_PATH to the full JSON path, or run `gcloud auth application-default login`.",
                        adcError);
            }
        }

        FirebaseOptions options = FirebaseOptions.builder()
                .setCredentials(credentials)
                .build();

        FirebaseApp app = FirebaseApp.initializeApp(options);
        log.info("FirebaseApp initialized successfully");
        return app;
    }

    @Bean
    public Firestore firestore(FirebaseApp firebaseApp) {
        return FirestoreClient.getFirestore(firebaseApp);
    }

    private Path resolveCredentialsPath() {
        String configuredPath = credentialsPath;
        String envPath = System.getenv("FIREBASE_CREDENTIALS_PATH");
        if (envPath != null && !envPath.isBlank()) {
            configuredPath = envPath;
        }

        Path path = Paths.get(configuredPath);
        if (path.isAbsolute()) {
            return path;
        }

        return new File(configuredPath).toPath();
    }
}
