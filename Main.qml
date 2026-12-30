import QtQuick
import Quickshell.Io
import Quickshell.Services.UPower
import qs.sdk
import "BatteryHelpers.js" as BH

PluginMain {
    id: root

    readonly property bool canExec: !!(plugin && plugin.permissions && plugin.permissions.has("exec"))
    readonly property bool canClipboard: !!(plugin && plugin.permissions && plugin.permissions.has("clipboard") && plugin.clipboard)

    readonly property int lowThreshold: plugin ? Math.max(5, Math.min(45, Number(plugin.setting("lowThreshold", 20)) || 20)) : 20
    readonly property real warnWatts: plugin ? Math.max(10, Math.min(120, Number(plugin.setting("warnWatts", 35)) || 35)) : 35
    readonly property int startGap: plugin ? Math.max(5, Math.min(30, Number(plugin.setting("startGap", 10)) || 10)) : 10

    // Hardware discovery state
    property bool detected: false
    property string detectError: ""
    property bool hasBattery: UPower.displayDevice.ready && UPower.displayDevice.isLaptopBattery
    property string batDir: ""
    property string batName: ""
    property string modelName: ""
    property string manufacturer: ""
    property string technology: ""

    // Live telemetry (read directly via FileView + UPower without spawning subprocesses)
    property int capacity: UPower.displayDevice.ready ? Math.round(UPower.displayDevice.percentage * 100) : -1
    property string statusText: "Unknown"
    property bool isCharging: statusText === "Charging" || (UPower.displayDevice.ready && UPower.displayDevice.state === UPowerDeviceState.Charging)
    property bool isDischarging: statusText === "Discharging" || (UPower.displayDevice.ready && UPower.displayDevice.state === UPowerDeviceState.Discharging)
    property bool isFull: statusText === "Full" || statusText === "Not charging"
    property real watts: 0.0
    property real voltageV: 0.0
    property real currentA: -1.0
    property bool hasCurrentReading: false
    property real nowWh: -1.0
    property real fullWh: -1.0
    property real designWh: -1.0
    property real healthPct: -1.0
    property int cycleCount: -1
    property real tempC: -1.0
    property real timeToEmptySec: UPower.displayDevice.ready ? Number(UPower.displayDevice.timeToEmpty || 0) : 0
    property real timeToFullSec: UPower.displayDevice.ready ? Number(UPower.displayDevice.timeToFull || 0) : 0

    // Rolling wattmeter history for sparkline (last 40 samples)
    property var wattHistory: []

    // Hardware charge limit state
    property bool limitSupported: false
    property string limitBackend: "none"
    property bool limitBinary: false
    property bool limitWritable: false
    property string limitEndPath: ""
    property string limitStartPath: ""
    property string limitTypesPath: ""
    property var limitPresets: [60, 80, 90, 100]
    property int currentLimit: 100
    property int currentStart: -1
    property string activeChargeMode: ""
    property string udevCommand: ""
    property bool hasPkexec: false

    property bool limitBusy: false
    property string limitError: ""
    property bool tabOpen: false
    property bool _unloading: false

    // Sysfs capability flags discovered once at startup
    property bool _hasPowerNow: false
    property bool _hasCurrentNow: false
    property bool _hasVoltageNow: false
    property bool _hasTemp: false

    readonly property bool limitActive: limitSupported && currentLimit > 0 && currentLimit < 100

    // Native reactive Quickshell PowerProfiles integration (0 subprocesses!)
    readonly property bool hasPerformanceProfile: PowerProfiles ? !!PowerProfiles.hasPerformanceProfile : false
    readonly property string activeProfile: {
        if (!PowerProfiles) return "balanced";
        if (PowerProfiles.profile === PowerProfile.PowerSaver) return "power-saver";
        if (PowerProfiles.profile === PowerProfile.Performance) return "performance";
        return "balanced";
    }

    function _helperPath() {
        return plugin ? (plugin.path + "/battery_ctl.py") : "";
    }

    function _clearHelperState() {
        detected = false;
        batDir = "";
        batName = "";
        modelName = "";
        manufacturer = "";
        technology = "";
        voltageV = 0.0;
        currentA = -1.0;
        hasCurrentReading = false;
        nowWh = -1.0;
        fullWh = -1.0;
        designWh = -1.0;
        healthPct = -1.0;
        cycleCount = -1;
        tempC = -1.0;
        _hasPowerNow = false;
        _hasCurrentNow = false;
        _hasVoltageNow = false;
        _hasTemp = false;
        limitSupported = false;
        limitBackend = "none";
        limitEndPath = "";
        limitStartPath = "";
        limitTypesPath = "";
        udevCommand = "";
        currentLimit = 100;
    }

    function refresh() {
        if (canExec) {
            detectHardware();
        } else {
            detectError = plugin ? plugin.t("err_no_exec_detect", "Allow command execution permission to read sysfs telemetry and control the hardware charge limit.") : "Allow command execution permission to read sysfs telemetry and control the hardware charge limit.";
            if (UPower.displayDevice.ready) {
                hasBattery = UPower.displayDevice.isLaptopBattery;
                capacity = Math.round(UPower.displayDevice.percentage * 100);
                watts = Math.round(Math.abs(Number(UPower.displayDevice.changeRate || 0)) * 100) / 100;
                _pushWattSample(watts);
            }
        }
    }

    function setTabOpen(open) {
        var next = !!open;
        if (tabOpen !== next) tabOpen = next;
        if (next) {
            if (!detected && canExec) detectHardware();
            else if (canExec && batDir !== "") pollLiveSysfs();
            else refresh();
        }
    }

    function copyText(text) {
        var s = String(text || "");
        if (s !== "" && plugin && canClipboard) {
            plugin.clipboard.copy(s);
            return true;
        }
        return false;
    }

    function setPowerProfile(name) {
        if (!PowerProfiles) return;
        var p = String(name || "").toLowerCase();
        if (p === "power-saver" || p === "saver") {
            PowerProfiles.profile = PowerProfile.PowerSaver;
        } else if (p === "performance" && PowerProfiles.hasPerformanceProfile) {
            PowerProfiles.profile = PowerProfile.Performance;
        } else {
            PowerProfiles.profile = PowerProfile.Balanced;
        }
    }

    function cyclePowerProfile() {
        if (!PowerProfiles) return;
        if (activeProfile === "power-saver") setPowerProfile("balanced");
        else if (activeProfile === "balanced" && hasPerformanceProfile) setPowerProfile("performance");
        else setPowerProfile("power-saver");
    }

    function detectHardware() {
        if (!plugin || _unloading) return;
        if (!canExec) {
            _clearHelperState();
            detectError = plugin.t("err_no_exec_detect", "Allow command execution permission to read sysfs telemetry and control the hardware charge limit.");
            return;
        }
        detectError = "";
        plugin.exec(["python3", _helperPath(), "detect"], function(code, stdout) {
            if (_unloading) return;
            if (code !== 0 || !stdout) {
                detected = false;
                hasCurrentReading = false;
                currentA = -1.0;
                detectError = plugin.t("err_helper_failed", "Could not run the battery helper. Make sure python3 is installed.");
                return;
            }
            try {
                var d = JSON.parse(String(stdout).trim());
                if (!d || !d.ok) {
                    detected = false;
                    detectError = plugin.t("err_helper_failed", "Could not run the battery helper. Make sure python3 is installed.");
                    return;
                }
                detected = true;
                detectError = "";
                hasBattery = !!d.hasBattery;
                hasPkexec = !!d.hasPkexec;
                udevCommand = String(d.udevCommand || "");

                if (d.battery) {
                    var b = d.battery;
                    batDir = String(b.batDir || "");
                    batName = String(b.batName || "");
                    modelName = String(b.model || "");
                    manufacturer = String(b.manufacturer || "");
                    technology = String(b.technology || "");
                    statusText = String(b.status || "Unknown");
                    if (b.capacity >= 0) capacity = Number(b.capacity);
                    watts = Number(b.watts) || 0;
                    voltageV = Number(b.voltageV) || 0;
                    _hasPowerNow = !!b.hasPowerNow;
                    _hasCurrentNow = !!b.hasCurrentNow;
                    _hasVoltageNow = !!b.hasVoltageNow;
                    _hasTemp = !!b.hasTemp;
                    hasCurrentReading = _hasCurrentNow || (_hasPowerNow && voltageV > 0);
                    currentA = hasCurrentReading ? (Number(b.currentA) || 0) : -1.0;
                    nowWh = Number(b.nowWh);
                    fullWh = Number(b.fullWh);
                    designWh = Number(b.designWh);
                    healthPct = Number(b.healthPct);
                    cycleCount = Number(b.cycles);
                    tempC = Number(b.tempC);
                    _pushWattSample(watts);
                }
                if (d.limit) {
                    _applyLimitInfo(d.limit);
                }
            } catch (e) {
                detected = false;
                detectError = plugin.t("err_helper_failed", "Could not run the battery helper. Make sure python3 is installed.");
            }
        });
    }

    function _applyLimitInfo(l) {
        if (!l) return;
        limitSupported = !!l.supported;
        limitBackend = String(l.backend || "none");
        limitBinary = !!l.binary;
        limitWritable = !!l.writable;
        limitEndPath = String(l.endPath || "");
        limitStartPath = String(l.startPath || "");
        limitTypesPath = String(l.typesPath || "");
        if (Array.isArray(l.presets) && l.presets.length > 0) limitPresets = l.presets;
        currentLimit = Number(l.currentLimit) || 100;
        currentStart = Number(l.currentStart);
        activeChargeMode = String(l.activeMode || "");
    }

    function setChargeLimit(pct) {
        if (!plugin || !limitSupported || limitBusy || _unloading) return;
        if (!canExec) {
            limitError = plugin.t("err_no_exec", "Command execution permission is required to change the charge limit.");
            return;
        }
        var target = Math.max(50, Math.min(100, Math.round(Number(pct) || 100)));
        limitBusy = true;
        limitError = "";
        plugin.exec(
            ["python3", _helperPath(), "set-limit", "--limit", String(target), "--start-gap", String(startGap)],
            function(code, stdout) {
                if (_unloading) return;
                limitBusy = false;
                var data = null;
                try { data = JSON.parse(String(stdout || "").trim()); } catch (e) {}
                if (code !== 0 || !data || !data.ok) {
                    if (data && data.code === "cancelled") {
                        limitError = "";
                    } else {
                        limitError = (data && data.error) ? String(data.error) : plugin.t("err_limit_failed", "Could not apply charge limit.");
                    }
                    return;
                }
                limitError = "";
                if (data.limit) _applyLimitInfo(data.limit);
                pollLiveSysfs();
            }
        );
    }

    function _pushWattSample(w) {
        var val = Math.max(0, Number(w) || 0);
        var next = wattHistory.slice();
        next.push(val);
        if (next.length > 40) next = next.slice(next.length - 40);
        wattHistory = next;
    }

    function _readIntFile(fv, fallback) {
        try {
            var s = String(fv.text() || "").trim();
            if (!s) return fallback;
            var n = parseInt(s, 10);
            return isNaN(n) ? fallback : n;
        } catch (e) {
            return fallback;
        }
    }

    function _readStrFile(fv) {
        try {
            return String(fv.text() || "").trim();
        } catch (e) {
            return "";
        }
    }

    function pollLiveSysfs() {
        if (!hasBattery || batDir === "" || _unloading) return;

        fvStatus.reload();
        fvCapacity.reload();
        if (_hasVoltageNow) fvVoltage.reload();
        if (_hasPowerNow) fvPower.reload();
        if (_hasCurrentNow && !isFull) fvCurrent.reload();
        if (_hasTemp) fvTemp.reload();
        if (limitEndPath !== "") fvLimitEnd.reload();
        if (limitStartPath !== "") fvLimitStart.reload();
        if (limitTypesPath !== "") fvLimitTypes.reload();

        sysfsParseTimer.restart();
    }

    function _parseReloadedSysfs() {
        if (_unloading || batDir === "") return;

        var st = _readStrFile(fvStatus);
        if (st !== "") statusText = st;

        var cap = _readIntFile(fvCapacity, -1);
        if (cap >= 0) capacity = cap;

        var vUv = _hasVoltageNow ? _readIntFile(fvVoltage, 0) : 0;
        var pUw = _hasPowerNow ? _readIntFile(fvPower, -1) : -1;
        var cUa = (_hasCurrentNow && !isFull) ? _readIntFile(fvCurrent, -1) : (_hasCurrentNow ? 0 : -1);

        var w = 0.0;
        if (pUw >= 0) {
            w = Math.abs(pUw) / 1e6;
        } else if (cUa >= 0 && vUv > 0) {
            w = (Math.abs(cUa) * vUv) / 1e12;
        } else if (UPower.displayDevice.ready && UPower.displayDevice.changeRate > 0) {
            w = Math.abs(Number(UPower.displayDevice.changeRate));
        }

        watts = Math.round(w * 100) / 100;
        if (vUv > 0) voltageV = Math.round((vUv / 1e6) * 100) / 100;
        if (cUa >= 0) {
            currentA = Math.round((Math.abs(cUa) / 1e6) * 100) / 100;
            hasCurrentReading = true;
        } else if (_hasPowerNow && voltageV > 0) {
            currentA = Math.round((watts / voltageV) * 100) / 100;
            hasCurrentReading = true;
        } else {
            currentA = -1.0;
            hasCurrentReading = false;
        }

        if (_hasTemp) {
            var tr = _readIntFile(fvTemp, -999);
            if (tr > -500) tempC = Math.round((tr / 10.0) * 10) / 10;
        }

        if (limitSupported && limitEndPath !== "") {
            var endV = _readIntFile(fvLimitEnd, -1);
            if (limitStartPath !== "") {
                var stV = _readIntFile(fvLimitStart, -1);
                if (stV >= 0) currentStart = stV;
            }
            if (limitBackend === "dell_sysfs" && limitTypesPath !== "") {
                var activeM = BH.parseActiveBracket(_readStrFile(fvLimitTypes));
                if (activeM !== "") activeChargeMode = activeM;
                if (endV > 0) currentLimit = (activeChargeMode === "Custom") ? endV : 100;
            } else if (limitBackend === "dell_sysman" && limitTypesPath !== "") {
                var m2 = _readStrFile(fvLimitTypes);
                if (m2 !== "") activeChargeMode = m2;
                if (endV > 0) currentLimit = (activeChargeMode.toLowerCase() === "custom") ? endV : 100;
            } else if (limitBackend === "ideapad_conservation" || limitBackend === "acer_health") {
                if (endV >= 0) currentLimit = (endV === 1) ? 80 : 100;
            } else if (limitBackend === "lg_care") {
                if (endV > 0) currentLimit = (endV <= 80) ? 80 : 100;
            } else if (endV > 0) {
                currentLimit = endV;
            }
        }

        if (UPower.displayDevice.ready) {
            timeToEmptySec = Number(UPower.displayDevice.timeToEmpty || 0);
            timeToFullSec = Number(UPower.displayDevice.timeToFull || 0);
        }

        _pushWattSample(watts);
    }

    Timer {
        id: sysfsParseTimer
        interval: 40
        repeat: false
        onTriggered: root._parseReloadedSysfs()
    }

    // Lightweight sysfs FileView readers (0 subprocesses!)
    FileView { id: fvStatus; path: root.batDir !== "" ? (root.batDir + "/status") : ""; printErrors: false }
    FileView { id: fvCapacity; path: root.batDir !== "" ? (root.batDir + "/capacity") : ""; printErrors: false }
    FileView { id: fvVoltage; path: (root.batDir !== "" && root._hasVoltageNow) ? (root.batDir + "/voltage_now") : ""; printErrors: false }
    FileView { id: fvPower; path: (root.batDir !== "" && root._hasPowerNow) ? (root.batDir + "/power_now") : ""; printErrors: false }
    FileView { id: fvCurrent; path: (root.batDir !== "" && root._hasCurrentNow && !root.isFull) ? (root.batDir + "/current_now") : ""; printErrors: false }
    FileView { id: fvTemp; path: (root.batDir !== "" && root._hasTemp) ? (root.batDir + "/temp") : ""; printErrors: false }
    FileView { id: fvLimitEnd; path: root.limitEndPath; printErrors: false }
    FileView { id: fvLimitStart; path: root.limitStartPath; printErrors: false }
    FileView { id: fvLimitTypes; path: root.limitTypesPath; printErrors: false }

    // Live polling only while the Settings tab is visible (0 wakeups when closed!)
    Timer {
        interval: 1500
        repeat: true
        running: root.tabOpen && root.hasBattery && root.batDir !== "" && !root._unloading
        onTriggered: root.pollLiveSysfs()
    }

    Connections {
        target: UPower.displayDevice
        ignoreUnknownSignals: true
        function onPercentageChanged() {
            if (UPower.displayDevice.ready && root.batDir === "") {
                root.capacity = Math.round(UPower.displayDevice.percentage * 100);
            }
            if (root.tabOpen && root.batDir !== "") root.pollLiveSysfs();
        }
        function onStateChanged() {
            if (root.batDir !== "") root.pollLiveSysfs();
        }
        function onTimeToEmptyChanged() {
            if (UPower.displayDevice.ready) root.timeToEmptySec = Number(UPower.displayDevice.timeToEmpty || 0);
        }
        function onTimeToFullChanged() {
            if (UPower.displayDevice.ready) root.timeToFullSec = Number(UPower.displayDevice.timeToFull || 0);
        }
        function onChangeRateChanged() {
            if (UPower.displayDevice.ready && root.batDir === "") {
                root.watts = Math.round(Math.abs(Number(UPower.displayDevice.changeRate || 0)) * 100) / 100;
                if (root.tabOpen) root._pushWattSample(root.watts);
            }
        }
    }

    Ipc {
        function setLimit(pct): string {
            root.setChargeLimit(Number(pct));
            return "ok";
        }
        function setProfile(name): string {
            root.setPowerProfile(String(name || "balanced"));
            return "ok";
        }
        function cycleProfile(): string {
            root.cyclePowerProfile();
            return root.activeProfile;
        }
        function status(): string {
            return JSON.stringify({
                hasBattery: root.hasBattery,
                capacity: root.capacity,
                status: root.statusText,
                watts: root.watts,
                voltageV: root.voltageV,
                currentA: root.hasCurrentReading ? root.currentA : null,
                healthPct: root.healthPct,
                fullWh: root.fullWh,
                designWh: root.designWh,
                limitSupported: root.limitSupported,
                limitBackend: root.limitBackend,
                currentLimit: root.currentLimit,
                activeProfile: root.activeProfile
            });
        }
    }

    onCanExecChanged: {
        if (canExec) {
            detectHardware();
        } else {
            _clearHelperState();
            detectError = plugin ? plugin.t("err_no_exec_detect", "Allow command execution permission to read sysfs telemetry and control the hardware charge limit.") : "";
        }
    }

    onLoaded: {
        if (canExec) detectHardware();
        else detectError = plugin ? plugin.t("err_no_exec_detect", "Allow command execution permission to read sysfs telemetry and control the hardware charge limit.") : "";
    }

    onUnloading: {
        _unloading = true;
    }
}
