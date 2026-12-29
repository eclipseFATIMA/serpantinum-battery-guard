import QtQuick
import QtQuick.Layouts
import qs.sdk
import "BatteryHelpers.js" as BH

SettingsTab {
    id: root

    spacing: root.s(8)

    readonly property var mainObj: plugin ? plugin.main : null
    readonly property var themeObj: plugin ? plugin.theme : null
    readonly property real cardRadius: themeObj ? themeObj.borderRadius : 12

    readonly property bool hasBat: mainObj ? mainObj.hasBattery : false
    readonly property int pct: mainObj ? mainObj.capacity : -1
    readonly property bool charging: mainObj ? mainObj.isCharging : false
    readonly property bool discharging: mainObj ? mainObj.isDischarging : false
    readonly property real watts: mainObj ? mainObj.watts : 0.0
    readonly property real voltageV: mainObj ? mainObj.voltageV : 0.0
    readonly property real currentA: mainObj ? mainObj.currentA : 0.0
    readonly property real nowWh: mainObj ? mainObj.nowWh : -1.0
    readonly property real fullWh: mainObj ? mainObj.fullWh : -1.0
    readonly property real designWh: mainObj ? mainObj.designWh : -1.0
    readonly property real healthPct: mainObj ? mainObj.healthPct : -1.0
    readonly property int cycles: mainObj ? mainObj.cycleCount : -1
    readonly property real tempC: mainObj ? mainObj.tempC : -1.0
    readonly property int lowThresh: mainObj ? mainObj.lowThreshold : 20
    readonly property real warnW: mainObj ? mainObj.warnWatts : 35

    readonly property bool limitSupported: mainObj ? mainObj.limitSupported : false
    readonly property bool limitActive: mainObj ? mainObj.limitActive : false
    readonly property bool limitWritable: mainObj ? mainObj.limitWritable : false
    readonly property bool limitBusy: mainObj ? mainObj.limitBusy : false
    readonly property string limitError: mainObj ? mainObj.limitError : ""
    readonly property int curLimit: mainObj ? mainObj.currentLimit : 100
    readonly property var presets: (mainObj && mainObj.limitPresets) ? mainObj.limitPresets : [60, 80, 90, 100]
    readonly property string udevCmd: mainObj ? mainObj.udevCommand : ""

    readonly property string activeProfile: mainObj ? mainObj.activeProfile : "balanced"
    readonly property bool hasPerf: mainObj ? mainObj.hasPerformanceProfile : false

    property bool showUdevHelp: false
    property bool copiedRule: false

    function tr(key, fallback) {
        return (plugin && plugin.t) ? plugin.t(key, fallback) : fallback;
    }

    function _hardwareSubtitle() {
        if (!mainObj) return "";
        if (!root.hasBat) return root.tr("no_battery", "No laptop battery detected");
        var parts = [];
        if (mainObj.modelName) parts.push(mainObj.modelName);
        if (mainObj.manufacturer) parts.push(mainObj.manufacturer);
        if (mainObj.technology) parts.push(mainObj.technology);
        if (parts.length === 0) return root.tr("tab_subtitle", "Charge limit, real-time wattmeter, battery health and power profiles");
        return parts.join("  •  ");
    }

    function _statusSummary() {
        if (!mainObj) return "";
        var st = "";
        if (root.charging) st = root.tr("st_charging", "Charging");
        else if (root.discharging) st = root.tr("st_discharging", "Discharging");
        else if (mainObj.isFull) st = root.tr("st_full", "Full");
        else st = mainObj.statusText || "";

        var hLbl = root.tr("unit_h", "h");
        var mLbl = root.tr("unit_m", "m");
        var dur = root.charging
            ? BH.formatDuration(mainObj.timeToFullSec, hLbl, mLbl)
            : (root.discharging ? BH.formatDuration(mainObj.timeToEmptySec, hLbl, mLbl) : "");
        if (dur !== "") {
            var suffix = root.charging ? root.tr("to_full", "to full") : root.tr("left", "left");
            return st + " · " + dur + " " + suffix;
        }
        return st;
    }

    onActiveChanged: {
        if (root.mainObj) root.mainObj.setTabOpen(active);
        if (active) sparkCanvas.requestPaint();
    }
    Component.onCompleted: {
        if (root.mainObj && root.active) root.mainObj.setTabOpen(true);
    }
    Component.onDestruction: {
        if (root.mainObj) root.mainObj.setTabOpen(false);
    }

    Timer {
        id: copiedResetTimer
        interval: 1800
        repeat: false
        onTriggered: root.copiedRule = false
    }

    Connections {
        target: root.mainObj
        ignoreUnknownSignals: true
        function onWattHistoryChanged() {
            if (root.active) sparkCanvas.requestPaint();
        }
    }

    // 1. Header card
    PluginCard {
        Layout.fillWidth: true
        implicitHeight: headerRow.implicitHeight + root.s(24)
        baseColor: root.themeObj ? root.themeObj.surface0 : "#313244"

        RowLayout {
            id: headerRow
            anchors.fill: parent
            anchors.margins: root.s(12)
            spacing: root.s(12)

            Rectangle {
                width: root.s(38)
                height: root.s(38)
                radius: root.cardRadius
                color: root.themeObj ? root.themeObj.surface1 : "#45475a"

                PluginIcon {
                    anchors.centerIn: parent
                    text: "󱟢"
                    font.pixelSize: root.s(20)
                    color: root.themeObj ? root.themeObj.blue : "#89b4fa"
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: root.s(2)

                PluginText {
                    Layout.fillWidth: true
                    text: root.tr("popup_title", "Battery Guard")
                    textFormat: Text.PlainText
                    font.pixelSize: root.s(15)
                    font.bold: true
                    elide: Text.ElideRight
                }

                PluginText {
                    Layout.fillWidth: true
                    text: root._hardwareSubtitle()
                    textFormat: Text.PlainText
                    font.pixelSize: root.s(12)
                    color: root.themeObj ? root.themeObj.subtext0 : "#a6adc8"
                    wrapMode: Text.WordWrap
                }
            }

            Rectangle {
                implicitWidth: refreshRow.implicitWidth + root.s(20)
                height: root.s(32)
                radius: root.cardRadius
                color: refreshMouse.containsMouse
                    ? (root.themeObj ? root.themeObj.surface2 : "#585b70")
                    : (root.themeObj ? root.themeObj.surface1 : "#45475a")

                Row {
                    id: refreshRow
                    anchors.centerIn: parent
                    spacing: root.s(6)

                    PluginIcon {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "󰑐"
                        font.pixelSize: root.s(14)
                        color: root.themeObj ? root.themeObj.text : "#cdd6f4"
                    }

                    PluginText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.tr("refresh", "Refresh")
                        textFormat: Text.PlainText
                        font.pixelSize: root.s(12)
                        font.bold: true
                        color: root.themeObj ? root.themeObj.text : "#cdd6f4"
                    }
                }

                MouseArea {
                    id: refreshMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: if (root.mainObj) root.mainObj.refresh()
                }
            }
        }
    }

    // 2. Live Wattmeter & Sparkline Card
    PluginCard {
        visible: root.hasBat
        Layout.fillWidth: true
        implicitHeight: wattCol.implicitHeight + root.s(28)
        baseColor: root.themeObj ? root.themeObj.surface0 : "#313244"

        ColumnLayout {
            id: wattCol
            anchors.fill: parent
            anchors.margins: root.s(14)
            spacing: root.s(12)

            RowLayout {
                Layout.fillWidth: true
                spacing: root.s(12)

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: root.s(2)

                    PluginText {
                        text: root.tr("wattmeter_title", "Live Power Draw")
                        textFormat: Text.PlainText
                        font.pixelSize: root.s(11)
                        font.bold: true
                        color: root.themeObj ? root.themeObj.subtext0 : "#a6adc8"
                    }

                    PluginText {
                        text: BH.formatWatts(root.watts, root.charging, root.discharging)
                        textFormat: Text.PlainText
                        font.pixelSize: root.s(28)
                        font.bold: true
                        color: BH.wattColor(root.themeObj, root.watts, root.charging, root.warnW)
                    }

                    PluginText {
                        Layout.fillWidth: true
                        text: root._statusSummary()
                        textFormat: Text.PlainText
                        font.pixelSize: root.s(12)
                        color: root.themeObj ? root.themeObj.subtext0 : "#a6adc8"
                        elide: Text.ElideRight
                    }
                }

                ColumnLayout {
                    Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                    spacing: root.s(4)

                    Row {
                        Layout.alignment: Qt.AlignRight
                        spacing: root.s(6)

                        PluginIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            text: BH.batteryGlyph(root.pct, root.charging, root.limitActive)
                            font.pixelSize: root.s(24)
                            color: BH.batteryColor(root.themeObj, root.pct, root.charging, root.lowThresh)
                        }

                        PluginText {
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.pct >= 0 ? (root.pct + "%") : "--"
                            textFormat: Text.PlainText
                            font.pixelSize: root.s(24)
                            font.bold: true
                            color: root.themeObj ? root.themeObj.text : "#cdd6f4"
                        }
                    }

                    Rectangle {
                        visible: root.limitActive
                        Layout.alignment: Qt.AlignRight
                        implicitWidth: activeLimTxt.implicitWidth + root.s(14)
                        height: root.s(22)
                        radius: Math.min(root.s(11), root.cardRadius)
                        color: root.themeObj ? root.themeObj.surface1 : "#45475a"

                        PluginText {
                            id: activeLimTxt
                            anchors.centerIn: parent
                            text: root.curLimit + "% " + root.tr("limit_max", "max")
                            textFormat: Text.PlainText
                            font.pixelSize: root.s(11)
                            font.bold: true
                            color: root.themeObj ? root.themeObj.blue : "#89b4fa"
                        }
                    }
                }
            }

            // Sparkline graph (repaints only when wattHistory changes)
            Canvas {
                id: sparkCanvas
                Layout.fillWidth: true
                Layout.preferredHeight: root.s(72)
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
                onVisibleChanged: if (visible) requestPaint()

                onPaint: {
                    var ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);
                    if (width <= 8 || height <= 8) return;

                    var hist = (root.mainObj && root.mainObj.wattHistory) ? root.mainObj.wattHistory : [];
                    var gridCol = root.themeObj ? root.themeObj.surface1 : "#45475a";

                    // Baseline + midline
                    ctx.strokeStyle = gridCol;
                    ctx.lineWidth = 1;
                    ctx.beginPath();
                    ctx.moveTo(0, height - 1);
                    ctx.lineTo(width, height - 1);
                    ctx.moveTo(0, Math.round(height * 0.5));
                    ctx.lineTo(width, Math.round(height * 0.5));
                    ctx.stroke();

                    if (hist.length < 2) return;

                    var maxV = 5.0;
                    for (var i = 0; i < hist.length; i++) {
                        if (hist[i] > maxV) maxV = hist[i];
                    }
                    maxV *= 1.15;

                    var lineCol = BH.wattColor(root.themeObj, root.watts, root.charging, root.warnW);
                    var step = width / Math.max(1, hist.length - 1);

                    ctx.beginPath();
                    for (var j = 0; j < hist.length; j++) {
                        var x = j * step;
                        var norm = Math.max(0, Math.min(1, hist[j] / maxV));
                        var y = (height - 5) - norm * (height - 12);
                        if (j === 0) ctx.moveTo(x, y);
                        else ctx.lineTo(x, y);
                    }

                    ctx.save();
                    ctx.lineTo(width, height - 1);
                    ctx.lineTo(0, height - 1);
                    ctx.closePath();
                    ctx.globalAlpha = 0.16;
                    ctx.fillStyle = lineCol;
                    ctx.fill();
                    ctx.restore();

                    ctx.beginPath();
                    for (var k = 0; k < hist.length; k++) {
                        var x2 = k * step;
                        var norm2 = Math.max(0, Math.min(1, hist[k] / maxV));
                        var y2 = (height - 5) - norm2 * (height - 12);
                        if (k === 0) ctx.moveTo(x2, y2);
                        else ctx.lineTo(x2, y2);
                    }
                    ctx.strokeStyle = lineCol;
                    ctx.lineWidth = 2;
                    ctx.lineJoin = "round";
                    ctx.lineCap = "round";
                    ctx.stroke();
                }
            }

            // Electrical metrics tiles
            RowLayout {
                Layout.fillWidth: true
                spacing: root.s(8)

                // Voltage
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: voltCol.implicitHeight + root.s(14)
                    radius: root.cardRadius
                    color: root.themeObj ? root.themeObj.surface1 : "#45475a"

                    ColumnLayout {
                        id: voltCol
                        anchors.fill: parent
                        anchors.margins: root.s(7)
                        spacing: root.s(2)

                        PluginText {
                            Layout.alignment: Qt.AlignHCenter
                            text: root.tr("metric_voltage", "Voltage")
                            textFormat: Text.PlainText
                            font.pixelSize: root.s(10)
                            color: root.themeObj ? root.themeObj.subtext0 : "#a6adc8"
                        }

                        PluginText {
                            Layout.alignment: Qt.AlignHCenter
                            text: (root.voltageV > 0 ? root.voltageV.toFixed(2) : "--") + " V"
                            textFormat: Text.PlainText
                            font.pixelSize: root.s(13)
                            font.bold: true
                            color: root.themeObj ? root.themeObj.text : "#cdd6f4"
                        }
                    }
                }

                // Current
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: currCol.implicitHeight + root.s(14)
                    radius: root.cardRadius
                    color: root.themeObj ? root.themeObj.surface1 : "#45475a"

                    ColumnLayout {
                        id: currCol
                        anchors.fill: parent
                        anchors.margins: root.s(7)
                        spacing: root.s(2)

                        PluginText {
                            Layout.alignment: Qt.AlignHCenter
                            text: root.tr("metric_current", "Current")
                            textFormat: Text.PlainText
                            font.pixelSize: root.s(10)
                            color: root.themeObj ? root.themeObj.subtext0 : "#a6adc8"
                        }

                        PluginText {
                            Layout.alignment: Qt.AlignHCenter
                            text: root.currentA.toFixed(2) + " A"
                            textFormat: Text.PlainText
                            font.pixelSize: root.s(13)
                            font.bold: true
                            color: root.themeObj ? root.themeObj.text : "#cdd6f4"
                        }
                    }
                }

                // Remaining Wh
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: whCol.implicitHeight + root.s(14)
                    radius: root.cardRadius
                    color: root.themeObj ? root.themeObj.surface1 : "#45475a"

                    ColumnLayout {
                        id: whCol
                        anchors.fill: parent
                        anchors.margins: root.s(7)
                        spacing: root.s(2)

                        PluginText {
                            Layout.alignment: Qt.AlignHCenter
                            text: root.tr("metric_energy", "Stored")
                            textFormat: Text.PlainText
                            font.pixelSize: root.s(10)
                            color: root.themeObj ? root.themeObj.subtext0 : "#a6adc8"
                        }

                        PluginText {
                            Layout.alignment: Qt.AlignHCenter
                            text: root.nowWh >= 0 ? (root.nowWh.toFixed(1) + " Wh") : "--"
                            textFormat: Text.PlainText
                            font.pixelSize: root.s(13)
                            font.bold: true
                            color: root.themeObj ? root.themeObj.text : "#cdd6f4"
                        }
                    }
                }

                // Temperature (when sensor is present)
                Rectangle {
                    visible: root.tempC > 0
                    Layout.fillWidth: true
                    implicitHeight: tempCol.implicitHeight + root.s(14)
                    radius: root.cardRadius
                    color: root.themeObj ? root.themeObj.surface1 : "#45475a"

                    ColumnLayout {
                        id: tempCol
                        anchors.fill: parent
                        anchors.margins: root.s(7)
                        spacing: root.s(2)

                        PluginText {
                            Layout.alignment: Qt.AlignHCenter
                            text: root.tr("metric_temp", "Temp")
                            textFormat: Text.PlainText
                            font.pixelSize: root.s(10)
                            color: root.themeObj ? root.themeObj.subtext0 : "#a6adc8"
                        }

                        PluginText {
                            Layout.alignment: Qt.AlignHCenter
                            text: root.tempC.toFixed(1) + "°C"
                            textFormat: Text.PlainText
                            font.pixelSize: root.s(13)
                            font.bold: true
                            color: root.themeObj ? root.themeObj.text : "#cdd6f4"
                        }
                    }
                }
            }
        }
    }

    // 3. Battery Health & Wear Card
    PluginCard {
        visible: root.hasBat && root.healthPct >= 0
        Layout.fillWidth: true
        implicitHeight: healthCol.implicitHeight + root.s(28)
        baseColor: root.themeObj ? root.themeObj.surface0 : "#313244"

        ColumnLayout {
            id: healthCol
            anchors.fill: parent
            anchors.margins: root.s(14)
            spacing: root.s(10)

            RowLayout {
                Layout.fillWidth: true
                spacing: root.s(8)

                PluginIcon {
                    text: "󰗶"
                    font.pixelSize: root.s(16)
                    color: BH.healthColor(root.themeObj, root.healthPct)
                }

                PluginText {
                    Layout.fillWidth: true
                    text: root.tr("health_title", "Battery Health")
                    textFormat: Text.PlainText
                    font.pixelSize: root.s(13)
                    font.bold: true
                }

                PluginText {
                    text: root.healthPct.toFixed(1) + "%"
                    textFormat: Text.PlainText
                    font.pixelSize: root.s(14)
                    font.bold: true
                    color: BH.healthColor(root.themeObj, root.healthPct)
                }

                Rectangle {
                    implicitWidth: wearBadgeTxt.implicitWidth + root.s(12)
                    height: root.s(22)
                    radius: Math.min(root.s(11), root.cardRadius)
                    color: root.themeObj ? root.themeObj.surface1 : "#45475a"

                    PluginText {
                        id: wearBadgeTxt
                        anchors.centerIn: parent
                        text: Math.max(0, 100.0 - root.healthPct).toFixed(1) + "% " + root.tr("wear_lbl", "wear")
                        textFormat: Text.PlainText
                        font.pixelSize: root.s(11)
                        color: root.themeObj ? root.themeObj.subtext0 : "#a6adc8"
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: root.s(8)
                radius: root.s(4)
                color: root.themeObj ? root.themeObj.surface1 : "#45475a"

                Rectangle {
                    height: parent.height
                    width: Math.round(parent.width * Math.max(0, Math.min(1, root.healthPct / 100.0)))
                    radius: root.s(4)
                    color: BH.healthColor(root.themeObj, root.healthPct)
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: root.s(12)

                PluginText {
                    Layout.fillWidth: true
                    text: (root.fullWh > 0 && root.designWh > 0)
                        ? (root.tr("cap_full_lbl", "Full capacity") + ": " + root.fullWh.toFixed(1) + " Wh  •  "
                            + root.tr("cap_design_lbl", "Design") + ": " + root.designWh.toFixed(1) + " Wh")
                        : ""
                    textFormat: Text.PlainText
                    font.pixelSize: root.s(12)
                    color: root.themeObj ? root.themeObj.subtext0 : "#a6adc8"
                    elide: Text.ElideRight
                }

                PluginText {
                    visible: root.cycles > 0
                    text: root.tr("cycles_lbl", "Cycles") + ": " + root.cycles
                    textFormat: Text.PlainText
                    font.pixelSize: root.s(12)
                    color: root.themeObj ? root.themeObj.subtext0 : "#a6adc8"
                }
            }
        }
    }

    // 4. Charge Limit Guard Card
    PluginCard {
        visible: root.hasBat
        Layout.fillWidth: true
        implicitHeight: limitCol.implicitHeight + root.s(28)
        baseColor: root.themeObj ? root.themeObj.surface0 : "#313244"

        ColumnLayout {
            id: limitCol
            anchors.fill: parent
            anchors.margins: root.s(14)
            spacing: root.s(10)

            RowLayout {
                Layout.fillWidth: true
                spacing: root.s(8)

                PluginIcon {
                    text: root.limitActive ? "󰕥" : "󰒘"
                    font.pixelSize: root.s(16)
                    color: root.limitActive
                        ? (root.themeObj ? root.themeObj.blue : "#89b4fa")
                        : (root.themeObj ? root.themeObj.subtext0 : "#a6adc8")
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: root.s(1)

                    PluginText {
                        Layout.fillWidth: true
                        text: root.tr("limit_title", "Charge Limit")
                        textFormat: Text.PlainText
                        font.pixelSize: root.s(13)
                        font.bold: true
                    }

                    PluginText {
                        Layout.fillWidth: true
                        text: root.tr("limit_desc", "Stop charging at a hardware threshold to reduce battery wear")
                        textFormat: Text.PlainText
                        font.pixelSize: root.s(11)
                        color: root.themeObj ? root.themeObj.subtext0 : "#a6adc8"
                        wrapMode: Text.WordWrap
                    }
                }

                PluginText {
                    visible: root.limitSupported
                    text: root.limitBusy
                        ? root.tr("limit_applying", "Applying...")
                        : (root.limitActive
                            ? (root.curLimit + "% " + root.tr("limit_max", "max"))
                            : root.tr("limit_off_full", "Off (100%)"))
                    textFormat: Text.PlainText
                    font.pixelSize: root.s(12)
                    font.bold: root.limitActive
                    color: root.limitActive
                        ? (root.themeObj ? root.themeObj.blue : "#89b4fa")
                        : (root.themeObj ? root.themeObj.subtext0 : "#a6adc8")
                }
            }

            // Preset buttons
            RowLayout {
                visible: root.limitSupported
                Layout.fillWidth: true
                spacing: root.s(8)

                Repeater {
                    model: root.presets

                    Rectangle {
                        required property var modelData
                        readonly property int val: Number(modelData)
                        readonly property bool selected: root.curLimit === val

                        Layout.fillWidth: true
                        height: root.s(36)
                        radius: root.cardRadius
                        opacity: root.limitBusy ? 0.55 : 1.0
                        color: selected
                            ? (root.themeObj ? root.themeObj.blue : "#89b4fa")
                            : (presetMouse.containsMouse
                                ? (root.themeObj ? root.themeObj.surface2 : "#585b70")
                                : (root.themeObj ? root.themeObj.surface1 : "#45475a"))

                        PluginText {
                            anchors.centerIn: parent
                            text: val >= 100 ? root.tr("limit_100", "100%") : (val + "%")
                            textFormat: Text.PlainText
                            font.pixelSize: root.s(13)
                            font.bold: true
                            color: selected
                                ? (root.themeObj ? root.themeObj.base : "#1e1e2e")
                                : (root.themeObj ? root.themeObj.text : "#cdd6f4")
                        }

                        MouseArea {
                            id: presetMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: !root.limitBusy
                            cursorShape: root.limitBusy ? Qt.WaitCursor : Qt.PointingHandCursor
                            onClicked: if (root.mainObj) root.mainObj.setChargeLimit(parent.val)
                        }
                    }
                }
            }

            PluginText {
                visible: root.limitError !== ""
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: root.limitError
                textFormat: Text.PlainText
                font.pixelSize: root.s(12)
                color: root.themeObj ? root.themeObj.red : "#f38ba8"
            }

            PluginText {
                visible: !root.limitSupported
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
                text: root.tr("limit_unsupported", "Hardware charge threshold is not exposed by the kernel on this device.")
                textFormat: Text.PlainText
                font.pixelSize: root.s(12)
                color: root.themeObj ? root.themeObj.subtext0 : "#a6adc8"
            }

            // Collapsible optional udev rule helper (passwordless toggling)
            ColumnLayout {
                visible: root.limitSupported && !root.limitWritable && root.udevCmd !== ""
                Layout.fillWidth: true
                spacing: root.s(6)

                Item {
                    Layout.fillWidth: true
                    implicitHeight: udevToggleRow.implicitHeight + root.s(6)

                    RowLayout {
                        id: udevToggleRow
                        anchors.fill: parent
                        spacing: root.s(6)

                        PluginText {
                            Layout.fillWidth: true
                            text: root.tr("udev_toggle", "Switch without password prompt (udev)")
                            textFormat: Text.PlainText
                            font.pixelSize: root.s(12)
                            color: root.themeObj ? root.themeObj.subtext0 : "#a6adc8"
                            elide: Text.ElideRight
                        }

                        PluginIcon {
                            text: root.showUdevHelp ? "󰅃" : "󰅀"
                            font.pixelSize: root.s(14)
                            color: root.themeObj ? root.themeObj.subtext0 : "#a6adc8"
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.showUdevHelp = !root.showUdevHelp
                    }
                }

                Rectangle {
                    visible: root.showUdevHelp
                    Layout.fillWidth: true
                    implicitHeight: udevInner.implicitHeight + root.s(20)
                    radius: root.cardRadius
                    color: root.themeObj ? root.themeObj.surface1 : "#45475a"

                    ColumnLayout {
                        id: udevInner
                        anchors.fill: parent
                        anchors.margins: root.s(10)
                        spacing: root.s(8)

                        PluginText {
                            Layout.fillWidth: true
                            wrapMode: Text.WrapAnywhere
                            text: root.udevCmd
                            textFormat: Text.PlainText
                            font.pixelSize: root.s(11)
                            font.family: "monospace"
                            color: root.themeObj ? root.themeObj.text : "#cdd6f4"
                        }

                        Rectangle {
                            Layout.alignment: Qt.AlignRight
                            implicitWidth: copyRow.implicitWidth + root.s(18)
                            height: root.s(28)
                            radius: root.cardRadius
                            color: root.copiedRule
                                ? (root.themeObj ? root.themeObj.green : "#a6e3a1")
                                : (copyMouse.containsMouse
                                    ? (root.themeObj ? root.themeObj.surface2 : "#585b70")
                                    : (root.themeObj ? root.themeObj.base : "#1e1e2e"))

                            Row {
                                id: copyRow
                                anchors.centerIn: parent
                                spacing: root.s(5)

                                PluginIcon {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.copiedRule ? "󰄬" : "󰆏"
                                    font.pixelSize: root.s(13)
                                    color: root.copiedRule
                                        ? (root.themeObj ? root.themeObj.base : "#1e1e2e")
                                        : (root.themeObj ? root.themeObj.text : "#cdd6f4")
                                }

                                PluginText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.copiedRule
                                        ? root.tr("copied", "Copied")
                                        : root.tr("copy_cmd", "Copy command")
                                    textFormat: Text.PlainText
                                    font.pixelSize: root.s(11)
                                    font.bold: true
                                    color: root.copiedRule
                                        ? (root.themeObj ? root.themeObj.base : "#1e1e2e")
                                        : (root.themeObj ? root.themeObj.text : "#cdd6f4")
                                }
                            }

                            MouseArea {
                                id: copyMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (root.mainObj) root.mainObj.copyText(root.udevCmd);
                                    root.copiedRule = true;
                                    copiedResetTimer.restart();
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // 5. Power Profile Switcher Card
    PluginCard {
        Layout.fillWidth: true
        implicitHeight: profCol.implicitHeight + root.s(28)
        baseColor: root.themeObj ? root.themeObj.surface0 : "#313244"

        ColumnLayout {
            id: profCol
            anchors.fill: parent
            anchors.margins: root.s(14)
            spacing: root.s(10)

            RowLayout {
                Layout.fillWidth: true
                spacing: root.s(8)

                PluginIcon {
                    text: root.activeProfile === "power-saver" ? "󰌪"
                        : (root.activeProfile === "performance" ? "󰓅" : "󰑲")
                    font.pixelSize: root.s(16)
                    color: root.themeObj ? root.themeObj.blue : "#89b4fa"
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: root.s(1)

                    PluginText {
                        Layout.fillWidth: true
                        text: root.tr("profile_title", "Power Profile")
                        textFormat: Text.PlainText
                        font.pixelSize: root.s(13)
                        font.bold: true
                    }

                    PluginText {
                        Layout.fillWidth: true
                        text: root.tr("profile_desc", "Switch system performance and power-saving mode")
                        textFormat: Text.PlainText
                        font.pixelSize: root.s(11)
                        color: root.themeObj ? root.themeObj.subtext0 : "#a6adc8"
                        wrapMode: Text.WordWrap
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: root.s(8)

                // Power Saver
                Rectangle {
                    readonly property bool selected: root.activeProfile === "power-saver"
                    Layout.fillWidth: true
                    height: root.s(38)
                    radius: root.cardRadius
                    color: selected
                        ? (root.themeObj ? root.themeObj.blue : "#89b4fa")
                        : (saverMouse.containsMouse
                            ? (root.themeObj ? root.themeObj.surface2 : "#585b70")
                            : (root.themeObj ? root.themeObj.surface1 : "#45475a"))

                    Row {
                        anchors.centerIn: parent
                        spacing: root.s(6)

                        PluginIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "󰌪"
                            font.pixelSize: root.s(15)
                            color: parent.parent.selected
                                ? (root.themeObj ? root.themeObj.base : "#1e1e2e")
                                : (root.themeObj ? root.themeObj.text : "#cdd6f4")
                        }

                        PluginText {
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.tr("prof_saver", "Power Saver")
                            textFormat: Text.PlainText
                            font.pixelSize: root.s(12)
                            font.bold: true
                            color: parent.parent.selected
                                ? (root.themeObj ? root.themeObj.base : "#1e1e2e")
                                : (root.themeObj ? root.themeObj.text : "#cdd6f4")
                        }
                    }

                    MouseArea {
                        id: saverMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (root.mainObj) root.mainObj.setPowerProfile("power-saver")
                    }
                }

                // Balanced
                Rectangle {
                    readonly property bool selected: root.activeProfile === "balanced"
                    Layout.fillWidth: true
                    height: root.s(38)
                    radius: root.cardRadius
                    color: selected
                        ? (root.themeObj ? root.themeObj.blue : "#89b4fa")
                        : (balMouse.containsMouse
                            ? (root.themeObj ? root.themeObj.surface2 : "#585b70")
                            : (root.themeObj ? root.themeObj.surface1 : "#45475a"))

                    Row {
                        anchors.centerIn: parent
                        spacing: root.s(6)

                        PluginIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "󰑲"
                            font.pixelSize: root.s(15)
                            color: parent.parent.selected
                                ? (root.themeObj ? root.themeObj.base : "#1e1e2e")
                                : (root.themeObj ? root.themeObj.text : "#cdd6f4")
                        }

                        PluginText {
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.tr("prof_balanced", "Balanced")
                            textFormat: Text.PlainText
                            font.pixelSize: root.s(12)
                            font.bold: true
                            color: parent.parent.selected
                                ? (root.themeObj ? root.themeObj.base : "#1e1e2e")
                                : (root.themeObj ? root.themeObj.text : "#cdd6f4")
                        }
                    }

                    MouseArea {
                        id: balMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (root.mainObj) root.mainObj.setPowerProfile("balanced")
                    }
                }

                // Performance
                Rectangle {
                    visible: root.hasPerf
                    readonly property bool selected: root.activeProfile === "performance"
                    Layout.fillWidth: true
                    height: root.s(38)
                    radius: root.cardRadius
                    color: selected
                        ? (root.themeObj ? root.themeObj.blue : "#89b4fa")
                        : (perfMouse.containsMouse
                            ? (root.themeObj ? root.themeObj.surface2 : "#585b70")
                            : (root.themeObj ? root.themeObj.surface1 : "#45475a"))

                    Row {
                        anchors.centerIn: parent
                        spacing: root.s(6)

                        PluginIcon {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "󰓅"
                            font.pixelSize: root.s(15)
                            color: parent.parent.selected
                                ? (root.themeObj ? root.themeObj.base : "#1e1e2e")
                                : (root.themeObj ? root.themeObj.text : "#cdd6f4")
                        }

                        PluginText {
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.tr("prof_perf", "Performance")
                            textFormat: Text.PlainText
                            font.pixelSize: root.s(12)
                            font.bold: true
                            color: parent.parent.selected
                                ? (root.themeObj ? root.themeObj.base : "#1e1e2e")
                                : (root.themeObj ? root.themeObj.text : "#cdd6f4")
                        }
                    }

                    MouseArea {
                        id: perfMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (root.mainObj) root.mainObj.setPowerProfile("performance")
                    }
                }
            }
        }
    }
}
