# Windows setup status

Verified during phase 5:

- .NET SDK 10.0.404 is installed.
- Flutter 3.35.4 and Dart 3.9.2 are installed.
- Docker Desktop 4.99.0, Docker Engine 29.9.3, and Docker Compose 5.7.0 work.
- Android Studio 2025.1.2 and the Android SDK are installed.
- No Android Virtual Device or physical Android device was detected during the
  initial environment check.
- Some Android SDK licenses still need to be accepted with
  `flutter doctor --android-licenses`.
- A separate PostgreSQL 18 Windows service already uses port `5432`, so the
  FootLeague Docker database is exposed on host port `5433`.

The Android command-line tools exist under:

```text
C:\Users\ASUS\AppData\Local\Android\Sdk
```

They are not currently on `PATH`, so `adb` can be called explicitly:

```powershell
& "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe" devices
```
