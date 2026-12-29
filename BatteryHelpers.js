.pragma library

function batteryGlyph(pct, charging, limitActive) {
    var p = Number(pct);
    if (isNaN(p) || p < 0) return "󰂑";
    if (charging) return "󰂄";
    if (limitActive && p >= 55) return "󱟢";
    if (p >= 95) return "󰁹";
    if (p >= 85) return "󰂂";
    if (p >= 75) return "󰂁";
    if (p >= 65) return "󰂀";
    if (p >= 55) return "󰁿";
    if (p >= 45) return "󰁾";
    if (p >= 35) return "󰁽";
    if (p >= 25) return "󰁼";
    if (p >= 15) return "󰁻";
    return "󰁺";
}

function batteryColor(theme, pct, charging, lowThreshold) {
    if (!theme) return "#89b4fa";
    var p = Number(pct);
    var low = Math.max(5, Math.min(45, Number(lowThreshold) || 20));
    if (isNaN(p) || p < 0) return theme.subtext0;
    if (charging) return theme.green;
    if (p <= Math.max(5, Math.floor(low * 0.55))) return theme.red;
    if (p <= low) return theme.peach;
    return theme.blue;
}

function healthColor(theme, pct) {
    if (!theme) return "#89b4fa";
    var p = Number(pct);
    if (isNaN(p) || p < 0) return theme.subtext0;
    if (p >= 80) return theme.green;
    if (p >= 60) return theme.blue;
    if (p >= 40) return theme.peach;
    return theme.red;
}

function wattColor(theme, watts, charging, warnWatts) {
    if (!theme) return "#cdd6f4";
    var w = Number(watts) || 0;
    var warn = Math.max(10, Number(warnWatts) || 35);
    if (charging && w > 0.4) return theme.green;
    if (w >= warn) return theme.red;
    if (w >= warn * 0.7) return theme.peach;
    return theme.text;
}

function formatWatts(watts, charging, discharging) {
    var w = Math.abs(Number(watts) || 0);
    var str = w >= 100 ? w.toFixed(0) : w.toFixed(1);
    if (charging && w >= 0.3) return "+" + str + "W";
    if (discharging && w >= 0.3) return "-" + str + "W";
    return str + "W";
}

function formatDuration(seconds, hLabel, mLabel) {
    var s = Math.floor(Number(seconds) || 0);
    if (s <= 60) return "";
    var mins = Math.round(s / 60);
    var h = Math.floor(mins / 60);
    var m = mins % 60;
    if (h > 0 && m > 0) return h + (hLabel || "h") + " " + m + (mLabel || "m");
    if (h > 0) return h + (hLabel || "h");
    return m + (mLabel || "m");
}

function parseActiveBracket(raw) {
    var s = String(raw || "").trim();
    if (!s) return "";
    var parts = s.split(/\s+/);
    for (var i = 0; i < parts.length; i++) {
        var t = parts[i];
        if (t.length > 2 && t.charAt(0) === "[" && t.charAt(t.length - 1) === "]") {
            return t.slice(1, -1);
        }
    }
    return "";
}
