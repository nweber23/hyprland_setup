import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Services.Mpris
import Quickshell.Services.UPower
import QtQuick
import QtQuick.Effects
import QtQuick.Layouts

// Widgets on the bare desktop: clock with weather, battery and the playing track. They sit below all windows
// (layer Bottom) and only take clicks where a widget is, so the desktop behind stays usable.
PanelWindow {
    id: win
    visible: !Popups.locked          // also without widgets: the right-click menu lives here
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.namespace: "qs-widgets"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand   // the to-do input gets keys after a click
    color: "transparent"
    mask: Region { item: desk }   // the whole bare desktop takes the right click; the widgets lie on top and keep theirs

    readonly property var player: {
        const ps = Mpris.players.values
        for (let i = 0; i < ps.length; i++) if (ps[i].isPlaying) return ps[i]
        return ps.length > 0 ? ps[0] : null
    }
    readonly property var battery: UPower.displayDevice
    readonly property int percent: Math.round(Battery.pct)
    readonly property bool charging: battery && battery.state === UPowerDeviceState.Charging

    SystemClock { id: clock; precision: SystemClock.Minutes }

    Item { id: desk; anchors.fill: parent }

    // ---- where the widgets sit: defaults, or what was dragged (stored per screen in Settings.widgetLayout) ----
    property bool editing: false
    property string dragId: ""          // the widget being dragged right now, with its live offset and scale
    property real dragDx: 0
    property real dragDy: 0
    property real dragS: 1
    readonly property var defaults: ({
        clock: { x: 56, y: 96 },
        battery: { x: 56, y: win.height - 76 - 56 },
        music: { x: 56 + 210 + 16, y: win.height - 76 - 56 },
        pomodoro: { x: win.width - 280 - 56, y: 96 },
        todo: { x: win.width - 280 - 56, y: 96 + 336 + 16 }
    })
    readonly property var widgetList: [{ id: "clock", name: "Clock" }, { id: "battery", name: "Battery" }, { id: "music", name: "Music" }, { id: "pomodoro", name: "Pomodoro" }, { id: "todo", name: "To-do" }]
    function on(id) { return Settings.widgets && Settings.widgetsHidden.indexOf(id) < 0 }
    function toggleWidget(id) {
        const h = Settings.widgetsHidden
        Settings.set("widgetsHidden", h.indexOf(id) < 0 ? h.concat([id]) : h.filter(x => x !== id))
    }
    function stored(id) { return Settings.widgetLayout[win.screen.name + ":" + id] ?? null }
    function baseX(id) { const l = stored(id); return l ? l.x : defaults[id].x }
    function baseY(id) { const l = stored(id); return l ? l.y : defaults[id].y }
    function scaleOf(id) { if (dragId === id) return dragS; const l = stored(id); return l && l.s ? l.s : 1 }
    function posX(id) { return baseX(id) + (dragId === id ? dragDx : 0) }
    function posY(id) { return baseY(id) + (dragId === id ? dragDy : 0) }
    function commit(id, x, y, s) {
        const m = Object.assign({}, Settings.widgetLayout)
        m[win.screen.name + ":" + id] = { x: Math.round(x), y: Math.round(y), s: Math.round(s * 100) / 100 }
        Settings.set("widgetLayout", m)
    }
    function resetLayout() {
        const m = {}
        for (const k in Settings.widgetLayout) if (k.indexOf(win.screen.name + ":") !== 0) m[k] = Settings.widgetLayout[k]
        Settings.set("widgetLayout", m)
    }

    // auto-hide: the launcher is open, or a window sits on this screen's active workspace
    readonly property bool covered: {
        const m = Hyprland.monitorFor(win.screen)
        if (!m || !m.activeWorkspace) return false
        return Hyprland.toplevels.values.some(t => t.workspace && t.workspace.id === m.activeWorkspace.id)
    }
    readonly property real hideAlpha: Settings.autoHideWidgets && (covered || Popups.current === "launcher") ? 0 : 1

    // ---- pomodoro (the Tools timer) ----
    Rectangle {
        id: pomoBox
        visible: win.on("pomodoro") && opacity > 0.01
        opacity: win.hideAlpha; Behavior on opacity { NumberAnimation { duration: 200 } }
        x: win.posX("pomodoro"); y: win.posY("pomodoro"); scale: win.scaleOf("pomodoro"); transformOrigin: Item.TopLeft
        width: 280; height: 336; radius: 24
        color: Qt.alpha(Theme.surface_container, 0.75)
        border.width: 1; border.color: Qt.alpha("white", 0.1)
        ColumnLayout {
            anchors { fill: parent; margins: 18 }
            spacing: 12
            Rectangle {   // Focus / Break switch: starts the 25/5 cycle, or goes back to a plain timer
                Layout.alignment: Qt.AlignHCenter; implicitWidth: 180; implicitHeight: 32; radius: 16; color: Theme.card
                ElasticPill { crossSize: parent.height; radius: 16; target: Tools.phase === "break" ? parent.width / 2 : 0; extent: parent.width / 2 }
                Row { anchors.fill: parent
                    Repeater { model: ["Focus", "Break"]
                        delegate: Text { required property string modelData; width: parent.width / 2; height: parent.height
                            horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter; textFormat: Text.PlainText; text: modelData
                            font.family: Theme.mono; font.pixelSize: 12; font.bold: true
                            color: (modelData === "Break") === (Tools.phase === "break") ? Theme.on_primary : Theme.on_surface_variant } } }
                MouseArea { anchors.fill: parent; onClicked: m => Tools.setPhase(m.x < width / 2 ? "focus" : "break") }
            }
            Item {
                Layout.alignment: Qt.AlignHCenter; Layout.preferredWidth: 150; Layout.preferredHeight: 150
                Canvas {
                    id: ring
                    anchors.fill: parent
                    property real frac: Tools.total > 0 ? Tools.left / Tools.total : 0
                    Behavior on frac { enabled: !Tools.running; NumberAnimation { duration: 300 } }
                    onFracChanged: requestPaint()
                    Connections { target: Theme; function onAccentChanged() { ring.requestPaint() } }
                    onPaint: {
                        const c = getContext("2d"); c.reset(); c.lineWidth = 8; c.lineCap = "round"
                        c.strokeStyle = Theme.cardHigh; c.beginPath(); c.arc(75, 75, 68, 0, 2 * Math.PI); c.stroke()
                        c.strokeStyle = Theme.accent; c.beginPath(); c.arc(75, 75, 68, -Math.PI / 2, -Math.PI / 2 + 2 * Math.PI * frac); c.stroke()
                    }
                }
                Column { anchors.centerIn: parent
                    Text { anchors.horizontalCenter: parent.horizontalCenter; textFormat: Text.PlainText; text: Tools.fmt(Tools.left); color: Theme.on_surface
                           font.family: Theme.mono; font.pixelSize: 30; font.bold: true }
                    Text { anchors.horizontalCenter: parent.horizontalCenter; textFormat: Text.PlainText
                           text: Tools.running ? (Tools.phase === "break" ? "breathe" : "stay with it") : "ready"
                           color: Theme.on_surface_variant; font.family: Theme.mono; font.pixelSize: 11 } }
            }
            RowLayout {
                Layout.alignment: Qt.AlignHCenter; spacing: 14
                Rectangle { implicitWidth: 40; implicitHeight: 40; radius: 20; color: rb.containsMouse ? Theme.cardHigh : Theme.card
                    Icon { anchors.centerIn: parent; name: "restart_alt"; size: 22 }
                    MouseArea { id: rb; anchors.fill: parent; hoverEnabled: true; onClicked: Tools.reset() } }
                Rectangle { implicitWidth: 56; implicitHeight: 56; radius: 28; color: Theme.accent
                    PlayIcon { anchors.centerIn: parent; playing: Tools.running; size: 30; color: Theme.on_primary }
                    MouseArea { anchors.fill: parent; onClicked: Tools.toggle() } }
                Rectangle { implicitWidth: 40; implicitHeight: 40; radius: 20; color: sb.containsMouse ? Theme.cardHigh : Theme.card
                    SkipIcon { anchors.centerIn: parent; next: true; size: 22 }
                    MouseArea { id: sb; anchors.fill: parent; hoverEnabled: true; onClicked: if (Tools.pomodoro) Tools.finish() } }
            }
            GridLayout {   // "- 25 min +"
                rows: 1
                Layout.alignment: Qt.AlignHCenter; columnSpacing: 10
                Repeater { model: [-1, 1]
                    delegate: Rectangle { required property int modelData; implicitWidth: 26; implicitHeight: 26; radius: 13
                        Layout.row: 0; Layout.column: modelData < 0 ? 0 : 2
                        color: sm.containsMouse ? Theme.cardHigh : Theme.card; opacity: Tools.running ? 0.4 : 1
                        Icon { anchors.centerIn: parent; name: modelData < 0 ? "remove" : "add"; size: 16 }
                        MouseArea { id: sm; anchors.fill: parent; hoverEnabled: true; onClicked: Tools.stepMin(modelData) } } }
                Text { Layout.row: 0; Layout.column: 1; textFormat: Text.PlainText; color: Theme.on_surface; font.family: Theme.mono; font.pixelSize: 12
                       text: (Tools.phase === "break" ? Tools.breakMin : Tools.focusMin) + " min" }
            }
            Row { Layout.alignment: Qt.AlignHCenter; spacing: 8   // four session dots
                Repeater { model: 4
                    delegate: Rectangle { required property int index; width: 8; height: 8; radius: 4
                        color: index < Tools.cycles % 4 || (Tools.cycles > 0 && Tools.cycles % 4 === 0) ? Theme.accent : Theme.cardHigh } } }
        }
    }

    // ---- to-do ----
    Rectangle {
        id: todoBox
        visible: win.on("todo") && opacity > 0.01
        opacity: win.hideAlpha; Behavior on opacity { NumberAnimation { duration: 200 } }
        x: win.posX("todo"); y: win.posY("todo"); scale: win.scaleOf("todo"); transformOrigin: Item.TopLeft
        width: 280; height: todoCol.implicitHeight + 36; radius: 24
        Behavior on height { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        color: Qt.alpha(Theme.surface_container, 0.75)
        border.width: 1; border.color: Qt.alpha("white", 0.1)
        ColumnLayout {
            id: todoCol
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 18 }
            spacing: 10
            RowLayout {
                Icon { name: "checklist"; size: 22; color: Theme.accent }
                Text { textFormat: Text.PlainText; text: "To-do"; color: Theme.on_surface; font.family: Theme.mono; font.pixelSize: 15; font.bold: true }
                Item { Layout.fillWidth: true }
                Text { textFormat: Text.PlainText; text: Todo.left + " left"; color: Theme.on_surface_variant; font.family: Theme.mono; font.pixelSize: 12 }
            }
            ListView {
                id: todoList
                Layout.fillWidth: true; Layout.preferredHeight: Math.min(260, contentHeight); visible: count > 0; clip: true; spacing: 4
                model: Todo.items
                delegate: Item {
                    required property var modelData
                    required property int index
                    width: ListView.view.width; height: 30
                    Row { anchors.verticalCenter: parent.verticalCenter; spacing: 10
                        Rectangle { width: 20; height: 20; radius: 10; color: modelData.done ? Theme.accent : "transparent"
                            border.width: 2; border.color: modelData.done ? Theme.accent : Theme.outline
                            Icon { anchors.centerIn: parent; visible: modelData.done; name: "check"; size: 14; color: Theme.on_primary } }
                        Text { width: todoCol.width - 66; elide: Text.ElideRight; textFormat: Text.PlainText; text: modelData.text
                               color: modelData.done ? Theme.outline : Theme.on_surface; font.strikeout: modelData.done
                               font.family: Theme.mono; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter } }
                    MouseArea { id: rowMa; anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.LeftButton | Qt.RightButton
                                onClicked: m => m.button === Qt.RightButton ? Todo.remove(index) : Todo.toggle(index) }   // right click deletes
                    Rectangle {   // × appears on hover
                        anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                        width: 24; height: 24; radius: 12
                        opacity: rowMa.containsMouse || xMa.containsMouse ? 1 : 0; Behavior on opacity { NumberAnimation { duration: 120 } }
                        color: xMa.containsMouse ? Theme.cardHigh : "transparent"
                        Icon { anchors.centerIn: parent; name: "close"; size: 16; color: xMa.containsMouse ? Theme.error : Theme.on_surface_variant }
                        MouseArea { id: xMa; anchors.fill: parent; hoverEnabled: true; onClicked: Todo.remove(index) }
                    }
                }
            }
            Rectangle {
                Layout.fillWidth: true; implicitHeight: 36; radius: 18; color: Theme.card
                border.width: 2; border.color: input.activeFocus ? Theme.accent : "transparent"
                Behavior on border.color { ColorAnimation { duration: 140 } }
                TextInput {
                    id: input
                    anchors { fill: parent; leftMargin: 14; rightMargin: 14 }
                    verticalAlignment: TextInput.AlignVCenter; clip: true
                    color: Theme.on_surface; font.family: Theme.mono; font.pixelSize: 12
                    onAccepted: { Todo.add(text); text = "" }
                    Text { visible: !input.text && !input.activeFocus; anchors.verticalCenter: parent.verticalCenter; textFormat: Text.PlainText
                           text: "Type a task, press Enter"; color: Theme.outline; font: input.font }
                }
            }
        }
    }

    // ---- clock + weather ----
    ColumnLayout {
        id: clockBox
        visible: win.on("clock")
        x: win.posX("clock"); y: win.posY("clock"); scale: win.scaleOf("clock"); transformOrigin: Item.TopLeft
        spacing: 0
        layer.enabled: true
        layer.effect: MultiEffect { shadowEnabled: true; shadowColor: "#99000000"; shadowBlur: 0.8; shadowVerticalOffset: 3 }
        Text { textFormat: Text.PlainText; text: Qt.formatTime(clock.date, "HH:mm"); color: "white"
               font.family: Theme.mono; font.pixelSize: 112; font.bold: true }
        Text { textFormat: Text.PlainText; text: Qt.formatDate(clock.date, "dddd, d MMMM"); color: Qt.alpha("white", 0.85)
               font.family: Theme.mono; font.pixelSize: 20 }
        RowLayout {
            visible: Weather.temp !== ""; Layout.topMargin: 6; spacing: 8
            WeatherIcon { name: Weather.icon; size: 22; color: "white" }
            Text { textFormat: Text.PlainText; text: Weather.temp + (Weather.desc !== "" ? "  ·  " + Weather.desc : ""); color: Qt.alpha("white", 0.85)
                   font.family: Theme.mono; font.pixelSize: 15 }
        }
    }

    // ---- battery ----
    Rectangle {
        id: batBox
        visible: win.on("battery")
        x: win.posX("battery"); y: win.posY("battery"); scale: win.scaleOf("battery"); transformOrigin: Item.TopLeft
        width: 210; height: 76; radius: 18
        color: Qt.alpha(Theme.surface_container, 0.75)
        border.width: 1; border.color: Qt.alpha("white", 0.1)
        RowLayout {
            anchors { fill: parent; margins: 16 }
            spacing: 12
            Icon { name: win.charging ? "battery_charging_full" : "battery_full"; size: 30; color: win.percent <= 20 && !win.charging ? Theme.error : Theme.accent }
            ColumnLayout {
                Layout.fillWidth: true; spacing: 6
                RowLayout {
                    Text { textFormat: Text.PlainText; text: win.percent + "%"; color: Theme.on_surface; font.family: Theme.mono; font.pixelSize: 20; font.bold: true }
                    Item { Layout.fillWidth: true }
                    Text { textFormat: Text.PlainText; text: win.charging ? "charging" : "battery"; color: Theme.on_surface_variant; font.family: Theme.mono; font.pixelSize: 11 }
                }
                Rectangle {
                    Layout.fillWidth: true; Layout.preferredHeight: 6; radius: 3; color: Theme.card
                    Rectangle { width: parent.width * Math.min(1, win.percent / 100); height: parent.height; radius: 3
                                color: win.percent <= 20 && !win.charging ? Theme.error : Theme.accent
                                Behavior on width { NumberAnimation { duration: 400; easing.type: Easing.OutCubic } } }
                }
            }
        }
    }

    // the bars rise out of the top of the music card
    Row {
        id: vizBox
        visible: win.on("music") && win.player !== null
        x: musicBox.x + 8 * musicBox.scale; y: musicBox.y - (height + 6) * musicBox.scale; scale: musicBox.scale; transformOrigin: Item.TopLeft
        width: musicBox.width - 16; height: 58
        spacing: 3
        opacity: Spectrum.levels.length > 0 ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 400 } }
        Repeater {
            model: 24
            delegate: Item {   // a fixed-size cell: items inside a Row cannot be anchored
                required property int index
                readonly property real v: Spectrum.levels.length > index ? Spectrum.levels[index] / 100 : 0
                width: (vizBox.width - 23 * 3) / 24; height: vizBox.height
                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width; height: Math.max(3, parent.height * parent.v)
                    radius: width / 2
                    color: Qt.alpha(Theme.accent, 0.45 + 0.55 * parent.v)
                    Behavior on height { NumberAnimation { duration: 90; easing.type: Easing.OutQuad } }
                }
            }
        }
    }

    // ---- music ----
    Rectangle {
        id: musicBox
        visible: win.on("music") && win.player !== null
        x: win.posX("music"); y: win.posY("music"); scale: win.scaleOf("music"); transformOrigin: Item.TopLeft
        width: 360; height: 76; radius: 18
        color: Qt.alpha(Theme.surface_container, 0.75)
        border.width: 1; border.color: Qt.alpha("white", 0.1)
        RowLayout {
            anchors { fill: parent; margins: 10 }
            spacing: 12
            Rectangle {
                Layout.preferredWidth: 56; Layout.preferredHeight: 56; radius: 12; color: Theme.card; clip: true
                Image { anchors.fill: parent; source: win.player ? win.player.trackArtUrl : ""; fillMode: Image.PreserveAspectCrop; asynchronous: true
                        sourceSize: Qt.size(112, 112) }
            }
            ColumnLayout {
                Layout.fillWidth: true; spacing: 2
                Text { Layout.fillWidth: true; elide: Text.ElideRight; textFormat: Text.PlainText
                       text: win.player ? win.player.trackTitle : ""; color: Theme.on_surface; font.family: Theme.mono; font.pixelSize: 13; font.bold: true }
                Text { Layout.fillWidth: true; elide: Text.ElideRight; textFormat: Text.PlainText
                       text: win.player ? win.player.trackArtist : ""; color: Theme.on_surface_variant; font.family: Theme.mono; font.pixelSize: 11 }
            }
            Repeater {
                model: [{ i: "skip_previous", a: 0 }, { i: "play", a: 1 }, { i: "skip_next", a: 2 }]
                delegate: Rectangle {
                    required property var modelData
                    Layout.preferredWidth: 34; Layout.preferredHeight: 34; radius: 17
                    color: bm.containsMouse ? Theme.cardHigh : "transparent"
                    PlayIcon { visible: modelData.a === 1; anchors.centerIn: parent; size: 22; playing: win.player !== null && win.player.isPlaying }
                    SkipIcon { visible: modelData.a !== 1; anchors.centerIn: parent; size: 22; next: modelData.a === 2 }
                    MouseArea { id: bm; anchors.fill: parent; hoverEnabled: true
                                onClicked: { if (!win.player) return; if (modelData.a === 0) win.player.previous(); else if (modelData.a === 1) win.player.togglePlaying(); else win.player.next() } }
                }
            }
        }
    }

    // ---- edit mode: drag a widget to move it, scroll over it to resize it ----
    Repeater {
        model: win.editing ? [{ id: "clock", item: clockBox }, { id: "battery", item: batBox }, { id: "music", item: musicBox }, { id: "pomodoro", item: pomoBox }, { id: "todo", item: todoBox }] : []
        delegate: Rectangle {
            required property var modelData
            readonly property var it: modelData.item
            visible: it.visible
            x: it.x; y: it.y; width: it.width * it.scale; height: it.height * it.scale
            z: 30; radius: 14; color: Qt.alpha(Theme.accent, ma.pressed ? 0.18 : 0.08)
            border.width: 2; border.color: Theme.accent
            MouseArea {
                id: ma
                anchors.fill: parent
                cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                property real sx: 0
                property real sy: 0
                onPressed: mouse => { const g = mapToItem(null, mouse.x, mouse.y); sx = g.x; sy = g.y
                                      win.dragId = modelData.id; win.dragDx = 0; win.dragDy = 0; win.dragS = win.scaleOf(modelData.id) }
                onPositionChanged: mouse => { if (!pressed) return; const g = mapToItem(null, mouse.x, mouse.y); win.dragDx = g.x - sx; win.dragDy = g.y - sy }
                onReleased: { const id = modelData.id; win.commit(id, win.baseX(id) + win.dragDx, win.baseY(id) + win.dragDy, win.dragS); win.dragId = "" }
                onWheel: wheel => {
                    const id = modelData.id, s = Math.max(0.6, Math.min(2.2, win.scaleOf(id) + (wheel.angleDelta.y > 0 ? 0.1 : -0.1)))
                    if (win.dragId === id) win.dragS = s; else win.commit(id, win.baseX(id), win.baseY(id), s)
                }
            }
        }
    }
    Rectangle {   // the strip at the bottom while editing
        visible: win.editing
        z: 40
        anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 40 }
        width: strip.implicitWidth + 28; height: 48; radius: 24
        color: Qt.alpha(Theme.surface_container, 0.92); border.width: 1; border.color: Qt.alpha(Theme.outline_variant, 0.7)
        RowLayout {
            id: strip
            anchors.centerIn: parent; spacing: 14
            Text { textFormat: Text.PlainText; text: "Drag to move  ·  scroll to resize  ·"; color: Theme.on_surface_variant; font.family: Theme.mono; font.pixelSize: 12 }
            Repeater { model: win.widgetList
                delegate: Rectangle { required property var modelData
                    readonly property bool shown: Settings.widgetsHidden.indexOf(modelData.id) < 0
                    implicitWidth: cl.implicitWidth + 24; implicitHeight: 30; radius: 15
                    color: shown ? Theme.accent : (cm.containsMouse ? Theme.cardHigh : Theme.card)
                    Text { id: cl; anchors.centerIn: parent; textFormat: Text.PlainText; text: (parent.shown ? "✓ " : "+ ") + modelData.name
                           color: parent.shown ? Theme.on_primary : Theme.on_surface; font.family: Theme.mono; font.pixelSize: 12 }
                    MouseArea { id: cm; anchors.fill: parent; hoverEnabled: true; onClicked: win.toggleWidget(modelData.id) } } }
            Rectangle { implicitWidth: rl.implicitWidth + 24; implicitHeight: 30; radius: 15; color: rm.containsMouse ? Theme.cardHigh : Theme.card
                Text { id: rl; anchors.centerIn: parent; textFormat: Text.PlainText; text: "Reset"; color: Theme.on_surface; font.family: Theme.mono; font.pixelSize: 12 }
                MouseArea { id: rm; anchors.fill: parent; hoverEnabled: true; onClicked: win.resetLayout() } }
            Rectangle { implicitWidth: dl.implicitWidth + 24; implicitHeight: 30; radius: 15; color: Theme.primary
                Text { id: dl; anchors.centerIn: parent; textFormat: Text.PlainText; text: "Done"; color: Theme.on_primary; font.family: Theme.mono; font.pixelSize: 12; font.bold: true }
                MouseArea { anchors.fill: parent; onClicked: win.editing = false } }
        }
    }

    // ---- right-click menu on the bare desktop ----
    property real menuX: 0
    property real menuY: 0
    property bool menuOpen: false
    readonly property var menuItems: [
        { icon: "wallpaper", text: "Change wallpaper", run: () => Popups.toggle("wallpaper", win.screen.name, win.menuX) },
        { icon: "shuffle", text: "Random wallpaper", run: () => Quickshell.execDetached(["sh", "-c",
              'f=$(find "$HOME/Pictures/Wallpapers" -maxdepth 1 -type f \\( -iname "*.jpg" -o -iname "*.jpeg" -o -iname "*.png" -o -iname "*.webp" \\) | shuf -n 1); [ -n "$f" ] && exec set-wallpaper "$f"']) },
        { sep: true },
        { icon: "terminal", text: "Terminal", run: () => Quickshell.execDetached(["kitty"]) },
        { icon: "folder", text: "Files", run: () => Quickshell.execDetached(["xdg-open", Quickshell.env("HOME")]) },
        { icon: "photo_camera", text: "Screenshot", run: () => Popups.toggle("capture", win.screen.name, win.menuX) },
        { sep: true },
        { icon: "desktop_windows", text: "Display", run: () => Popups.toggle("display", win.screen.name, win.menuX) },
        { icon: "widgets", text: Settings.widgets ? "Hide widgets" : "Show widgets", run: () => Settings.set("widgets", !Settings.widgets) },
        { icon: "drag_pan", text: "Edit widgets", run: () => { if (!Settings.widgets) Settings.set("widgets", true); win.editing = true } },
        { icon: "settings", text: "Settings", run: () => Popups.toggle("settings", win.screen.name, win.menuX) },
        { sep: true },
        { icon: "lock", text: "Lock", run: () => Quickshell.execDetached(["quickshell", "ipc", "call", "shell", "lock"]) }
    ]
    MouseArea {   // right click opens it, any click elsewhere closes it
        anchors.fill: parent; z: 5
        enabled: win.menuOpen
        acceptedButtons: Qt.AllButtons
        onPressed: win.menuOpen = false
    }
    MouseArea {
        anchors.fill: parent; z: -1
        acceptedButtons: Qt.RightButton
        onPressed: mouse => { win.menuX = mouse.x; win.menuY = mouse.y; win.menuOpen = true }
    }
    Rectangle {
        id: menu
        z: 10
        visible: opacity > 0.01
        opacity: win.menuOpen ? 1 : 0
        scale: win.menuOpen ? 1 : 0.9
        transformOrigin: Item.TopLeft
        x: Math.min(win.menuX, win.width - width - 12); y: Math.min(win.menuY, win.height - height - 12)
        width: 220; height: col.implicitHeight + 16; radius: 14
        color: Qt.alpha(Theme.surface_container, 0.92)
        border.width: 1; border.color: Qt.alpha(Theme.outline_variant, 0.7)
        Behavior on opacity { NumberAnimation { duration: 140 } }
        Behavior on scale { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
        Column {
            id: col
            x: 8; y: 8; width: parent.width - 16; spacing: 2
            Repeater {
                model: win.menuItems
                delegate: Item {
                    required property var modelData
                    width: col.width; height: modelData.sep ? 9 : 36
                    Rectangle { visible: modelData.sep === true; anchors.centerIn: parent; width: parent.width - 12; height: 1; color: Theme.cardHigh }
                    Rectangle {
                        visible: modelData.sep !== true
                        anchors.fill: parent; radius: 9
                        color: ma.containsMouse ? Theme.cardHigh : "transparent"
                        Behavior on color { ColorAnimation { duration: 110 } }
                        Row {
                            anchors { verticalCenter: parent.verticalCenter; left: parent.left; leftMargin: 10 }
                            spacing: 12
                            Icon { name: modelData.icon ?? ""; size: 20; color: ma.containsMouse ? Theme.accent : Theme.on_surface_variant
                                   anchors.verticalCenter: parent.verticalCenter }
                            Text { textFormat: Text.PlainText; text: modelData.text ?? ""; color: Theme.on_surface
                                   font.family: Theme.mono; font.pixelSize: 12; anchors.verticalCenter: parent.verticalCenter }
                        }
                        MouseArea {
                            id: ma; anchors.fill: parent; hoverEnabled: true
                            onClicked: { win.menuOpen = false; modelData.run() }
                        }
                    }
                }
            }
        }
    }
}
