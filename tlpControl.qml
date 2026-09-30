import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import qs.Widgets
import qs.Modules.Plugins

PluginComponent {
    id: root

    // Configuration
    readonly property string sudoCmd: pluginData.sudoCmd ?? "sudo"
    readonly property string tlpBin: pluginData.tlpBin ?? "tlp"
    readonly property bool debugLog: pluginData.debugLog === true
    readonly property var batteryNames: pluginData.batteryNames ?? []   // populated by detectBatteries

    // Live state
    property var batteries: []          // Array<QtObject> created via batteryStateComp
    property string tlpMode: "?"        // "AC" | "BAT" | "?"
    property bool tlpActive: false

    Component {
        id: batteryStateComp
        QtObject {
            property string name: ""
            property int capacity: -1
            property string status: ""
            property int startTh: -1
            property int stopTh: -1
            property int cycles: -1
            property real fullNow: 0
            property real fullDesign: 1
            property real energyNow: 0     // µWh
            property real powerNow: 0      // µW
            readonly property int healthPct: fullDesign > 0 ? Math.round(100 * fullNow / fullDesign) : -1
            // Time estimate in minutes; -1 if unknown / instantly Full
            readonly property int timeRemainMin: {
                if (capacity < 0 || powerNow <= 0) return -1
                if (status === "Full" || capacity >= 100) return 0
                const hours = (status === "Charging")
                    ? Math.max(0, (fullNow - energyNow)) / powerNow
                    : energyNow / powerNow
                return hours > 0 ? Math.round(hours * 60) : -1
            }
        }
    }

    readonly property var primary: batteries.length > 0 ? batteries[0] : null
    readonly property int primaryCapacity: primary ? primary.capacity : -1
    readonly property int primaryStartTh: primary ? primary.startTh : -1
    readonly property int primaryStopTh: primary ? primary.stopTh : -1
    readonly property int primaryHealthPct: primary ? primary.healthPct : -1
    readonly property int primaryCycles: primary ? primary.cycles : -1
    readonly property string primaryStatus: primary ? primary.status : ""
    readonly property bool primaryCharging: primaryStatus === "Charging"
    readonly property bool primaryFull: primaryStatus === "Full" || primaryCapacity >= 100
    readonly property int primaryTimeMin: primary ? primary.timeRemainMin : -1

    // Battery discovery
    Process {
        id: detectProc
        command: ["sh", "-c", "ls -1 /sys/class/power_supply/ 2>/dev/null | grep -E '^BAT[0-9]+$' | sort"]
        running: false
        property string buf: ""
        stdout: SplitParser { onRead: data => detectProc.buf += data + "\n" }
        onRunningChanged: {
            if (running) { buf = ""; return; }
            const names = buf.split("\n").map(l => l.trim()).filter(l => l.length > 0);
            if (names.length === 0) {
                console.warn("tlpControl: no BAT* devices detected");
                return;
            }
            if (root.debugLog) console.info("tlpControl: detected batteries: " + names.join(", "));
            const arr = names.map(n => batteryStateComp.createObject(root, { name: n }));
            root.batteries = arr;
        }
    }

    // Per-field readers
    Repeater {
        model: root.batteries
        delegate: Item {
            id: batDelegate
            required property var modelData
            readonly property var bat: modelData     // alias
            readonly property string base: "/sys/class/power_supply/" + modelData.name

            FileView { id: capView;     path: batDelegate.base + "/capacity"
                onLoaded: { const v = parseInt(text()); if (!isNaN(v)) batDelegate.bat.capacity = v;
                    if (root.debugLog) console.info("tlpControl: " + batDelegate.bat.name + " capacity=" + v); } }
            FileView { id: statView;    path: batDelegate.base + "/status"
                onLoaded: { batDelegate.bat.status = text().trim();
                    if (root.debugLog) console.info("tlpControl: " + batDelegate.bat.name + " status=" + batDelegate.bat.status); } }
            FileView { id: startView;   path: batDelegate.base + "/charge_control_start_threshold"
                onLoaded: { const v = parseInt(text()); if (!isNaN(v)) batDelegate.bat.startTh = v; } }
            FileView { id: stopView;    path: batDelegate.base + "/charge_control_end_threshold"
                onLoaded: { const v = parseInt(text()); if (!isNaN(v)) batDelegate.bat.stopTh = v; } }
            FileView { id: cycView;     path: batDelegate.base + "/cycle_count"
                onLoaded: { const v = parseInt(text()); if (!isNaN(v)) batDelegate.bat.cycles = v; } }
            FileView { id: efullView;   path: batDelegate.base + "/energy_full"
                onLoaded: { const v = parseInt(text()); if (!isNaN(v)) batDelegate.bat.fullNow = v; } }
            FileView { id: edesignView; path: batDelegate.base + "/energy_full_design"
                onLoaded: { const v = parseInt(text()); if (!isNaN(v)) batDelegate.bat.fullDesign = v; } }
            FileView { id: enowView; path: batDelegate.base + "/energy_now"
                onLoaded: { const v = parseInt(text()); if (!isNaN(v)) batDelegate.bat.energyNow = v; } }
            FileView { id: pnowView; path: batDelegate.base + "/power_now"
                onLoaded: { const v = parseInt(text()); if (!isNaN(v)) batDelegate.bat.powerNow = v; } }

            function reloadAll() {
                if (root.debugLog) console.info("tlpControl: reloadAll for " + batDelegate.bat.name);
                capView.reload(); statView.reload(); startView.reload(); stopView.reload();
                cycView.reload(); efullView.reload(); edesignView.reload();
                enowView.reload(); pnowView.reload();
            }
            Component.onCompleted: Qt.callLater(reloadAll)
            Connections {
                target: root
                function onRefreshTick() { batDelegate.reloadAll(); }
            }
        }
    }

    signal refreshTick()

    // TLP mode (last_pwr first byte: 0=AC, 1=BAT)
    FileView {
        id: lastPwrView
        path: "/run/tlp/last_pwr"
        onLoaded: {
            const t = text().trim();
            const first = t.length > 0 ? t.charAt(0) : "";
            root.tlpMode = first === "0" ? "AC" : (first === "1" ? "BAT" : "?");
            root.tlpActive = (root.tlpMode === "AC" || root.tlpMode === "BAT");
        }
    }

    // Platform profile (kernel ACPI)
    property string platformProfile: ""
    property var platformProfileChoices: []
    FileView {
        id: ppView
        path: "/sys/firmware/acpi/platform_profile"
        onLoaded: root.platformProfile = text().trim()
    }
    FileView {
        id: ppChoicesView
        path: "/sys/firmware/acpi/platform_profile_choices"
        onLoaded: root.platformProfileChoices = text().trim().split(/\s+/).filter(s => s.length > 0)
    }

    // Energy Performance Preference (EPP) - amd-pstate-epp / intel_pstate
    property string epp: ""
    property var eppChoices: []
    property int cpuCount: 0
    FileView {
        id: eppView
        path: "/sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference"
        onLoaded: root.epp = text().trim()
    }
    FileView {
        id: eppChoicesView
        path: "/sys/devices/system/cpu/cpu0/cpufreq/energy_performance_available_preferences"
        onLoaded: root.eppChoices = text().trim().split(/\s+/).filter(s => s.length > 0 && s !== "default")
    }
    Process {
        id: cpuCountProc
        command: ["sh", "-c", "ls -d /sys/devices/system/cpu/cpu[0-9]*/cpufreq 2>/dev/null | wc -l"]
        running: false
        property string buf: ""
        stdout: SplitParser { onRead: data => cpuCountProc.buf += data }
        onRunningChanged: {
            if (running) { buf = ""; return; }
            const n = parseInt(cpuCountProc.buf.trim());
            if (!isNaN(n) && n > 0) root.cpuCount = n;
        }
    }

    function setPlatformProfile(value) {
        if (root.debugLog) console.info("tlpControl: setPlatformProfile " + value);
        const cmd = "echo " + value + " | " + root.sudoCmd + " -n tee /sys/firmware/acpi/platform_profile > /dev/null";
        Quickshell.execDetached(["sh", "-c", cmd]);
        refreshKick.restart();
    }

    function setEPP(value) {
        if (root.debugLog) console.info("tlpControl: setEPP " + value + " (" + root.cpuCount + " CPUs)");
        // Loop in shell; tee per cpu. Each sudo call matches the sudoers EPP rule.
        const cmd = "for f in /sys/devices/system/cpu/cpu[0-9]*/cpufreq/energy_performance_preference; do "
                  + "echo " + value + " | " + root.sudoCmd + " -n tee \"$f\" > /dev/null; done";
        Quickshell.execDetached(["sh", "-c", cmd]);
        refreshKick.restart();
    }

    Timer {
        running: true
        repeat: true
        interval: 30000
        triggeredOnStart: true
        onTriggered: refreshAll()
    }

    function refreshAll() {
        lastPwrView.reload();
        ppView.reload();
        eppView.reload();
        ppChoicesView.reload();
        eppChoicesView.reload();
        refreshTick();
    }

    Component.onCompleted: {
        detectProc.running = true;
        cpuCountProc.running = true;
    }

    // Privileged action helpers
    function _runPriv(args, tag) {
        const cmd = [root.sudoCmd, "-n", root.tlpBin].concat(args);
        if (root.debugLog) console.info("tlpControl: " + tag + " - " + cmd.join(" "));
        Quickshell.execDetached(cmd);
        refreshKick.restart();
    }
    Timer { id: refreshKick; interval: 1500; onTriggered: root.refreshAll() }

    function fullChargeOnce(batName) {
        _runPriv(["fullcharge", batName], "fullcharge " + batName);
    }
    function setCharge(start, stop, batName) {
        _runPriv(["setcharge", String(start), String(stop), batName], "setcharge " + start + " " + stop + " " + batName);
    }
    function forceMode(mode) {
        // mode: "ac" | "bat" | "start" (start = re-detect from current power state)
        _runPriv([mode], "force " + mode);
    }

    // Bar pill: cycle through configurable display modes on click
    readonly property var allPillModes: ["level", "thresholds", "mode", "time", "power", "health"]
    readonly property var pillModeLabels: ({
        "level":      "Battery level (with dynamic icon)",
        "thresholds": "Charge thresholds (e.g. 42%  ·  70->80)",
        "mode":       "TLP mode (AC / BAT)",
        "time":       "Time remaining / time to full",
        "power":      "Discharge / charge rate (watts)",
        "health":     "Battery health (capacity vs design)"
    })
    readonly property var enabledPillModes: {
        const saved = pluginData.enabledPillModes;
        if (Array.isArray(saved) && saved.length > 0) return saved;
        return ["level", "thresholds", "mode", "time", "power", "health"];
    }
    property int pillModeIdx: 0
    readonly property string currentPillMode: enabledPillModes.length > 0
        ? enabledPillModes[pillModeIdx % enabledPillModes.length] : "level"

    // Left click -> open popout (default behaviour when pillClickAction is null AND popoutContent exists)
    // Right click -> cycle the configured pill modes
    pillClickAction: null
    pillRightClickAction: () => {
        if (root.enabledPillModes.length <= 1) return;
        root.pillModeIdx = (root.pillModeIdx + 1) % root.enabledPillModes.length;
    }

    function _batteryLevelIcon() {
        if (typeof BatteryService !== "undefined" && BatteryService.batteryAvailable) return BatteryService.getBatteryIcon();
        const c = primaryCapacity;
        if (c < 0) return "battery_unknown";
        // AC plugged in, actively charging -> charging-bolt battery at the right level
        if (primaryCharging) {
            if (c >= 95) return "battery_charging_full";
            if (c >= 85) return "battery_charging_90";
            if (c >= 75) return "battery_charging_80";
            if (c >= 60) return "battery_charging_60";
            if (c >= 45) return "battery_charging_50";
            if (c >= 25) return "battery_charging_30";
            return "battery_charging_20";
        }
        // AC plugged in, NOT actively charging (holding at threshold or full) -> plug icon
        if (acPluggedIn) return primaryFull ? "battery_charging_full" : "power";
        // On battery -> dynamic level bars
        if (c >= 95) return "battery_full";
        if (c >= 85) return "battery_6_bar";
        if (c >= 70) return "battery_5_bar";
        if (c >= 55) return "battery_4_bar";
        if (c >= 40) return "battery_3_bar";
        if (c >= 25) return "battery_2_bar";
        if (c >= 15) return "battery_1_bar";
        return "battery_alert";
    }

    function _formatTime(min) {
        if (min < 0) return "-";
        if (min === 0) return "Full";
        const h = Math.floor(min / 60);
        const m = min % 60;
        return (h > 0 ? h + "h " : "") + m + "m";
    }

    function _powerWatts() {
        if (!primary || primary.powerNow <= 0) return 0;
        return primary.powerNow / 1000000.0;
    }
    function _powerText() {
        if (typeof BatteryService !== "undefined" && BatteryService.batteryAvailable) {
            const r = BatteryService.formatPowerRate(false);
            if (r) return r.replace("-", "−").replace("W", " W");
            return BatteryService.isCharging || BatteryService.batteryLevel >= 100 ? "Full" : "0 W";
        }
        const w = _powerWatts();
        if (w <= 0) return primaryFull ? "Full" : "0 W";
        const sign = primaryCharging ? "+" : "−";
        return sign + w.toFixed(1) + " W";
    }

    readonly property bool acPluggedIn: root.tlpMode === "AC" // True when the AC adapter is plugged in (whether or not the battery is actively charging).

    function pillIcon() {
        switch (root.currentPillMode) {
            case "level":      return _batteryLevelIcon();
            case "thresholds": return _batteryLevelIcon();
            case "mode":
                // AC + actively charging -> bolt; AC + holding (at threshold) -> plug; BAT -> battery
                if (acPluggedIn && primaryCharging) return "bolt";
                if (acPluggedIn) return "power";
                return _batteryLevelIcon();
            case "time": {
                if (typeof BatteryService !== "undefined" && BatteryService.batteryAvailable)
                    return BatteryService.isCharging ? "battery_charging_full" : (BatteryService.isPluggedIn ? "power" : "schedule");
                return primaryCharging ? "battery_charging_full" : (acPluggedIn ? "power" : "schedule");
            }
            case "power": {
                if (typeof BatteryService !== "undefined" && BatteryService.batteryAvailable)
                    return BatteryService.isCharging ? "bolt" : (BatteryService.isPluggedIn ? "power" : "trending_down");
                return primaryCharging ? "bolt" : (acPluggedIn ? "power" : "trending_down");
            }
            case "health":     return "favorite";
            default:           return "battery_charging_full";
        }
    }

    function pillText() {
        if (typeof BatteryService !== "undefined" && BatteryService.batteryAvailable) {
            switch (root.currentPillMode) {
                case "level":
                    return Math.round(BatteryService.batteryLevel) + "%";
                case "mode":
                    return root.tlpMode;
                case "time": {
                    if (BatteryService.batteryLevel >= 100) return "Full";
                    const t = BatteryService.formatTimeRemaining();
                    if (!t || t === "Unknown") return Math.round(BatteryService.batteryLevel) + "%";
                    return t + (BatteryService.isCharging ? " to full" : " left");
                }
                case "power":
                    return _powerText();
                case "health":
                    return BatteryService.batteryHealth !== "N/A" ? ("Health " + BatteryService.batteryHealth) : "Health ?";
                case "thresholds":
                default: {
                    if (!primary || primaryCapacity < 0) return Math.round(BatteryService.batteryLevel) + "%  ·  ?->?";
                    const a = primaryStartTh >= 0 ? primaryStartTh : "?";
                    const b = primaryStopTh  >= 0 ? primaryStopTh  : "?";
                    return primaryCapacity + "%  ·  " + a + "->" + b;
                }
            }
        }
        if (!primary || primaryCapacity < 0) return "…";
        switch (root.currentPillMode) {
            case "level":
                return primaryCapacity + "%";
            case "mode":
                return root.tlpMode;
            case "time": {
                if (primaryFull) return "Full";
                const t = _formatTime(primaryTimeMin);
                if (t === "-") return primaryCapacity + "%";
                return t + (primaryCharging ? " to full" : " left");
            }
            case "power":
                return _powerText();
            case "health":
                return primaryHealthPct >= 0 ? ("Health " + primaryHealthPct + "%") : "Health ?";
            case "thresholds":
            default: {
                const a = primaryStartTh >= 0 ? primaryStartTh : "?";
                const b = primaryStopTh  >= 0 ? primaryStopTh  : "?";
                return primaryCapacity + "%  ·  " + a + "->" + b;
            }
        }
    }

    horizontalBarPill: Component {
        Row {
            spacing: Theme.spacingXS
            DankIcon {
                name: root.pillIcon()
                size: root.iconSize
                color: Theme.surfaceText
                anchors.verticalCenter: parent.verticalCenter
            }
            StyledText {
                text: root.pillText()
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceText
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }
    verticalBarPill: Component {
        Column {
            spacing: Theme.spacingXS
            DankIcon {
                name: root.pillIcon()
                size: root.iconSize
                color: Theme.surfaceText
                anchors.horizontalCenter: parent.horizontalCenter
            }
            StyledText {
                text: root.pillText()
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceText
                anchors.horizontalCenter: parent.horizontalCenter
            }
        }
    }

    // Control Center
    ccWidgetIcon: root.tlpMode === "AC" ? "power" : "battery_charging_full"
    ccWidgetPrimaryText: {
        if (!primary || primaryCapacity < 0) return "TLP"
        const a = primaryStartTh >= 0 ? primaryStartTh : "?"
        const b = primaryStopTh  >= 0 ? primaryStopTh  : "?"
        return primaryCapacity + "%  ·  " + a + "->" + b
    }
    ccWidgetSecondaryText: {
        const parts = []
        // AC: distinguish "AC charging" / "AC (holding)" / "BAT discharging"
        if (root.acPluggedIn) {
            parts.push(primaryCharging ? "AC charging" : (primaryFull ? "AC full" : "AC"))
        } else {
            parts.push("BAT")
        }
        if (primaryHealthPct >= 0) parts.push(primaryHealthPct + "%")
        if (root.platformProfile) parts.push(root.platformProfile)
        return parts.join("  ·  ")
    }
    ccWidgetIsToggle: false
    ccDetailHeight: 720

    Component {
        id: segmentedSelector
        Row {
            id: seg
            // host injects: choices (array), current (string), onPick (function)
            property var choices: []
            property string current: ""
            property var onPick: null
            spacing: 0
            Repeater {
                model: seg.choices
                delegate: Rectangle {
                    required property var modelData
                    required property int index
                    readonly property bool isCurrent: modelData === seg.current
                    width: 100
                    height: 30
                    radius: 0
                    color: isCurrent ? Theme.primary : "transparent"
                    border.width: 1
                    border.color: isCurrent ? Theme.primary : Theme.outlineMedium
                    StyledText {
                        anchors.centerIn: parent
                        text: modelData
                        color: parent.isCurrent ? Theme.onPrimary : Theme.surfaceText
                        font.pixelSize: Theme.fontSizeSmall
                        font.weight: parent.isCurrent ? Font.Medium : Font.Normal
                    }
                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: if (seg.onPick) seg.onPick(modelData)
                    }
                }
            }
        }
    }

    // Used by both CC tile and left-click on the bar pill
    Component {
        id: tlpDetailBody
        Column {
            width: parent ? parent.width : 360
            spacing: Theme.spacingM

            // No inline header - popout's PopoutComponent supplies its own, and the CC
            // tile already shows the mode/health in its primary/secondary text.

                // Force mode buttons (wraps if narrow)
                Flow {
                    width: parent.width
                    spacing: Theme.spacingS
                    DankButton {
                        text: "Force AC"
                        iconName: "power"
                        buttonHeight: 32
                        horizontalPadding: Theme.spacingM
                        onClicked: root.forceMode("ac")
                    }
                    DankButton {
                        text: "Force BAT"
                        iconName: "battery_full"
                        buttonHeight: 32
                        horizontalPadding: Theme.spacingM
                        onClicked: root.forceMode("bat")
                    }
                    DankButton {
                        text: "Auto"
                        iconName: "autorenew"
                        buttonHeight: 32
                        horizontalPadding: Theme.spacingM
                        onClicked: root.forceMode("start")
                    }
                }

                // Platform profile (ACPI)
                Column {
                    width: parent.width
                    spacing: Theme.spacingXS
                    visible: root.platformProfileChoices.length > 0
                    StyledText {
                        text: "Platform profile"
                        font.pixelSize: Theme.fontSizeSmall
                        font.weight: Font.Medium
                        color: Theme.surfaceText
                    }
                    StyledText {
                        text: "Current: " + (root.platformProfile || "?")
                        font.pixelSize: Theme.fontSizeSmall
                        color: Theme.surfaceVariantText
                    }
                    Flow {
                        width: parent.width
                        spacing: 4
                        Repeater {
                            model: root.platformProfileChoices
                            delegate: Rectangle {
                                required property var modelData
                                readonly property bool isCurrent: modelData === root.platformProfile
                                implicitWidth: ppLabel.implicitWidth + 16
                                width: implicitWidth
                                height: 28
                                radius: Theme.cornerRadius
                                color: isCurrent ? Theme.primary : "transparent"
                                border.width: 1
                                border.color: isCurrent ? Theme.primary : Theme.outlineMedium
                                StyledText {
                                    id: ppLabel
                                    anchors.centerIn: parent
                                    text: parent.modelData
                                    color: parent.isCurrent ? Theme.onPrimary : Theme.surfaceText
                                    font.pixelSize: Theme.fontSizeSmall
                                    font.weight: parent.isCurrent ? Font.Medium : Font.Normal
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.setPlatformProfile(parent.modelData)
                                }
                            }
                        }
                    }
                }

                // Energy Performance Preference (EPP)
                Column {
                    width: parent.width
                    spacing: Theme.spacingXS
                    visible: root.eppChoices.length > 0
                    StyledText {
                        text: "Energy performance preference"
                        font.pixelSize: Theme.fontSizeSmall
                        font.weight: Font.Medium
                        color: Theme.surfaceText
                    }
                    StyledText {
                        text: "Current: " + (root.epp || "?") + "   ·   applies to all " + root.cpuCount + " CPUs"
                        font.pixelSize: Theme.fontSizeSmall
                        color: Theme.surfaceVariantText
                        wrapMode: Text.WordWrap
                        width: parent.width
                    }
                    Flow {
                        width: parent.width
                        spacing: 4
                        Repeater {
                            model: root.eppChoices
                            delegate: Rectangle {
                                required property var modelData
                                readonly property bool isCurrent: modelData === root.epp
                                implicitWidth: eppLabel.implicitWidth + 16
                                width: implicitWidth
                                height: 28
                                radius: Theme.cornerRadius
                                color: isCurrent ? Theme.primary : "transparent"
                                border.width: 1
                                border.color: isCurrent ? Theme.primary : Theme.outlineMedium
                                StyledText {
                                    id: eppLabel
                                    anchors.centerIn: parent
                                    text: parent.modelData
                                    color: parent.isCurrent ? Theme.onPrimary : Theme.surfaceText
                                    font.pixelSize: Theme.fontSizeSmall
                                    font.weight: parent.isCurrent ? Font.Medium : Font.Normal
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.setEPP(parent.modelData)
                                }
                            }
                        }
                    }
                }

                // Per battery sections
                Repeater {
                    model: root.batteries
                    delegate: Column {
                        required property var modelData
                        readonly property bool isSole: root.batteries.length === 1
                        readonly property real watts: modelData.powerNow > 0 ? modelData.powerNow / 1000000.0 : 0
                        width: parent.width
                        spacing: Theme.spacingXS

                        StyledText {
                            text: (parent.isSole ? "" : modelData.name + "  ·  ")
                                + modelData.capacity + "%  ·  " + modelData.status
                                + (parent.watts > 0
                                    ? "  ·  " + (modelData.status === "Charging" ? "+" : "−")
                                        + parent.watts.toFixed(1) + " W"
                                    : "")
                            font.pixelSize: Theme.fontSizeSmall
                            font.weight: Font.Medium
                            color: Theme.surfaceText
                        }
                        StyledText {
                            text: "Health: " + (modelData.fullDesign > 0
                                    ? Math.round(100 * modelData.fullNow / modelData.fullDesign) + "%"
                                    : "?")
                                + "   ·   Cycles: " + (modelData.cycles >= 0 ? modelData.cycles : "?")
                                + (modelData.timeRemainMin > 0
                                    ? "   ·   " + root._formatTime(modelData.timeRemainMin)
                                        + (modelData.status === "Charging" ? " to full" : " left")
                                    : "")
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceVariantText
                        }

                        // Live threshold display + edit
                        Column {
                            width: parent.width
                            spacing: Theme.spacingXS
                            property int editStart: modelData.startTh >= 0 ? modelData.startTh : 75
                            property int editStop:  modelData.stopTh  >= 0 ? modelData.stopTh  : 80

                            StyledText { text: "Start charging at"; font.pixelSize: Theme.fontSizeSmall; color: Theme.surfaceText }
                            DankSlider {
                                width: parent.width
                                value: parent.editStart
                                minimum: 0
                                maximum: 95
                                unit: "%"
                                leftIcon: "trending_up"
                                onSliderValueChanged: v => parent.editStart = v
                                onSliderDragFinished: v => parent.editStart = v
                            }
                            StyledText { text: "Stop charging at"; font.pixelSize: Theme.fontSizeSmall; color: Theme.surfaceText }
                            DankSlider {
                                width: parent.width
                                value: parent.editStop
                                minimum: 5
                                maximum: 100
                                unit: "%"
                                leftIcon: "trending_flat"
                                onSliderValueChanged: v => parent.editStop = v
                                onSliderDragFinished: v => parent.editStop = v
                            }
                            Row {
                                spacing: Theme.spacingS
                                DankButton {
                                    text: "Apply"
                                    iconName: "save"
                                    buttonHeight: 30
                                    horizontalPadding: Theme.spacingM
                                    enabled: parent.parent.editStart < parent.parent.editStop
                                    onClicked: root.setCharge(parent.parent.editStart, parent.parent.editStop, modelData.name)
                                }
                                DankButton {
                                    text: "Full charge once"
                                    iconName: "bolt"
                                    buttonHeight: 30
                                    horizontalPadding: Theme.spacingM
                                    onClicked: root.fullChargeOnce(modelData.name)
                                }
                            }
                        }
                    }
                }
            }
        }

    ccDetailContent: Component {
        Rectangle {
            radius: Theme.cornerRadius
            color: Theme.withAlpha(Theme.surfaceContainerHigh, Theme.popupTransparency)
            Loader {
                anchors.fill: parent
                anchors.margins: Theme.spacingM
                sourceComponent: tlpDetailBody
            }
        }
    }

    popoutWidth: 420
    popoutHeight: 640
    popoutContent: Component {
        PopoutComponent {
            id: popout
            headerText: "TLP - Mode: " + root.tlpMode
            showCloseButton: true

            Loader {
                width: parent.width
                sourceComponent: tlpDetailBody
            }
        }
    }
}
