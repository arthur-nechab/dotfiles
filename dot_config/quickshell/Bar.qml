import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Bluetooth
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import Quickshell.Services.SystemTray
import Quickshell.Wayland
import Quickshell.Widgets
import QtQuick
import QtQuick.Controls

PanelWindow {
    id: bar

    signal notificationsToggle
    signal dndToggle
    signal audioToggle
    signal bluetoothToggle
    signal networkToggle
    signal clipboardToggle
    signal nightlightChanged(int temp, bool warm)
    signal mediaToggle
    signal homelabToggle

    property int nlTemp: 6500
    // bound to Notifications.dnd in shell.qml, never written here
    property bool dnd: false
    // bound to Notifications.count in shell.qml
    property int notifCount: 0
    // set by the wf-recorder probe, read by the shell
    property bool recording: false
    // true while the keyboard layout is us (Super+F12 in hyprland.lua)
    property bool qwerty: false
    // read by the mic button here and by the secondary bar
    readonly property bool micMuted: Pipewire.defaultAudioSource && Pipewire.defaultAudioSource.audio
        ? Pipewire.defaultAudioSource.audio.muted : false
    property var usbDevices: []

    screen: Theme.mainScreen
    color: "transparent"
    implicitHeight: 44

    // 5px less than the bar, so windows sit a touch closer
    exclusiveZone: 38

    // a tray menu needs the surface to be able to take input
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    anchors {
        left: true
        right: true
        top: true
    }

    // gaps_out 10 plus the 1px border: windows sit at 11 and end at 2549
    margins {
        left: 11
        right: 11
        top: 5
        bottom: 5
    }

    // ── Building blocks ──────────────────────────────────────────────────

    component Pill: Rectangle {
        default property alias content: row.data
        readonly property alias row: row

        implicitWidth: row.implicitWidth + 20
        implicitHeight: 34
        radius: 12
        color: Qt.alpha(Theme.bg, Theme.opacity)

        Behavior on color {
            ColorAnimation { duration: 300 }
        }

        Row {
            id: row
            anchors.centerIn: parent
            spacing: 4
        }
    }

    component Btn: MouseArea {
        id: btn

        property string label: ""
        property color fg: Theme.fg
        property int size: 15
        // shown under the pointer after a short rest
        property string tip: ""

        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
        implicitWidth: txt.implicitWidth + 12
        implicitHeight: 28
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onContainsMouseChanged: containsMouse && tip !== "" ? tipDelay.show(btn) : tipDelay.hide(btn)

        Rectangle {
            anchors.fill: parent
            radius: 8
            color: btn.containsMouse ? Theme.surface : "transparent"
        }

        Label {
            id: txt
            anchors.centerIn: parent
            text: btn.label
            color: btn.fg
            font.pixelSize: btn.size
            font.bold: true
        }
    }

    component Metric: Row {
        property string icon
        property string value
        property color tint

        anchors.verticalCenter: parent.verticalCenter
        spacing: 4

        Label {
            anchors.verticalCenter: parent.verticalCenter
            text: parent.icon
            color: parent.tint
            font.pixelSize: 15
            font.bold: true
        }

        Label {
            anchors.verticalCenter: parent.verticalCenter
            text: parent.value
            color: parent.tint
            font.pixelSize: 13
            font.bold: true
        }
    }

    component Sep: Text {
        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
        width: 12
        horizontalAlignment: Text.AlignHCenter
        text: "|"
        color: Qt.alpha(Theme.gray, 0.4)
        font.pixelSize: 15
        font.bold: true
    }

    // ── Tooltip ──────────────────────────────────────────────────────────

    Timer {
        id: tipDelay

        property var owner: null

        interval: 500
        onTriggered: tooltip.visible = true

        function show(item) {
            owner = item;
            restart();
        }

        function hide(item) {
            if (owner !== item)
                return;
            stop();
            owner = null;
            tooltip.visible = false;
        }
    }

    PopupWindow {
        id: tooltip

        anchor.item: tipDelay.owner
        anchor.edges: Edges.Bottom
        anchor.gravity: Edges.Bottom
        anchor.margins.top: 4
        implicitWidth: tipText.implicitWidth + 28
        implicitHeight: tipText.implicitHeight + 18
        color: "transparent"
        visible: false

        Rectangle {
            anchors.fill: parent
            radius: 8
            color: Theme.surface

            Label {
                id: tipText
                anchors.centerIn: parent
                text: tipDelay.owner ? tipDelay.owner.tip : ""
                font.family: tipDelay.owner && tipDelay.owner.monoTip ? Theme.monoFont : Theme.uiFont
                font.pixelSize: 13
                lineHeight: 1.35
            }
        }
    }

    function openTrayMenu(handle, item) {
        trayMenu.handle = handle;
        trayMenu.source = item;
        trayMenu.visible = true;
    }

    function run(cmd) {
        Quickshell.execDetached(["sh", "-c", cmd]);
    }

    function nlRun(cmd) {
        run(cmd);
        refreshTimer.restart();
    }

    // ── System readings ──────────────────────────────────────────────────

    PwObjectTracker {
        objects: [Pipewire.defaultAudioSink, Pipewire.defaultAudioSource]
    }

    Process {
        id: usbProbe

        function rerun() {
            running = false;
            running = true;
        }

        command: ["lsblk", "-J", "-o", "PATH,LABEL,SIZE,MOUNTPOINT,HOTPLUG,TYPE,FSTYPE,FSAVAIL"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const out = [];
                    const walk = d => {
                        // hotplug, not rm: a USB disk often reports rm=false
                        if (d.hotplug && d.type === "part" && d.fstype)
                            out.push(d);
                        for (const c of d.children ?? [])
                            walk(c);
                    };
                    for (const d of JSON.parse(this.text).blockdevices)
                        walk(d);
                    bar.usbDevices = out;
                } catch (e) {}
            }
        }
    }

    // one read at start, then only when udev reports a block device change;
    // a plug fires a burst of events, the timer folds them into one read
    Process {
        running: true
        command: ["udevadm", "monitor", "--udev", "--subsystem-match=block"]
        stdout: SplitParser {
            onRead: data => { if (data.startsWith("UDEV")) usbDebounce.restart(); }
        }
    }

    Timer {
        id: usbDebounce
        interval: 500
        onTriggered: usbProbe.rerun()
    }

    Component.onCompleted: usbProbe.rerun()

    Process {
        id: probes
        command: ["sh", "-c", "pgrep -x wf-recorder >/dev/null && echo rec"]
        stdout: StdioCollector {
            onStreamFinished: bar.recording = this.text.indexOf("rec") >= 0
        }
    }

    Timer {
        interval: 5000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            probes.running = false;
            probes.running = true;
        }
    }

    // one read at start, then the layout events; each keyboard reports its own
    Process {
        running: true
        command: ["sh", "-c", "hyprctl devices -j | jq -r '[.keyboards[] | select(.main) | .active_keymap] | first'"]
        stdout: StdioCollector {
            onStreamFinished: bar.qwerty = this.text.indexOf("(US)") >= 0
        }
    }

    Connections {
        target: Hyprland

        function onRawEvent(event) {
            if (event.name === "activelayout")
                bar.qwerty = event.data.endsWith(",English (US)");
        }
    }

    Process {
        id: cava
        running: media.player !== null && media.player.isPlaying
        command: ["cava", "-p", Quickshell.shellDir + "/assets/cava.conf"]
        stdout: SplitParser {
            onRead: data => {
                const v = data.split(";").filter(x => x.length > 0).map(Number);
                if (v.length === 18) cava.levels = v;
            }
        }
        property var levels: new Array(18).fill(0)

        onRunningChanged: if (!running) levels = new Array(18).fill(0)
    }

    Process {
        id: weather
        command: [Quickshell.env("HOME") + "/.config/scripts/weather"]
        stdout: StdioCollector {
            onStreamFinished: {
                const parts = this.text.trim().split("|");
                weather.value = parts[0] ?? "";
                weather.condition = parts[1] ?? "";
            }
        }
        property string value: ""
        property string condition: ""
    }

    Process {
        id: nightlight
        command: [Quickshell.env("HOME") + "/.config/scripts/nightlight"]
        stdout: StdioCollector {
            onStreamFinished: {
                const f = this.text.trim().split(" ");
                if (f.length !== 2)
                    return;
                nightlight.temp = f[0] + "K";
                nightlight.warm = f[1] === "warm";
            }
        }
        readonly property string icon: warm ? "\u{f0594}" : "\u{f05a8}"
        property string temp: ""
        property bool warm: false

        onTempChanged: {
            bar.nlTemp = parseInt(temp);
            bar.nightlightChanged(bar.nlTemp, warm);
        }

    }

    Timer {
        interval: 3600000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            weather.running = false;
            weather.running = true;
            refreshTimer.restart();
        }
    }

    // warm from 21:00 to 08:00; acts only when the window opens or closes, so a
    // manual toggle holds until the next boundary
    Timer {
        property var wanted: null

        interval: 60000
        running: nightlight.temp !== ""
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            const h = new Date().getHours();
            const want = h >= 21 || h < 8;
            if (want === wanted)
                return;
            wanted = want;
            if (nightlight.warm !== want) {
                bar.nlRun("~/.config/scripts/nightlight --toggle");
            }
        }
    }

    // ── Left ─────────────────────────────────────────────────────────────

    Pill {
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter

        Btn {
            label: "\u{f048b}"
            fg: Theme.aqua
            size: 15
            onClicked: bar.homelabToggle()
        }

        Sep {}

        MouseArea {

            id: wsArea

            anchors.verticalCenter: parent.verticalCenter
            implicitWidth: wsRow.implicitWidth
            implicitHeight: wsRow.implicitHeight

            // the band, plus any workspace that landed outside it on this screen
            readonly property var ids: {
                Hyprland.focusedWorkspace;
                const mon = Hyprland.monitorFor(bar.screen);
                const stray = Hyprland.workspaces.values
                    .filter(w => w.id > 4 && w.monitor === mon)
                    .map(w => w.id);
                return [1, 2, 3, 4].concat(stray);
            }

            function go(delta) {
                const ids = wsArea.ids;
                // this screen's workspace, not the focused one: the focus may sit on the side screen
                const at = Math.max(0, ids.indexOf(Hyprland.monitorFor(bar.screen)?.activeWorkspace?.id));
                const target = ids[Math.max(0, Math.min(ids.length - 1, at + delta))];
                const w = Hyprland.workspaces.values.find(x => x.id === target);
                if (w) w.activate();
                else Hyprland.dispatch(`hl.dsp.focus({ workspace = ${target} })`);
            }

            onWheel: wheel => go(wheel.angleDelta.y > 0 ? -1 : 1)

            Row {
                id: wsRow
                spacing: 4

                Repeater {
                    model: wsArea.ids

                    MouseArea {
                        id: ws

                        required property int modelData
                        readonly property int wsId: modelData
                        readonly property var obj: {
                            Hyprland.focusedWorkspace;
                            return Hyprland.workspaces.values.find(x => x.id === wsId) ?? null;
                        }
                        width: 22
                        height: 28
                        hoverEnabled: true
                        onClicked: obj ? obj.activate() : Hyprland.dispatch(`hl.dsp.focus({ workspace = ${wsId} })`)

                        Rectangle {
                            anchors.fill: parent
                            radius: 8
                            color: ws.containsMouse ? Theme.surface : "transparent"
                        }

                        Label {
                            anchors.centerIn: parent
                            text: ws.wsId
                            color: ws.obj && ws.obj.focused ? Theme.yellow : (ws.obj && ws.obj.active ? Theme.fg : Theme.gray)
                            font.pixelSize: 13
                            font.bold: true
                        }
                    }
                }
            }
        }

        Sep {}

        MouseArea {
            anchors.verticalCenter: parent.verticalCenter
            implicitWidth: metrics.implicitWidth
            implicitHeight: metrics.implicitHeight
            cursorShape: Qt.PointingHandCursor
            hoverEnabled: true
            acceptedButtons: Qt.RightButton
            onClicked: bar.run("ghostty -e btop")
            property bool monoTip: true
            property string tip: "CPU  " + Math.round(System.cpu.usage * 100) + "%  \u00b7  " + System.cpu.temp + "\u00b0C  \u00b7  load " + System.cpu.load
                + "\nGPU  " + System.gpu.usage + "%  \u00b7  " + System.gpu.temp + "\u00b0C  \u00b7  VRAM " + System.gpu.vramUsedGb.toFixed(1) + " / " + System.gpu.vramTotalGb.toFixed(0) + " GB"
                + (System.llm.loaded ? "  (" + System.llm.vramGb.toFixed(1) + " GB model)" : "")
                + "\nRAM  " + System.ram.usedGb.toFixed(1) + " / " + System.ram.totalGb.toFixed(0) + " GB  \u00b7  " + Math.round(System.ram.usage * 100) + "%"
            onContainsMouseChanged: containsMouse ? tipDelay.show(this) : tipDelay.hide(this)

            Row {
                id: metrics

                spacing: 12

                Metric {
                    icon: "\u{f0ee0}"
                    value: Math.round(System.cpu.usage * 100) + "%"
                    tint: Theme.green
                }

                Metric {
                    icon: System.llm.loaded ? "\u{f06a9}" : "\u{f08ae}"
                    value: System.gpu.usage + "%"
                    tint: Theme.purple
                }

                Metric {
                    icon: "\u{f035b}"
                    value: System.ram.usedGb.toFixed(1) + "G"
                    tint: Theme.blue
                }
            }
        }


        Sep {}

        MouseArea {
            id: media

            readonly property var player: {
                const l = Mpris.players.values;
                return l.find(x => x.isPlaying) ?? l[0] ?? null;
            }

            anchors.verticalCenter: parent.verticalCenter
            visible: player !== null
            implicitWidth: visible ? mediaRow.implicitWidth + 12 : 0
            implicitHeight: 28
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            property string tip: player
                ? [player.trackTitle, player.trackArtist, player.identity].filter(x => x !== "").join("  \u00b7  ")
                : ""
            onContainsMouseChanged: containsMouse && tip !== "" ? tipDelay.show(this) : tipDelay.hide(this)
            onClicked: mouse => {
                if (mouse.button === Qt.RightButton) {
                    bar.mediaToggle();
                    return;
                }
                if (player && player.canTogglePlaying)
                    player.togglePlaying();
            }
            onWheel: wheel => {
                if (!player) return;
                if (wheel.angleDelta.y > 0) {
                    if (player.canGoPrevious) player.previous();
                } else if (player.canGoNext) {
                    player.next();
                }
            }

            Rectangle {
                anchors.fill: parent
                radius: 8
                color: media.containsMouse ? Theme.surface : "transparent"
            }

            Row {
                id: mediaRow
                anchors.centerIn: parent
                spacing: 4

                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    height: 18
                    spacing: 2

                    Repeater {
                        model: 18

                        Rectangle {
                            required property int index
                            anchors.bottom: parent.bottom
                            width: 3
                            height: 2 + (cava.levels[index] / 7) * 16
                            radius: 1
                            color: Theme.orange
                        }
                    }
                }
            }
        }

        // recording in progress; a click stops it
        MouseArea {
            anchors.verticalCenter: parent.verticalCenter
            visible: bar.recording
            width: 22
            height: 28
            cursorShape: Qt.PointingHandCursor
            onClicked: bar.run("~/.config/scripts/record")

            Rectangle {
                anchors.centerIn: parent
                width: 10
                height: 10
                radius: 5
                color: Theme.red
            }
        }
    }

    // ── Center ───────────────────────────────────────────────────────────

    Pill {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter

        Btn {
            id: dateBtn
            label: Qt.formatDateTime(Theme.now, "dd MMM  HH:mm")
            fg: Theme.fg
            size: 14
            onClicked: calendar.visible = !calendar.visible
        }
    }

    CalendarPopup {
        id: calendar
        anchorItem: dateBtn
        clickScreen: bar.screen
    }

    TrayMenu {
        id: trayMenu
        anchorItem: trayMenu.source ?? dateBtn
    }

    WeatherPopup {
        id: weatherPopup
        anchorItem: weatherBtn
        clickScreen: bar.screen
    }

    UsbPopup {
        id: usbPopup
        anchorItem: usbBtn
        clickScreen: bar.screen
        devices: bar.usbDevices
        onRefresh: usbProbe.rerun()
    }

    // ── Right ────────────────────────────────────────────────────────────

    Pill {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter

        Btn {
            id: weatherBtn

            // the script already puts the glyph first; the extra spaces are the gap
            label: weather.value.replace(" ", "   ")
            fg: Theme.yellow
            visible: weather.value !== ""
            size: 14
            tip: weather.condition
            onClicked: weatherPopup.visible = !weatherPopup.visible
        }

        Sep {}

        Row {
            anchors.verticalCenter: parent.verticalCenter
            spacing: 4
            visible: SystemTray.items.values.length > 0

            Repeater {
                model: SystemTray.items

                MouseArea {
                    id: trayItem

                    required property var modelData
                    width: 29
                    height: 28
                    anchors.verticalCenter: parent.verticalCenter
                    acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
                    onClicked: mouse => {
                        if (mouse.button === Qt.RightButton) {
                            if (modelData.hasMenu)
                                bar.openTrayMenu(modelData.menu, trayItem);
                        } else if (mouse.button === Qt.LeftButton) {
                            const menuOnly = modelData.onlyMenu || modelData.id === "steam";
                            if (menuOnly && modelData.hasMenu)
                                bar.openTrayMenu(modelData.menu, trayItem);
                            else
                                modelData.activate();
                        } else {
                            modelData.secondaryActivate();
                        }
                    }

                    IconImage {
                        anchors.centerIn: parent
                        // steam hands over a 16px pixmap; implicitSize scales it like a themed icon
                        implicitSize: 18
                        source: modelData.icon
                    }
                }
            }
        }

        Sep {}

        Btn {
            label: "󰅌"
            fg: Theme.yellow
            onClicked: bar.clipboardToggle()
        }

        Btn {
            readonly property var src: Pipewire.defaultAudioSource
            readonly property bool muted: bar.micMuted

            label: muted ? "󰍭" : "󰍬"
            tip: (src ? (src.description || src.nickname || src.name) : "No input device") + (muted ? "  \u00b7  Muted" : "")
            fg: muted ? Theme.red : Theme.orange
            onClicked: if (src && src.audio) src.audio.muted = !src.audio.muted
        }

        Btn {
            readonly property var sink: Pipewire.defaultAudioSink
            readonly property real vol: sink && sink.audio ? sink.audio.volume : 0
            readonly property bool muted: sink && sink.audio ? sink.audio.muted : false

            label: muted ? "\u{f0581}" : (vol > 0.66 ? "\uf028" : (vol > 0.33 ? "\uf027" : "\uf026"))
            fg: muted ? Theme.red : Theme.purple
            tip: (sink ? (sink.description || sink.nickname || sink.name) : "No output device") + "  \u00b7  " + Math.round(vol * 100) + "%"
            onClicked: mouse => mouse.button === Qt.RightButton
                ? bar.run("pavucontrol")
                : bar.audioToggle()
            onWheel: wheel => {
                if (!sink || !sink.audio) return;
                const step = wheel.angleDelta.y > 0 ? 0.05 : -0.05;
                sink.audio.volume = Math.max(0, Math.min(1, sink.audio.volume + step));
            }
        }

        Btn {
            readonly property var adapter: Bluetooth.defaultAdapter
            readonly property var device: Bluetooth.devices.values.find(x => x.connected) ?? null

            label: !adapter || !adapter.enabled ? "󰂲" : (device ? "󰂱" : "󰂯")
            fg: Theme.aqua
            tip: !adapter || !adapter.enabled ? "Bluetooth off"
                : (device ? device.name + (device.batteryAvailable ? "  \u00b7  " + Math.round(device.battery * 100) + "%" : "") : "Not connected")
            onClicked: mouse => { if (mouse.button !== Qt.RightButton) bar.bluetoothToggle(); }
        }

        Btn {
            label: {
                if (System.netbird)
                    return "\u{f0582}";
                if (System.linkIface === "")
                    return "󰖪";
                return System.linkIface.startsWith("wl") ? "󰤨" : "󰈀";
            }
            fg: System.netbird ? Theme.aqua : Theme.blue
            tip: System.linkIface === "" ? "No network" : System.linkIface + "  \u00b7  " + System.linkIp + (System.netbird ? "  \u00b7  NetBird" : "")
            onClicked: mouse => mouse.button === Qt.RightButton
                ? bar.run("ghostty -e impala")
                : bar.networkToggle()
        }

        Btn {
            label: nightlight.icon
            fg: nightlight.warm ? Theme.purple : Theme.yellow
            tip: "Night Light  \u00b7  " + nightlight.temp
            // right click goes straight back to daylight, whatever the state
            onClicked: mouse => {
                bar.nlRun(mouse.button === Qt.RightButton
                    ? "hyprctl hyprsunset temperature 6500"
                    : "~/.config/scripts/nightlight --toggle");
            }
            onWheel: wheel => {
                const up = wheel.angleDelta.y > 0;
                bar.nlTemp = Math.max(1000, Math.min(6500, bar.nlTemp + (up ? 200 : -200)));
                bar.nightlightChanged(bar.nlTemp, bar.nlTemp <= 4500);
                bar.nlRun("~/.config/scripts/nightlight " + (up ? "--up" : "--down"));
            }
        }

        Btn {
            id: usbBtn

            label: ""
            fg: usbPopup.visible ? Theme.yellow : Theme.green
            visible: bar.usbDevices.length > 0
            onClicked: usbPopup.visible = !usbPopup.visible
        }

        Btn {
            label: "\u{1f1fa}\u{1f1f8}"
            size: 13
            visible: bar.qwerty
        }

        Sep {}

        Btn {
            label: "󰀦"
            fg: System.failedUnits > 0 ? Theme.red : Theme.yellow
            visible: System.healthText !== ""
            tip: System.healthText
        }

        Btn {
            label: (bar.dnd ? "󰂛" : "󱅫") + (bar.notifCount > 0 ? "  " + bar.notifCount : "")
            fg: bar.dnd ? Theme.gray : Theme.red
            tip: "Notifications  \u00b7  " + bar.notifCount
            onClicked: mouse => mouse.button === Qt.RightButton
                ? bar.dndToggle()
                : bar.notificationsToggle()
        }
    }

    IpcHandler {
        target: "calendar"

        function toggle(): void {
            calendar.visible = !calendar.visible;
        }
    }

    IpcHandler {
        target: "nightlight"

        function toggle(): void {
            bar.nlRun("~/.config/scripts/nightlight --toggle");
        }
    }

    // hyprsunset needs a moment before its state reflects the change
    Timer {
        id: refreshTimer
        interval: 250
        onTriggered: {
            nightlight.running = false;
            nightlight.running = true;
        }
    }
}
