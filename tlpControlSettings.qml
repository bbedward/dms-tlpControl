import QtQuick
import qs.Common
import qs.Services
import qs.Widgets
import qs.Modules.Plugins

PluginSettings {
    id: root
    pluginId: "tlpControl"

    property var pluginData: ({})
    function _reloadPluginData() {
        try {
            if (pluginService && pluginId)
                pluginData = SettingsData.getPluginSettingsForPlugin(pluginId);
        } catch (e) {
            console.warn("tlpControl settings: pluginData reload failed:", e);
        }
    }
    Connections {
        target: pluginService
        enabled: pluginService !== null
        function onPluginDataChanged(changedPluginId) {
            if (changedPluginId === root.pluginId) root._reloadPluginData();
        }
    }
    Connections {
        target: root
        function onPluginServiceChanged() { root._reloadPluginData(); }
    }
    Timer { running: true; interval: 0; onTriggered: root._reloadPluginData() }

    StyledText {
        width: parent.width
        text: "TLP Control"
        font.pixelSize: Appearance.fontSize.large
        font.weight: Font.Bold
        color: Theme.surfaceText
    }

    StyledText {
        width: parent.width
        wrapMode: Text.WordWrap
        text: "Privileged actions (setcharge, fullcharge, force ac/bat) are run via " +
              "`<sudo> -n <tlp>`. Set up passwordless sudo first — see README.md in the plugin folder for the rules."
        font.pixelSize: Appearance.fontSize.small
        color: Theme.surfaceVariantText
    }

    Column {
        width: parent.width
        spacing: Theme.spacingXS
        StyledText { text: "Sudo command"; font.pixelSize: Appearance.fontSize.normal; color: Theme.surfaceText }
        StyledText {
            text: "Default 'sudo'. Use 'doas' if you prefer doas. Plugin always passes -n."
            font.pixelSize: Appearance.fontSize.small
            color: Theme.surfaceVariantText
            wrapMode: Text.WordWrap
            width: parent.width
        }
        DankTextField {
            width: parent.width
            text: pluginData.sudoCmd ?? "sudo"
            placeholderText: "sudo"
            onEditingFinished: root.saveValue("sudoCmd", text.trim() || "sudo")
        }
    }

    Column {
        width: parent.width
        spacing: Theme.spacingXS
        StyledText { text: "tlp binary"; font.pixelSize: Appearance.fontSize.normal; color: Theme.surfaceText }
        StyledText {
            text: "Bare 'tlp' if it's on PATH for the sudo target user, or absolute path like /run/current-system/sw/bin/tlp."
            font.pixelSize: Appearance.fontSize.small
            color: Theme.surfaceVariantText
            wrapMode: Text.WordWrap
            width: parent.width
        }
        DankTextField {
            width: parent.width
            text: pluginData.tlpBin ?? "tlp"
            placeholderText: "tlp"
            onEditingFinished: root.saveValue("tlpBin", text.trim() || "tlp")
        }
    }

    //Bar pill cycle modes
    readonly property var allPillModes: ["level", "thresholds", "mode", "time", "power", "health"]
    readonly property var pillModeMeta: ({
        "level":      { label: "Battery level",       desc: "e.g. \"42%\" with a dynamic battery icon" },
        "thresholds": { label: "Charge thresholds",   desc: "e.g. \"42%  ·  70→80\"" },
        "mode":       { label: "TLP mode",            desc: "AC or BAT" },
        "time":       { label: "Time remaining",      desc: "e.g. \"3h 14m left\" (or to full)" },
        "power":      { label: "Discharge / charge",  desc: "instantaneous wattage, e.g. \"−12.4 W\"" },
        "health":     { label: "Battery health",      desc: "e.g. \"Health 99%\"" }
    })

    function _enabled() {
        const v = pluginData.enabledPillModes;
        return Array.isArray(v) && v.length > 0
            ? v
            : ["level", "thresholds", "mode", "time", "power", "health"];
    }
    function _setEnabled(arr) { root.saveValue("enabledPillModes", arr); }
    function _toggle(mode, on) {
        const cur = _enabled().slice();
        const i = cur.indexOf(mode);
        if (on && i < 0)  cur.push(mode);
        if (!on && i >= 0) cur.splice(i, 1);
        _setEnabled(cur);
    }
    function _moveUp(mode) {
        const cur = _enabled().slice();
        const i = cur.indexOf(mode);
        if (i <= 0) return;
        const t = cur[i-1]; cur[i-1] = cur[i]; cur[i] = t;
        _setEnabled(cur);
    }
    function _moveDown(mode) {
        const cur = _enabled().slice();
        const i = cur.indexOf(mode);
        if (i < 0 || i >= cur.length - 1) return;
        const t = cur[i+1]; cur[i+1] = cur[i]; cur[i] = t;
        _setEnabled(cur);
    }

    Column {
        width: parent.width
        spacing: Theme.spacingXS

        StyledText {
            text: "Bar pill display"
            font.pixelSize: Appearance.fontSize.normal
            color: Theme.surfaceText
            font.weight: Font.Medium
        }
        StyledText {
            text: "Enable the modes you want, ordered as they cycle on click. The first enabled mode is shown when DMS starts. Use ▲/▼ to reorder, the toggle to include/exclude."
            font.pixelSize: Appearance.fontSize.small
            color: Theme.surfaceVariantText
            wrapMode: Text.WordWrap
            width: parent.width
        }

        // First show enabled modes in saved order, then disabled modes appended
        Repeater {
            model: {
                const enabled = root._enabled();
                const disabled = root.allPillModes.filter(m => enabled.indexOf(m) < 0);
                return enabled.concat(disabled);
            }
            delegate: Rectangle {
                required property var modelData
                required property int index
                readonly property bool isOn: root._enabled().indexOf(modelData) >= 0
                readonly property int enabledIdx: root._enabled().indexOf(modelData)
                readonly property var meta: root.pillModeMeta[modelData] ?? ({label: modelData, desc: ""})
                width: parent.width
                height: 50
                radius: Theme.cornerRadius
                color: "transparent"
                border.width: 1
                border.color: Theme.outlineMedium

                Row {
                    anchors.fill: parent
                    anchors.margins: Theme.spacingS
                    spacing: Theme.spacingS

                    // Up/down arrows (only when enabled)
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 0
                        Rectangle {
                            width: 24; height: 16
                            color: upArea.containsMouse ? Theme.surfaceContainerHigh : "transparent"
                            radius: 2
                            opacity: parent.parent.parent.isOn && parent.parent.parent.enabledIdx > 0 ? 1.0 : 0.3
                            DankIcon { anchors.centerIn: parent; name: "keyboard_arrow_up"; size: 14; color: Theme.surfaceText }
                            MouseArea {
                                id: upArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: parent.opacity > 0.5 ? Qt.PointingHandCursor : Qt.ArrowCursor
                                enabled: parent.parent.parent.parent.isOn
                                onClicked: root._moveUp(parent.parent.parent.parent.modelData)
                            }
                        }
                        Rectangle {
                            width: 24; height: 16
                            color: downArea.containsMouse ? Theme.surfaceContainerHigh : "transparent"
                            radius: 2
                            opacity: parent.parent.parent.isOn && parent.parent.parent.enabledIdx >= 0
                                && parent.parent.parent.enabledIdx < root._enabled().length - 1 ? 1.0 : 0.3
                            DankIcon { anchors.centerIn: parent; name: "keyboard_arrow_down"; size: 14; color: Theme.surfaceText }
                            MouseArea {
                                id: downArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: parent.opacity > 0.5 ? Qt.PointingHandCursor : Qt.ArrowCursor
                                enabled: parent.parent.parent.parent.isOn
                                onClicked: root._moveDown(parent.parent.parent.parent.modelData)
                            }
                        }
                    }

                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 24 - 60 - Theme.spacingS * 3
                        StyledText {
                            text: parent.parent.parent.meta.label
                                + (parent.parent.parent.isOn ? "  (#" + (parent.parent.parent.enabledIdx + 1) + ")" : "")
                            font.pixelSize: Appearance.fontSize.small
                            font.weight: Font.Medium
                            color: Theme.surfaceText
                        }
                        StyledText {
                            text: parent.parent.parent.meta.desc
                            font.pixelSize: Appearance.fontSize.small
                            color: Theme.surfaceVariantText
                            elide: Text.ElideRight
                            width: parent.width
                        }
                    }

                    DankToggle {
                        anchors.verticalCenter: parent.verticalCenter
                        hideText: true
                        checked: parent.parent.isOn
                        onToggled: isChecked => {
                            checked = isChecked;
                            root._toggle(parent.parent.modelData, isChecked);
                        }
                    }
                }
            }
        }
    }

    DankToggle {
        width: parent.width
        text: "Verbose log"
        description: "Print sudo invocations + battery detection to journalctl --user -t dms"
        checked: pluginData.debugLog === true
        onToggled: isChecked => {
            checked = isChecked;
            root.saveValue("debugLog", isChecked);
        }
    }
}
