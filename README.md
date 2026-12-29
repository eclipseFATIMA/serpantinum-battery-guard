# Battery Guard & Wattmeter

A dedicated **Plugins** settings tab for Serpantinum on laptops, combining a real-time **wattmeter**, **battery health & wear diagnostics**, **hardware charge limit control**, and a **native power profile switcher** — with zero top-bar clutter and zero background polling when closed.

## Features

- **Dedicated Settings Tab**: Lives cleanly under **Settings → Plugins → Battery** alongside installed plugins.
- **Real-time Wattmeter & Sparkline**: Live power draw (`±W`), voltage (`V`), current (`A`), stored energy (`Wh`), temperature (when exposed), remaining time, and a rolling 40-sample sparkline. Reads `/sys/class/power_supply/BAT*` directly via `FileView` only while the tab is open.
- **Battery Health & Wear**: Shows remaining battery health `%`, wear `%`, full vs design capacity (`Wh`), and cycle count.
- **Hardware Charge Limit Guard**: One-click charge limit presets (`60%`, `80%`, `90%`, `100%`, or `80%` / `100%` on binary controllers) supporting:
  - **Dell** (`charge_types` + `charge_control_{start,end}_threshold`, and `dell-wmi-sysman`)
  - **ThinkPad, ASUS, Framework, MSI, System76, Huawei, Samsung** (`charge_control_end_threshold` / `charge_control_start_threshold`)
  - **Lenovo IdeaPad** (`ideapad_acpi` `conservation_mode`)
  - **LG Gram** (`lg-laptop` `battery_care_limit`)
  - **Acer** (`acer-wmi-battery` `health_mode`)
- **Quick Power Profile Switcher**: Instant `Power Saver` / `Balanced` / `Performance` switching using Quickshell's native `PowerProfiles` D-Bus integration.
- **IPC Commands**:
  - `serpantinum ipc call plugins call eclipsefatima.battery-guard setLimit 80`
  - `serpantinum ipc call plugins call eclipsefatima.battery-guard setProfile power-saver`
  - `serpantinum ipc call plugins call eclipsefatima.battery-guard cycleProfile`
  - `serpantinum ipc call plugins call eclipsefatima.battery-guard status`

## Passwordless Charge Limit Switching (Optional)

By default, changing the hardware charge limit prompts once via `pkexec`. To toggle charge limits without a password prompt, expand **"Switch without password prompt (udev)"** inside the tab and run the generated `udev` command tailored to your battery and group.

## Requirements

- `python3` (used once at startup for hardware detection and when applying a charge limit)
- `pkexec` (optional, needed if sysfs charge-limit attributes are owned by root)
- `power-profiles-daemon` or `tuned-ppd` (optional, for power profile switching)

## License

MIT
