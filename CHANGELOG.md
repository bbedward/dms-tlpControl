## 1.1.1 2026-12-01 <code at nfrastack dot com>

   ### Changed
      - migrate dank widgets to d widgets for dms 2.2 compatibility
      - use starticon instead of deprecated lefticon on sliders

## 1.1.0 2026-09-30 <code at nfrastack dot com>

   ### Changed
      - Use BatteryService for pill
      - Poll slow paths less often
      - Use dms providded ui components

## 1.0.0 2026-05-03 <code at nfrastack dot com>

   ### Added
      - Bar pill cycle offers six modes — `level` (with dynamic battery icon), `thresholds`, `mode`, `time`, `power`, `health`
      - Settings UI to enable/disable and reorder pill modes (▲/▼ buttons + per-mode toggle); first enabled mode is the default
      - Live discharge / charge wattage display (`−12.4 W` / `+8.2 W` / `Full`)
      - Time remaining display (`3h 14m left` / `2h 7m to full` / `Full`)
      - Platform profile (ACPI) selector in Control Center detail panel
      - Energy Performance Preference (EPP) selector in Control Center
      - CC detail row now shows live wattage and time remaining alongside health and cycles
      - Suppress single-battery `BAT0` prefix when there's only one battery
