#!/usr/bin/env python3
"""Hardware battery telemetry & charge-limit helper for Serpantinum Battery Guard & Wattmeter.

Supports reading sysfs battery attributes and applying charge limits across:
- Dell laptops (charge_types + charge_control_{start,end}_threshold, and dell-wmi-sysman)
- ThinkPad / ASUS / Framework / MSI / System76 / Huawei / Samsung (charge_control_end_threshold)
- Lenovo IdeaPad (ideapad_acpi conservation_mode)
- LG Gram (lg-laptop battery_care_limit)
- Acer (acer-wmi-battery health_mode)
"""

import argparse
import glob
import grp
import json
import os
import shutil
import subprocess
import sys


def out_json(obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def read_text(path):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            return f.read().strip()
    except OSError:
        return ""


def read_int(path, default=-1):
    raw = read_text(path)
    if not raw:
        return default
    try:
        return int(raw)
    except ValueError:
        return default


def parse_active_bracket(raw):
    """Parse sysfs bracketed choice like 'Trickle Fast [Standard] Adaptive Custom'."""
    if not raw:
        return "", []
    choices = []
    active = ""
    for tok in raw.split():
        if tok.startswith("[") and tok.endswith("]") and len(tok) > 2:
            val = tok[1:-1]
            active = val
            choices.append(val)
        else:
            choices.append(tok)
    return active, choices


def find_laptop_battery():
    """Find the primary laptop battery sysfs directory under /sys/class/power_supply."""
    base = "/sys/class/power_supply"
    if not os.path.isdir(base):
        return ""
    candidates = []
    for name in sorted(os.listdir(base)):
        p = os.path.join(base, name)
        if not os.path.isdir(p):
            continue
        if read_text(os.path.join(p, "type")).lower() != "battery":
            continue
        scope = read_text(os.path.join(p, "scope")).lower()
        if scope == "device":
            continue
        # Prefer BAT0/BAT1/BATT/macsmc-battery over peripheral batteries
        score = 0
        if name.upper().startswith("BAT"):
            score += 20
        elif "macsmc" in name.lower() or "cmb" in name.lower():
            score += 15
        if os.path.exists(os.path.join(p, "charge_control_end_threshold")):
            score += 10
        if read_int(os.path.join(p, "present"), 1) == 1:
            score += 5
        candidates.append((score, name, p))
    if not candidates:
        return ""
    candidates.sort(key=lambda x: (-x[0], x[1]))
    return candidates[0][2]


def detect_charge_limit_backend(bat_dir):
    """Detect the active charge-limit sysfs backend and its writable paths."""
    info = {
        "supported": False,
        "backend": "none",
        "binary": False,
        "endPath": "",
        "startPath": "",
        "typesPath": "",
        "writable": False,
        "minLimit": 50,
        "maxLimit": 100,
        "presets": [60, 80, 90, 100],
        "currentLimit": 100,
        "currentStart": -1,
        "activeMode": "",
        "udevPaths": [],
    }

    if bat_dir:
        end_p = os.path.join(bat_dir, "charge_control_end_threshold")
        start_p = os.path.join(bat_dir, "charge_control_start_threshold")
        types_p = os.path.join(bat_dir, "charge_types")
        if os.path.exists(end_p):
            has_start = os.path.exists(start_p)
            has_types = os.path.exists(types_p)
            active_type, type_choices = parse_active_bracket(read_text(types_p)) if has_types else ("", [])
            uses_dell_types = has_types and ("Custom" in type_choices) and ("Standard" in type_choices)

            info["supported"] = True
            info["backend"] = "dell_sysfs" if uses_dell_types else "sysfs_threshold"
            info["endPath"] = end_p
            info["startPath"] = start_p if has_start else ""
            info["typesPath"] = types_p if uses_dell_types else ""
            paths = [p for p in (end_p, info["startPath"], info["typesPath"]) if p]
            info["udevPaths"] = paths
            info["writable"] = all(os.access(p, os.W_OK) for p in paths)
            info["currentStart"] = read_int(start_p, -1) if has_start else -1
            end_val = read_int(end_p, 100)
            if uses_dell_types:
                info["activeMode"] = active_type
                info["minLimit"] = 55
                info["currentLimit"] = end_val if active_type == "Custom" else 100
            else:
                info["currentLimit"] = end_val if end_val > 0 else 100
            return info

    # Fallback 1: Dell firmware-attributes (dell-wmi-sysman)
    dell_attr = "/sys/class/firmware-attributes/dell-wmi-sysman/attributes"
    dell_cfg = os.path.join(dell_attr, "PrimaryBattChargeCfg", "current_value")
    dell_stop = os.path.join(dell_attr, "CustomChargeStop", "current_value")
    dell_start = os.path.join(dell_attr, "CustomChargeStart", "current_value")
    if os.path.exists(dell_cfg) and os.path.exists(dell_stop):
        paths = [p for p in (dell_cfg, dell_stop, dell_start) if os.path.exists(p)]
        mode = read_text(dell_cfg)
        stop_v = read_int(dell_stop, 80)
        info["supported"] = True
        info["backend"] = "dell_sysman"
        info["typesPath"] = dell_cfg
        info["endPath"] = dell_stop
        info["startPath"] = dell_start if os.path.exists(dell_start) else ""
        info["udevPaths"] = paths
        info["writable"] = all(os.access(p, os.W_OK) for p in paths)
        info["minLimit"] = 55
        info["activeMode"] = mode
        info["currentStart"] = read_int(dell_start, -1) if info["startPath"] else -1
        info["currentLimit"] = stop_v if mode.lower() == "custom" else 100
        return info

    # Fallback 2: Lenovo IdeaPad conservation_mode
    ideapad = glob.glob("/sys/bus/platform/drivers/ideapad_acpi/VPC*/conservation_mode")
    if ideapad:
        p = ideapad[0]
        val = read_int(p, 0)
        info["supported"] = True
        info["backend"] = "ideapad_conservation"
        info["binary"] = True
        info["endPath"] = p
        info["udevPaths"] = [p]
        info["writable"] = os.access(p, os.W_OK)
        info["presets"] = [80, 100]
        info["currentLimit"] = 80 if val == 1 else 100
        info["activeMode"] = "Conservation" if val == 1 else "Normal"
        return info

    # Fallback 3: LG Gram battery_care_limit
    lg_p = "/sys/devices/platform/lg-laptop/battery_care_limit"
    if os.path.exists(lg_p):
        val = read_int(lg_p, 100)
        info["supported"] = True
        info["backend"] = "lg_care"
        info["binary"] = True
        info["endPath"] = lg_p
        info["udevPaths"] = [lg_p]
        info["writable"] = os.access(lg_p, os.W_OK)
        info["presets"] = [80, 100]
        info["currentLimit"] = 80 if val <= 80 else 100
        return info

    # Fallback 4: Acer WMI health_mode
    acer_p = "/sys/bus/wmi/drivers/acer-wmi-battery/health_mode"
    if os.path.exists(acer_p):
        val = read_int(acer_p, 0)
        info["supported"] = True
        info["backend"] = "acer_health"
        info["binary"] = True
        info["endPath"] = acer_p
        info["udevPaths"] = [acer_p]
        info["writable"] = os.access(acer_p, os.W_OK)
        info["presets"] = [80, 100]
        info["currentLimit"] = 80 if val == 1 else 100
        info["activeMode"] = "Health" if val == 1 else "Normal"
        return info

    return info


def build_udev_command(limit_info, bat_dir):
    """Build a safe udev rule command so the user can toggle charge limits without pkexec prompts."""
    backend = limit_info.get("backend", "none")
    if backend in ("dell_sysfs", "sysfs_threshold") and bat_dir:
        bat_name = os.path.basename(bat_dir)
        attrs = ["charge_control_end_threshold"]
        if limit_info.get("startPath"):
            attrs.append("charge_control_start_threshold")
        if limit_info.get("typesPath"):
            attrs.append("charge_types")
        try:
            user_group = grp.getgrgid(os.getgid()).gr_name
        except KeyError:
            user_group = "wheel"
        chmod_bin = shutil.which("chmod") or "/usr/bin/chmod"
        chgrp_bin = shutil.which("chgrp") or "/usr/bin/chgrp"
        paths_arg = " ".join(f"/sys/class/power_supply/{bat_name}/{a}" for a in attrs)
        rule = (
            f'ACTION=="add|change", SUBSYSTEM=="power_supply", KERNEL=="{bat_name}", '
            f'RUN+="{chgrp_bin} {user_group} {paths_arg}", '
            f'RUN+="{chmod_bin} 0664 {paths_arg}"'
        )
        return (
            f"printf '%s\\n' '{rule}' | sudo tee /etc/udev/rules.d/70-battery-guard.rules && "
            f"sudo udevadm control --reload-rules && sudo udevadm trigger --subsystem-match=power_supply"
        )
    return ""


def read_battery_snapshot(bat_dir):
    if not bat_dir or not os.path.isdir(bat_dir):
        return None
    status = read_text(os.path.join(bat_dir, "status")) or "Unknown"
    capacity = read_int(os.path.join(bat_dir, "capacity"), -1)
    voltage_uv = read_int(os.path.join(bat_dir, "voltage_now"), 0)
    voltage_design_uv = read_int(os.path.join(bat_dir, "voltage_min_design"), 0) or voltage_uv
    power_uw = read_int(os.path.join(bat_dir, "power_now"), -1)
    current_ua = read_int(os.path.join(bat_dir, "current_now"), -1)

    watts = 0.0
    if power_uw >= 0:
        watts = abs(power_uw) / 1e6
    elif current_ua >= 0 and voltage_uv > 0:
        watts = (abs(current_ua) * voltage_uv) / 1e12

    energy_now = read_int(os.path.join(bat_dir, "energy_now"), -1)
    energy_full = read_int(os.path.join(bat_dir, "energy_full"), -1)
    energy_design = read_int(os.path.join(bat_dir, "energy_full_design"), -1)
    charge_now = read_int(os.path.join(bat_dir, "charge_now"), -1)
    charge_full = read_int(os.path.join(bat_dir, "charge_full"), -1)
    charge_design = read_int(os.path.join(bat_dir, "charge_full_design"), -1)

    now_wh = -1.0
    full_wh = -1.0
    design_wh = -1.0
    health_pct = -1.0

    if energy_full > 0 and energy_design > 0:
        now_wh = energy_now / 1e6 if energy_now >= 0 else -1.0
        full_wh = energy_full / 1e6
        design_wh = energy_design / 1e6
        health_pct = min(100.0, (energy_full / energy_design) * 100.0)
    elif charge_full > 0 and charge_design > 0:
        v_ref = voltage_design_uv if voltage_design_uv > 0 else 11400000
        now_wh = (charge_now * v_ref) / 1e12 if charge_now >= 0 else -1.0
        full_wh = (charge_full * v_ref) / 1e12
        design_wh = (charge_design * v_ref) / 1e12
        health_pct = min(100.0, (charge_full / charge_design) * 100.0)

    cycles = read_int(os.path.join(bat_dir, "cycle_count"), -1)
    temp_raw = read_int(os.path.join(bat_dir, "temp"), -999)
    temp_c = round(temp_raw / 10.0, 1) if temp_raw > -500 else -1.0

    manufacturer = read_text(os.path.join(bat_dir, "manufacturer"))
    model = read_text(os.path.join(bat_dir, "model_name"))
    tech = read_text(os.path.join(bat_dir, "technology"))

    return {
        "batDir": bat_dir,
        "batName": os.path.basename(bat_dir),
        "status": status,
        "capacity": capacity,
        "watts": round(watts, 2),
        "voltageV": round(voltage_uv / 1e6, 2) if voltage_uv > 0 else 0.0,
        "currentA": round(abs(current_ua) / 1e6, 2) if current_ua >= 0 else (round(watts / (voltage_uv / 1e6), 2) if voltage_uv > 0 else 0.0),
        "nowWh": round(now_wh, 1) if now_wh >= 0 else -1.0,
        "fullWh": round(full_wh, 1) if full_wh >= 0 else -1.0,
        "designWh": round(design_wh, 1) if design_wh >= 0 else -1.0,
        "healthPct": round(health_pct, 1) if health_pct >= 0 else -1.0,
        "cycles": cycles,
        "tempC": temp_c,
        "manufacturer": manufacturer,
        "model": model,
        "technology": tech,
        "hasPowerNow": os.path.exists(os.path.join(bat_dir, "power_now")),
        "hasCurrentNow": os.path.exists(os.path.join(bat_dir, "current_now")),
        "hasVoltageNow": os.path.exists(os.path.join(bat_dir, "voltage_now")),
        "hasTemp": os.path.exists(os.path.join(bat_dir, "temp")),
    }


def _write_sysfs(path, value):
    with open(path, "w", encoding="utf-8") as f:
        f.write(str(value) + "\n")


def apply_limit_direct(limit_info, limit_pct, start_gap):
    """Write validated sysfs values directly (runs either as user if writable, or under pkexec)."""
    backend = limit_info["backend"]
    lim = max(limit_info["minLimit"], min(100, int(limit_pct)))
    gap = max(5, min(30, int(start_gap)))
    start_val = max(50 if backend.startswith("dell") else 40, lim - gap)
    if start_val >= lim:
        start_val = max(40, lim - 5)

    if backend == "dell_sysfs":
        if lim >= 100:
            _write_sysfs(limit_info["typesPath"], "Standard")
        else:
            _write_sysfs(limit_info["typesPath"], "Custom")
            cur_start = read_int(limit_info["startPath"], 50) if limit_info["startPath"] else -1
            cur_end = read_int(limit_info["endPath"], 80)
            if limit_info["startPath"]:
                if lim <= cur_start:
                    _write_sysfs(limit_info["startPath"], start_val)
                    _write_sysfs(limit_info["endPath"], lim)
                elif start_val >= cur_end:
                    _write_sysfs(limit_info["endPath"], lim)
                    _write_sysfs(limit_info["startPath"], start_val)
                else:
                    _write_sysfs(limit_info["endPath"], lim)
                    _write_sysfs(limit_info["startPath"], start_val)
            else:
                _write_sysfs(limit_info["endPath"], lim)
        return

    if backend == "sysfs_threshold":
        cur_start = read_int(limit_info["startPath"], 0) if limit_info["startPath"] else -1
        cur_end = read_int(limit_info["endPath"], 100)
        if limit_info["startPath"]:
            target_start = 0 if lim >= 100 else start_val
            if lim <= cur_start:
                _write_sysfs(limit_info["startPath"], target_start)
                _write_sysfs(limit_info["endPath"], lim)
            elif target_start >= cur_end:
                _write_sysfs(limit_info["endPath"], lim)
                _write_sysfs(limit_info["startPath"], target_start)
            else:
                _write_sysfs(limit_info["endPath"], lim)
                _write_sysfs(limit_info["startPath"], target_start)
        else:
            _write_sysfs(limit_info["endPath"], lim)
        return

    if backend == "dell_sysman":
        if lim >= 100:
            _write_sysfs(limit_info["typesPath"], "Standard")
        else:
            _write_sysfs(limit_info["typesPath"], "Custom")
            if limit_info["startPath"]:
                _write_sysfs(limit_info["startPath"], start_val)
            _write_sysfs(limit_info["endPath"], lim)
        return

    if backend == "ideapad_conservation":
        _write_sysfs(limit_info["endPath"], "1" if lim < 100 else "0")
        return

    if backend == "lg_care":
        _write_sysfs(limit_info["endPath"], "80" if lim < 100 else "100")
        return

    if backend == "acer_health":
        _write_sysfs(limit_info["endPath"], "1" if lim < 100 else "0")
        return

    raise RuntimeError("Unsupported charge limit backend.")


def cmd_detect():
    bat_dir = find_laptop_battery()
    snap = read_battery_snapshot(bat_dir)
    lim = detect_charge_limit_backend(bat_dir)
    udev_cmd = build_udev_command(lim, bat_dir)
    out_json({
        "ok": True,
        "hasBattery": snap is not None,
        "battery": snap,
        "limit": lim,
        "udevCommand": udev_cmd,
        "hasPkexec": shutil.which("pkexec") is not None,
    })
    return 0


def cmd_set_limit(limit_pct, start_gap, direct=False):
    bat_dir = find_laptop_battery()
    lim = detect_charge_limit_backend(bat_dir)
    if not lim["supported"]:
        out_json({"ok": False, "code": "unsupported", "error": "Hardware charge limit is not supported on this device."})
        return 1

    # Direct write if already root, --direct flag, or sysfs files are user-writable
    if direct or os.geteuid() == 0 or lim["writable"]:
        try:
            apply_limit_direct(lim, limit_pct, start_gap)
        except OSError as e:
            out_json({"ok": False, "code": "write_failed", "error": str(e)})
            return 1
        updated = detect_charge_limit_backend(bat_dir)
        out_json({"ok": True, "limit": updated})
        return 0

    pkexec = shutil.which("pkexec")
    if not pkexec:
        out_json({"ok": False, "code": "no_pkexec", "error": "pkexec is required to change the hardware charge limit."})
        return 1

    try:
        res = subprocess.run(
            [
                pkexec,
                sys.executable,
                os.path.abspath(__file__),
                "set-limit",
                "--limit", str(int(limit_pct)),
                "--start-gap", str(int(start_gap)),
                "--direct",
            ],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            timeout=60,
        )
    except subprocess.TimeoutExpired:
        out_json({"ok": False, "code": "timeout", "error": "Authorization timed out."})
        return 1
    except Exception as e:
        out_json({"ok": False, "code": "exec_failed", "error": str(e)})
        return 1

    if res.returncode == 126 or res.returncode == 127:
        out_json({"ok": False, "code": "cancelled", "error": "Authorization cancelled."})
        return 1
    if res.returncode != 0:
        msg = (res.stdout or res.stderr or "Could not apply charge limit.").strip()
        try:
            parsed = json.loads(msg)
            if isinstance(parsed, dict) and "ok" in parsed:
                out_json(parsed)
                return 1
        except Exception:
            pass
        out_json({"ok": False, "code": "failed", "error": msg})
        return 1

    updated = detect_charge_limit_backend(bat_dir)
    out_json({"ok": True, "limit": updated})
    return 0


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("detect")
    p_lim = sub.add_parser("set-limit")
    p_lim.add_argument("--limit", type=int, required=True)
    p_lim.add_argument("--start-gap", type=int, default=10)
    p_lim.add_argument("--direct", action="store_true")

    args = parser.parse_args()
    if args.cmd == "detect":
        return cmd_detect()
    if args.cmd == "set-limit":
        return cmd_set_limit(args.limit, args.start_gap, direct=args.direct)
    return 1


if __name__ == "__main__":
    sys.exit(main())
