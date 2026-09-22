# IoT Smart Water Tank Automation System

An end-to-end IoT solution for water tank automation, featuring a **Flutter** cross-platform mobile/desktop application and **ESP32** embedded firmware with ultrasonic sensing, automated pump control, and cloud/offline synchronization.

---

## 🏗️ System Architecture

```
                      +-----------------------------+
                      |   Cloud / Backend Server    |
                      | (REST API / WebSocket / DB) |
                      +--------------+--------------+
                                     ^
                                     | WiFi / Internet
                                     v
+------------------------+      +----+--------------------+
|  Flutter App (Mobile)  |<---->|   ESP32 Tank Device     |
| - Realtime Monitoring  | WiFi | - Ultrasonic Sensing    |
| - Remote Pump Control  | Local| - Relay Pump Actuation  |
| - Threshold Config     | /mDNS| - Local AP & Web Server |
+------------------------+      +----+--------------------+
                                     |
                                     v
                        +------------+------------+
                        | Water Tank & Pump Relay |
                        +-------------------------+
```

---

## 📱 1. Flutter Client Application (`iot_water_tank`)

A cross-platform app built with Flutter for Android, iOS, Windows, macOS, Linux, and Web.

### Features
- **Real-Time Level Visualizer:** Fluid animated circular wave widget showing current water level percentage and volume in litres (`circular_water_level.dart`, `wave_painter.dart`).
- **Dual Threshold Management:** Interactive range sliders to configure the lower start threshold and upper stop threshold (`threshold_range_card.dart`).
- **Dual-Mode Connectivity:**
  - **Cloud Mode:** Communicates via REST API and WebSockets for remote monitoring from anywhere.
  - **Offline / Local Mode:** Directly communicates with the ESP32 over local network/mDNS without internet access.
- **WiFi Provisioning:** Guided setup wizard to scan nearby SSIDs and configure WiFi credentials on the ESP32 device (`wifi_setup_screen.dart`).
- **State Management:** Powered by `provider` (`DeviceProvider`, `AuthProvider`, `OfflineProvider`, `ThemeProvider`).
- **Theme Support:** Clean dark and light mode toggle.

---

## 🔌 2. ESP32 Embedded Firmware (`IOTWaterTankDevice`)

Production-ready firmware written in C++ for the ESP32 microcontroller using PlatformIO / Arduino.

### Features
- **Accurate Water Level Sensing:** Measures distance with ultrasonic sensors (HC-SR04 / JSN-SR04T) with dead-zone compensation and digital filtering.
- **Automated Pump Control:** High-reliability relay control with:
  - **Dry-Run Protection:** Detects pump activation without water level rise and shuts off automatically.
  - **Overflow Prevention:** Emergency cutoff when tank level reaches 98%.
  - **Rapid-Cycling Protection:** Enforces minimum run and rest times to preserve motor longevity.
- **Connectivity & Networking:**
  - **Access Point (AP) Mode:** Launches an onboard WiFi AP and captive portal web server for initial configuration.
  - **Station (STA) Mode:** Connects to home WiFi network for continuous reporting.
  - **Multi-Protocol Sync:** Supports REST API telemetry uploads, WebSockets, and MQTT.
- **Storage:** Persists WiFi credentials, device IDs, calibration offsets, and thresholds in non-volatile flash (NVS / EEPROM).
- **OTA Updates:** Remote over-the-air firmware update support.

---

## 📁 Repository Structure

```
.
├── iot_water_tank/             # Cross-platform Flutter mobile/desktop application
│   ├── lib/
│   │   ├── handlers/           # Data & sync event handlers
│   │   ├── models/             # Device, telemetry, and control models
│   │   ├── providers/          # Provider state management
│   │   ├── screens/            # UI screens (control, devices, login, setup)
│   │   ├── services/           # REST client, WebSocket, and offline services
│   │   └── widgets/            # Custom animated UI components
│   └── pubspec.yaml
│
├── IOTWaterTankDevice/         # ESP32 embedded firmware (PlatformIO / Arduino)
│   ├── include/                # Header files and system configurations
│   ├── src/                    # Main logic, sensor reading, pump control
│   └── platformio.ini
│
├── EXECUTIVE_SUMMARY.txt       # Architectural analysis and status tracking report
├── INVESTIGATION_SUMMARY.md    # Investigation notes on telemetry & online/offline sync
├── SYNC_INTEGRATION_PLAN.md    # End-to-end sync logic and server integration design
└── DETAILED_CODE_REFERENCES.md # Code reference mappings between device and app
```

---

## 🚀 Getting Started

### Running the Flutter App
```bash
cd iot_water_tank
flutter pub get
flutter run
```

### Flashing the ESP32 Firmware
```bash
cd IOTWaterTankDevice
# Build firmware
pio run

# Upload to ESP32
pio run -t upload

# Open serial monitor
pio device monitor -b 115200
```