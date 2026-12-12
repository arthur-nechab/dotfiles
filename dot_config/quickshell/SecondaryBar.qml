import Quickshell
import Quickshell.Hyprland
import QtQuick

PanelWindow {
    id: bar

    // bound to Notifications.dnd in shell.qml
    property bool dnd: false
    // bound to Bar.qwerty and Bar.micMuted in shell.qml
    property bool qwerty: false
    property bool micMuted: false

    // kept apart from the window's own screen, whose change would loop back into visible
    readonly property var other: Quickshell.screens.find(s => s !== Theme.mainScreen) ?? null

    screen: other ?? Quickshell.screens[0]
    visible: other !== null
    color: "transparent"
    implicitHeight: 40

    anchors {
        left: true
        right: true
        top: true
    }

    // the last 7px of this screen stay black: keep the right pill clear of them
    margins {
        left: 8
        right: 15
        top: 4
        bottom: 4
    }

    // the workspace pinned to this monitor
    readonly property var ws: {
        Hyprland.focusedWorkspace;
        return Hyprland.workspaces.values.find(w => w.id === 9) ?? null;
    }

    component Pill: Rectangle {
        default property alias content: row.data

        implicitWidth: row.implicitWidth + 16
        implicitHeight: 30
        radius: 12
        color: Qt.alpha(Theme.bg, Theme.opacity)

        Behavior on color {
            ColorAnimation { duration: 300 }
        }

        Row {
            id: row
            anchors.centerIn: parent
            spacing: 8
        }
    }

    Pill {
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter

        Label {
            anchors.verticalCenter: parent.verticalCenter
            text: "9"
            color: bar.ws && bar.ws.focused ? Theme.yellow : (bar.ws && bar.ws.active ? Theme.fg : Theme.gray)
            font.pixelSize: 13
            font.bold: true
        }
    }

    Pill {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.verticalCenter: parent.verticalCenter

        Label {
            anchors.verticalCenter: parent.verticalCenter
            text: Qt.formatDateTime(Theme.now, "HH:mm")
            font.pixelSize: 15
            font.bold: true
        }
    }

    Pill {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter

        Label {
            anchors.verticalCenter: parent.verticalCenter
            visible: bar.qwerty
            text: "\u{1f1fa}\u{1f1f8}"
            font.pixelSize: 13
        }

        Label {
            anchors.verticalCenter: parent.verticalCenter
            text: bar.micMuted ? "󰍭" : "󰍬"
            color: bar.micMuted ? Theme.red : Theme.orange
            font.pixelSize: 15
            font.bold: true
        }

        Label {
            anchors.verticalCenter: parent.verticalCenter
            visible: bar.dnd
            text: "\u{f009b}"
            color: Theme.gray
            font.pixelSize: 15
        }
    }
}
