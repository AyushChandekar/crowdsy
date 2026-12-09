# dashboard

A new Flutter project.

## Getting Started

## Local ML backend

The Android emulator uses `http://10.0.2.2:8000/ml` to reach the Python backend
on the development computer. The backend should be running and listening on
port 8000.

For a physical Android device connected over USB, forward the port and override
the emulator default:

```powershell
adb reverse tcp:8000 tcp:8000
flutter run --dart-define=CROWDSY_ML_BASE_URL=http://localhost:8000/ml
```

You can check the service from the development computer at
`http://localhost:8000/health`.

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Lab: Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Cookbook: Useful Flutter samples](https://docs.flutter.dev/cookbook)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.
