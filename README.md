# FRACTIONATE: Refinery Operations

![Platform](https://img.shields.io/badge/Platform-Windows%20(Win32)-0078D6?style=flat-square&logo=windows)
![Language](https://img.shields.io/badge/Language-Free%20Pascal%20(Lazarus)-1E3A8A?style=flat-square)
![Renderer](https://img.shields.io/badge/Renderer-BGRABitmap%2030%20FPS-0EA5E9?style=flat-square)
![Audio](https://img.shields.io/badge/Audio-BASS%202.4-10B981?style=flat-square)
![Database](https://img.shields.io/badge/Persistence-SQLite3-6366F1?style=flat-square)

**FRACTIONATE: Refinery Operations** is a real-time SCADA process control and refinery management simulation built natively for Windows. Step into the control room of an Atmospheric Distillation Unit (ADU), balance complex thermodynamics under tight economic contracts, and keep a 16-unit hydrocarbon plant from spiraling into a catastrophic overpressure event.

---

## Key Features

* **Interactive 16-Unit P&ID Control:** Monitor and operate a full atmospheric distillation line—from crude feedstock (`T-101`), pre-heater (`E-101`), and fired furnace (`F-101`) to the distillation column (`ADU-101`), overhead condenser (`C-101`), flare stack (`FL-01`), control valves, transfer pumps, and five product storage tanks (**LPG**, **Naphtha**, **Avtur**, **Diesel**, and **Residue**).
* **Thermodynamics & Process Control:** Regulate furnace target temperatures and valve openings in real time to optimize fraction yields, maintain cut-point purity, and keep column pressure safely within design limits.
* **10 Realistic Incidents & Event Chaining:** Respond to dynamic industrial emergencies—including heat exchanger fouling, jammed valve actuators, cooling water loss, heavy sour crude slugs, furnace tube coking, pump cavitation, high-pressure vapor leaks, external grid power dips, sensor drift, and port tanker delays. Unresolved faults can cascade into domino-effect crises.
* **Industrial Safety & Hold-to-Confirm ESD:** Engage backup pumps, dispatch maintenance crews, calibrate drifting sensors, and perform electrical load shedding during power dips. When pressure approaches rupture limits, hold the **Emergency Shutdown (ESD)** button to blow down the column and prevent a vessel explosion.
* **Contracts, Economy & HSE Compliance:** Fulfill multi-stage supply contracts under strict quality and deadline requirements while balancing operating costs, maintenance budgets, and Health, Safety & Environment (HSE) regulatory scores.
* **Live Telemetry & Diagnostic Overlays:** Switch between **Normal**, **Thermal**, and **Pressure** P&ID overlays, inspect real-time temperature/pressure/flow trend charts, and trace anomalies through a filterable Event Log.

---

## Architecture & Tech Stack

| Subsystem | Technology / Pattern |
| :--- | :--- |
| **Core Language & IDE** | Free Pascal (FPC) & Lazarus IDE (`objfpc`) |
| **Simulation Engine** | Dedicated fixed-timestep `TThread` (`TSimThread` + `TSimEngine`) with lock-free command queue and atomic snapshot exchange |
| **P&ID Rendering** | 4-layer zero-flicker `BGRABitmap` pipeline with static background caching (`TStaticLayerCache`) and Windows High-DPI scaling |
| **Telemetry Charts** | `TAChart` backed by fixed-size circular ring buffers for stable memory footprint |
| **Audio Engine** | `BASS 2.4` (`bass.dll`) for multi-channel ambient, UI SFX, and layered alarm mixing |
| **Persistence** | `SQLite3` (`sqlite3.dll`) for transactional QuickSave, AutoSave, and career high-score tracking |
| **Configuration** | Data-driven JSON specs (`units_spec.json`, `refinery_layout.json`, `contracts_mvp.json`, `random_events.json`) & `settings.ini` |

---

## Controls & Keyboard Shortcuts

| Input / Shortcut | Action |
| :--- | :--- |
| **Left Click (P&ID Unit)** | Select unit to inspect telemetry and controls |
| **`Tab`** | Cycle through refinery units |
| **`Space`** | Pause / Resume simulation |
| **`1` / `2` / `4`** | Set simulation speed (1x / 2x / 4x) |
| **`N` / `T` / `P`** | Switch P&ID overlay: Normal / Thermal / Pressure |
| **`M`** | Toggle Audio Mute / SFX |
| **`F3`** | Toggle Performance HUD overlay |
| **`F5` / `F9`** | QuickSave / QuickLoad |
| **Hold `ESD` (1.5s)** | Trigger Emergency Shutdown (ESD) |

---


## Building from Source

### Prerequisites
1. **Lazarus IDE** (with Free Pascal Compiler) configured for Windows (`i386-win32` or `x86_64-win64`).
2. Required Lazarus packages installed via Online Package Manager (OPM):
   * `BGRABitmapPack`
   * `TAChartLazarusPkg`
3. Native runtime libraries placed in `bin/` matching your target architecture:
   * `bass.dll` (BASS 2.4 Audio Library)
   * `sqlite3.dll` (SQLite3 Library)

### Compile & Run
1. Open the project file (`.lpi`) in **Lazarus IDE**.
2. Select the desired build mode (`Release_Win32` or `Debug`).
3. Press **`Ctrl + F9`** to compile, or **`F9`** to build and run.
4. Ensure the `bin/asset/config/` folder contains all four JSON files and `settings.ini`.

---

## Configuration

Runtime behavior can be customized in `bin/asset/config/settings.ini`:
* **`[Display]`**: Window dimensions, target render FPS (`30`), telemetry refresh rate, anti-aliasing, and default overlay mode.
* **`[Simulation]`**: Fixed timestep (`100ms`), default/max time scale, `AutoPauseOnCritical`, and `EnableEventChaining`.
* **`[Audio]`**: Master, ambient, SFX, and alarm volume levels.
* **`[Gameplay]`**: Difficulty preset, random events toggle, ESD hold duration (`1500ms`), and real-time autosave interval.

---

## License

This project is licensed under the GNU General Public License v3.0 — see the [LICENSE](LICENSE) file for details.  
*(Note: `BASS` audio library is subject to its own licensing terms by Un4seen Developments.)*
