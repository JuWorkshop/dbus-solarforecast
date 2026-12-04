/*
** Page gui-v2 « Forecast » : prévision PV forecast.solar + VRM, irradiance VRM, production réelle.
** Données : service dbus-solarforecast (com.victronenergy.solarforecast.pv, instance 0) ;
** D-Bus sur le GX, MQTT (N/<portal>/solarforecast/0/...) dans le navigateur / VRM. Lecture seule.
** Mise en page 800 × 424 (écran du GX) ; défile si la zone est plus petite.
*/

import QtQuick
import QtQuick.Shapes
import Victron.VenusOS

Page {
	id: root

	title: "Forecast"

	// ================================================================ réglages
	readonly property string serviceName: "com.victronenergy.solarforecast.pv"
	readonly property int deviceInstance: 0

	readonly property color cFs: "#F0962E"       // forecast.solar
	readonly property color cVrm: "#4A9BE8"      // VRM
	readonly property color cAct: "#72B84C"      // production réelle
	readonly property color cIrr: "#E2C044"      // irradiance VRM
	readonly property color cCard: "#141414"
	readonly property color cGrid: "#2C2C2C"
	readonly property color cGray: "#6E6E6E"

	// ================================================================ sources
	readonly property string serviceUid: BackendConnection.serviceUidFromName(serviceName, deviceInstance)
	function p(path) { return serviceUid + path }

	readonly property VeQuickItem dConnected: VeQuickItem { uid: root.p("/Connected") }
	readonly property VeQuickItem dConfig: VeQuickItem { uid: root.p("/Config/Text") }
	readonly property VeQuickItem dFsStatus: VeQuickItem { uid: root.p("/Fs/Status") }
	readonly property VeQuickItem dFsLast: VeQuickItem { uid: root.p("/Fs/LastUpdate") }
	readonly property VeQuickItem dFsErr: VeQuickItem { uid: root.p("/Fs/LastError") }
	readonly property VeQuickItem dFsRlRem: VeQuickItem { uid: root.p("/Fs/RateLimit/Remaining") }
	readonly property VeQuickItem dFsRlLim: VeQuickItem { uid: root.p("/Fs/RateLimit/Limit") }
	readonly property VeQuickItem dFsPower: VeQuickItem { uid: root.p("/Fs/Power") }
	readonly property VeQuickItem dFsToday: VeQuickItem { uid: root.p("/Fs/Today") }
	readonly property VeQuickItem dFsTomorrow: VeQuickItem { uid: root.p("/Fs/Tomorrow") }
	readonly property VeQuickItem dFsRem: VeQuickItem { uid: root.p("/Fs/TodayRemaining") }
	readonly property VeQuickItem dFsHourly: VeQuickItem { uid: root.p("/Fs/Hourly") }
	readonly property VeQuickItem dFsDaily: VeQuickItem { uid: root.p("/Fs/Daily") }
	readonly property VeQuickItem dVrmStatus: VeQuickItem { uid: root.p("/Vrm/Status") }
	readonly property VeQuickItem dVrmLast: VeQuickItem { uid: root.p("/Vrm/LastUpdate") }
	readonly property VeQuickItem dVrmErr: VeQuickItem { uid: root.p("/Vrm/LastError") }
	readonly property VeQuickItem dVrmPower: VeQuickItem { uid: root.p("/Vrm/Power") }
	readonly property VeQuickItem dVrmToday: VeQuickItem { uid: root.p("/Vrm/Today") }
	readonly property VeQuickItem dVrmTomorrow: VeQuickItem { uid: root.p("/Vrm/Tomorrow") }
	readonly property VeQuickItem dVrmRem: VeQuickItem { uid: root.p("/Vrm/TodayRemaining") }
	readonly property VeQuickItem dVrmHourly: VeQuickItem { uid: root.p("/Vrm/Hourly") }
	readonly property VeQuickItem dVrmDaily: VeQuickItem { uid: root.p("/Vrm/Daily") }
	readonly property VeQuickItem dIrr: VeQuickItem { uid: root.p("/Vrm/Irradiance") }
	readonly property VeQuickItem dIrrNow: VeQuickItem { uid: root.p("/Vrm/IrradianceNow") }
	readonly property VeQuickItem dActValid: VeQuickItem { uid: root.p("/Actual/Valid") }
	readonly property VeQuickItem dActPower: VeQuickItem { uid: root.p("/Actual/Power") }
	readonly property VeQuickItem dActToday: VeQuickItem { uid: root.p("/Actual/Today") }
	readonly property VeQuickItem dActHourly: VeQuickItem { uid: root.p("/Actual/Hourly") }

	// ================================================================ outils
	function num(it) { return it.valid && it.value !== null && it.value !== "" ? Number(it.value) : NaN }
	function txt(it) { return it.valid && it.value !== null && it.value !== undefined ? String(it.value) : "" }
	function js(it) {
		var t = txt(it)
		if (t === "") return null
		try { return JSON.parse(t) } catch (e) { return null }
	}
	function f(v, d, u) { return isFinite(v) ? v.toFixed(d) + (u ? " " + u : "") : "--" }
	function kw(w) { return !isFinite(w) ? "--" : (Math.abs(w) >= 1000 ? (w / 1000).toFixed(2) + " kW" : w.toFixed(0) + " W") }
	function pad(n) { return n < 10 ? "0" + n : "" + n }
	function isoDate(ms) { var d = new Date(ms); return d.getFullYear() + "-" + pad(d.getMonth() + 1) + "-" + pad(d.getDate()) }
	function hhmm(sec) { if (!isFinite(sec) || sec <= 0) return "--:--"; var d = new Date(sec * 1000); return pad(d.getHours()) + ":" + pad(d.getMinutes()) }
	function dayLabel(iso) {
		if (iso === today) return "Aujourd'hui"
		if (iso === tomorrow) return "Demain"
		var q = iso.split("-")
		var d = new Date(+q[0], +q[1] - 1, +q[2])
		return ["dim.", "lun.", "mar.", "mer.", "jeu.", "ven.", "sam."][d.getDay()] + " " + pad(d.getDate()) + "/" + pad(d.getMonth() + 1)
	}
	function shortDay(iso) {
		var q = iso.split("-")
		var d = new Date(+q[0], +q[1] - 1, +q[2])
		return (iso === today ? "auj." : ["dim.", "lun.", "mar.", "mer.", "jeu.", "ven.", "sam."][d.getDay()]) + " " + pad(d.getDate())
	}
	function row(series, date) {
		if (!series || !series.d) return null
		var i = series.d.indexOf(date)
		return i >= 0 ? series.v[i] : null
	}
	function val(r, h) { return r && r[h] !== null && r[h] !== undefined ? Number(r[h]) : NaN }
	function nice(v) {
		if (!(v > 0)) return 1
		var e = Math.pow(10, Math.floor(Math.log(v) / Math.LN10))
		var m = v / e
		var steps = [1, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10]
		for (var i = 0; i < steps.length; i++)
			if (m <= steps[i] + 1e-9) return steps[i] * e
		return 10 * e
	}
	function statusColor(it) {
		var s = num(it)
		return s === 0 ? Theme.color_green : s === 1 ? Theme.color_red : s === 2 ? Theme.color_orange : cGray
	}

	// ================================================================ état
	property real nowMs: Date.now()
	Timer { interval: 30000; running: true; repeat: true; onTriggered: root.nowMs = Date.now() }

	readonly property bool serviceUp: dConnected.valid
	readonly property string today: isoDate(nowMs)
	readonly property string tomorrow: isoDate(nowMs + 86400000)
	readonly property real nowHour: { var d = new Date(nowMs); return d.getHours() + d.getMinutes() / 60 }

	readonly property var fsH: js(dFsHourly)
	readonly property var vrmH: js(dVrmHourly)
	readonly property var irrH: js(dIrr)
	readonly property var actH: js(dActHourly)
	readonly property var fsD: js(dFsDaily)
	readonly property var vrmD: js(dVrmDaily)

	// jours disponibles en horaire (à partir d'aujourd'hui)
	readonly property var hourDays: {
		var s = {}
		var add = function(o) { if (o && o.d) o.d.forEach(function(d) { if (d >= root.today) s[d] = 1 }) }
		add(fsH); add(vrmH)
		if (Object.keys(s).length === 0) s[today] = 1
		return Object.keys(s).sort()
	}
	property int selDay: 0
	readonly property string selDate: hourDays[Math.min(selDay, hourDays.length - 1)]

	// série horaire du jour sélectionné
	readonly property var hFs: row(fsH, selDate)
	readonly property var hVrm: row(vrmH, selDate)
	readonly property var hIrr: row(irrH, selDate)
	readonly property var hAct: row(actH, selDate)
	readonly property var hRange: {
		var lo = 24, hi = -1
		for (var h = 0; h < 24; h++) {
			if (val(hFs, h) > 0 || val(hVrm, h) > 0 || val(hAct, h) > 0 || val(hIrr, h) > 0) {
				lo = Math.min(lo, h); hi = Math.max(hi, h)
			}
		}
		if (hi < 0) return [6, 20]
		return [Math.max(0, lo - 1), Math.min(23, hi + 1)]
	}
	readonly property real hMax: {
		var m = 0
		for (var h = 0; h < 24; h++)
			m = Math.max(m, val(hFs, h) || 0, val(hVrm, h) || 0, val(hAct, h) || 0)
		return nice(m / 1000 * 1.08)
	}
	readonly property real irrMax: {
		var m = 0
		for (var h = 0; h < 24; h++) m = Math.max(m, val(hIrr, h) || 0)
		return nice(m * 1.08)
	}
	readonly property bool hasIrr: hIrr !== null && irrMax > 1

	// jours de la vue journalière
	readonly property var dayList: {
		var s = {}
		var add = function(o) { if (o && o.d) o.d.forEach(function(d) { if (d >= root.today) s[d] = 1 }) }
		add(fsD); add(vrmD)
		return Object.keys(s).sort().slice(0, 7)
	}
	function dval(series, date) {
		if (!series || !series.d) return NaN
		var i = series.d.indexOf(date)
		return i >= 0 ? Number(series.v[i]) : NaN
	}
	readonly property real dMax: {
		var m = 0
		for (var i = 0; i < dayList.length; i++)
			m = Math.max(m, dval(fsD, dayList[i]) || 0, dval(vrmD, dayList[i]) || 0)
		return nice(Math.max(m, num(dActToday) || 0) * 1.05)
	}

	// ================================================================ composants
	component Chip: Row {
		id: chip
		property string label
		property string detail
		property color dot: root.cGray
		spacing: 6
		height: 22
		Rectangle { width: 10; height: 10; radius: 5; color: chip.dot; anchors.verticalCenter: parent.verticalCenter }
		Label { text: chip.label; font.pixelSize: 14; anchors.verticalCenter: parent.verticalCenter }
		Label {
			text: chip.detail; visible: text !== ""
			font.pixelSize: 13; color: Theme.color_font_secondary; anchors.verticalCenter: parent.verticalCenter
		}
	}

	component Swatch: Row {
		id: sw
		property string label
		property color c
		property bool dashed: false
		spacing: 4
		Item {
			width: 14; height: 10; anchors.verticalCenter: parent.verticalCenter
			Rectangle { visible: !sw.dashed; anchors.fill: parent; radius: 2; color: sw.c }
			Row {
				visible: sw.dashed; spacing: 2; anchors.verticalCenter: parent.verticalCenter
				Repeater { model: 3; Rectangle { width: 3; height: 2; color: sw.c } }
			}
		}
		Label { text: sw.label; font.pixelSize: 12; color: Theme.color_font_secondary; anchors.verticalCenter: parent.verticalCenter }
	}

	component Tile: Rectangle {
		id: tile
		property string heading
		property var lines: []        // [{c: couleur, k: libellé, v: valeur}]
		color: root.cCard
		radius: 8
		Label { x: 10; y: 6; text: tile.heading; font.pixelSize: 13; color: Theme.color_font_secondary }
		Column {
			x: 10; y: 23
			width: parent.width - 20
			spacing: 0
			Repeater {
				model: tile.lines
				delegate: Item {
					required property var modelData
					width: parent.width; height: 15.5
					Rectangle { width: 8; height: 8; radius: 4; color: modelData.c; anchors.verticalCenter: parent.verticalCenter }
					Label { x: 14; text: modelData.k; font.pixelSize: 12; color: Theme.color_font_secondary; anchors.verticalCenter: parent.verticalCenter }
					Label {
						anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
						text: modelData.v; font.pixelSize: 14
					}
				}
			}
		}
	}

	// ================================================================ page
	Flickable {
		anchors.fill: parent
		contentWidth: width
		contentHeight: Math.max(height, 420)
		clip: true
		boundsBehavior: Flickable.StopAtBounds

		Item {
			id: canvas
			width: parent.width
			height: Math.max(parent.height, 420)

			// ------------------------------------------------ bandeau
			Row {
				x: 8; y: 4
				spacing: 16
				Chip {
					label: "forecast.solar"
					dot: root.serviceUp ? root.statusColor(root.dFsStatus) : Theme.color_red
					detail: !root.serviceUp ? "" : root.num(root.dFsStatus) === 3 ? "désactivé"
							: (isFinite(root.num(root.dFsRlRem)) ? root.f(root.num(root.dFsRlRem), 0, "") + "/" + root.f(root.num(root.dFsRlLim), 0, "") + " · " : "")
							+ root.hhmm(root.num(root.dFsLast))
				}
				Chip {
					label: "VRM"
					dot: root.serviceUp ? root.statusColor(root.dVrmStatus) : Theme.color_red
					detail: !root.serviceUp ? "" : root.num(root.dVrmStatus) === 3 ? "désactivé" : root.hhmm(root.num(root.dVrmLast))
				}
				Chip {
					label: "Réel"
					dot: root.num(root.dActValid) === 1 ? Theme.color_green : root.cGray
					detail: root.num(root.dActValid) === 1 ? root.kw(root.num(root.dActPower)) : ""
				}
			}
			Label {
				anchors.right: parent.right; anchors.rightMargin: 10
				y: 7
				width: parent.width - 470
				horizontalAlignment: Text.AlignRight
				elide: Text.ElideRight
				font.pixelSize: 12
				readonly property string err: {
					var e = []
					if (root.num(root.dFsStatus) === 1 || root.num(root.dFsStatus) === 2) e.push("forecast.solar : " + root.txt(root.dFsErr))
					if (root.num(root.dVrmStatus) === 1) e.push("VRM : " + root.txt(root.dVrmErr))
					return e.join(" · ")
				}
				color: err !== "" ? Theme.color_orange : Theme.color_font_secondary
				text: !root.serviceUp ? "service dbus-solarforecast absent" : (err !== "" ? err : root.txt(root.dConfig))
			}

			// ------------------------------------------------ courbe horaire
			Rectangle {
				id: hCard
				x: 8; y: 32
				width: parent.width - 16; height: 200
				color: root.cCard; radius: 8

				Label { x: 10; y: 6; text: "Horaire · kWh"; font.pixelSize: 14 }
				Row {
					x: 120; y: 3
					spacing: 6
					Repeater {
						model: root.hourDays
						delegate: Rectangle {
							required property string modelData
							required property int index
							width: dl.implicitWidth + 18; height: 22; radius: 11
							color: index === root.selDay ? "#2F4F6F" : "transparent"
							border.color: index === root.selDay ? root.cVrm : "#3A3A3A"
							Label { id: dl; anchors.centerIn: parent; text: root.dayLabel(modelData); font.pixelSize: 13 }
							MouseArea { anchors.fill: parent; onClicked: root.selDay = index }
						}
					}
				}
				Row {
					anchors.right: parent.right; anchors.rightMargin: 10
					y: 8
					spacing: 12
					Swatch { label: "forecast.solar"; c: root.cFs }
					Swatch { label: "VRM"; c: root.cVrm }
					Swatch { label: "Réel"; c: root.cAct }
					Swatch { label: "Irradiance W/m²"; c: root.cIrr; dashed: true }
				}

				Item {
					id: plot
					x: 40; y: 34
					width: parent.width - 40 - (root.hasIrr ? 44 : 14)
					height: parent.height - 34 - 22
					readonly property int h0: root.hRange[0]
					readonly property int nH: root.hRange[1] - root.hRange[0] + 1
					readonly property real slot: width / nH
					function xc(h) { return (h - h0 + 0.5) * slot }
					function yE(wh) { return height - Math.min(1, wh / 1000 / root.hMax) * height }
					function yI(w) { return height - Math.min(1, w / root.irrMax) * height }
					function pts(r, irr) {
						var a = []
						if (!r) return a
						for (var h = h0; h < h0 + nH; h++) {
							var v = root.val(r, h)
							if (!isFinite(v)) v = 0
							a.push(Qt.point(xc(h), irr ? yI(v) : yE(v)))
						}
						return a
					}

					// grille + axes
					Repeater {
						model: 5
						delegate: Item {
							required property int index
							width: plot.width; height: 1
							y: plot.height - index / 4 * plot.height
							Rectangle { width: parent.width; height: 1; color: root.cGrid }
							Label {
								x: -36; width: 32; y: -8; horizontalAlignment: Text.AlignRight
								text: (root.hMax * index / 4).toFixed(root.hMax < 2 ? 2 : 1)
								font.pixelSize: 11; color: Theme.color_font_secondary
							}
							Label {
								visible: root.hasIrr
								x: plot.width + 4; y: -8
								text: (root.irrMax * index / 4).toFixed(0)
								font.pixelSize: 11; color: root.cIrr
							}
						}
					}
					Repeater {
						model: plot.nH
						delegate: Label {
							required property int index
							readonly property int h: plot.h0 + index
							visible: plot.slot >= 30 || h % 2 === 0
							x: plot.xc(h) - width / 2; y: plot.height + 4
							text: h + "h"; font.pixelSize: 11; color: Theme.color_font_secondary
						}
					}

					// production réelle (barres)
					Repeater {
						model: root.hAct ? plot.nH : 0
						delegate: Rectangle {
							required property int index
							readonly property int h: plot.h0 + index
							readonly property real v: root.val(root.hAct, h)
							readonly property bool current: root.selDate === root.today && h === Math.floor(root.nowHour)
							visible: v > 0
							x: (h - plot.h0) * plot.slot + plot.slot * 0.2
							width: plot.slot * 0.6
							y: plot.yE(v); height: plot.height - y
							radius: 2
							color: root.cAct
							opacity: current ? 0.5 : 0.85
						}
					}

					// prévisions (courbes)
					Shape {
						anchors.fill: parent
						ShapePath {
							strokeColor: root.hasIrr ? root.cIrr : "transparent"
							strokeWidth: 1.5
							fillColor: "transparent"
							strokeStyle: ShapePath.DashLine
							dashPattern: [3, 3]
							PathPolyline { path: plot.pts(root.hIrr, true) }
						}
						ShapePath {
							strokeColor: root.hVrm ? root.cVrm : "transparent"
							strokeWidth: 2.5
							fillColor: "transparent"
							joinStyle: ShapePath.RoundJoin
							PathPolyline { path: plot.pts(root.hVrm, false) }
						}
						ShapePath {
							strokeColor: root.hFs ? root.cFs : "transparent"
							strokeWidth: 2.5
							fillColor: "transparent"
							joinStyle: ShapePath.RoundJoin
							PathPolyline { path: plot.pts(root.hFs, false) }
						}
					}

					// maintenant
					Rectangle {
						visible: root.selDate === root.today && root.nowHour >= plot.h0 && root.nowHour <= plot.h0 + plot.nH
						x: (root.nowHour - plot.h0) * plot.slot
						width: 1; height: plot.height
						color: Theme.color_font_primary; opacity: 0.6
					}

					Label {
						anchors.centerIn: parent
						visible: !root.hFs && !root.hVrm && !root.hAct
						text: root.serviceUp ? "pas encore de prévision" : "service dbus-solarforecast absent"
						font.pixelSize: 15; color: Theme.color_font_secondary
					}
				}
			}

			// ------------------------------------------------ tuiles
			Grid {
				x: 8; y: hCard.y + hCard.height + 8
				columns: 2
				spacing: 8
				readonly property real tw: (canvas.width - 16) * 0.53 / 2 - 4
				Tile {
					width: parent.tw; height: 86
					heading: "Aujourd'hui"
					lines: [
						{ c: root.cFs, k: "forecast.solar", v: root.f(root.num(root.dFsToday), 1, "kWh") },
						{ c: root.cVrm, k: "VRM", v: root.f(root.num(root.dVrmToday), 1, "kWh") },
						{ c: root.cAct, k: "Réel", v: root.f(root.num(root.dActToday), 1, "kWh") }
					]
				}
				Tile {
					width: parent.tw; height: 86
					heading: "Demain"
					lines: [
						{ c: root.cFs, k: "forecast.solar", v: root.f(root.num(root.dFsTomorrow), 1, "kWh") },
						{ c: root.cVrm, k: "VRM", v: root.f(root.num(root.dVrmTomorrow), 1, "kWh") }
					]
				}
				Tile {
					width: parent.tw; height: 86
					heading: "Reste aujourd'hui"
					lines: [
						{ c: root.cFs, k: "forecast.solar", v: root.f(root.num(root.dFsRem), 1, "kWh") },
						{ c: root.cVrm, k: "VRM", v: root.f(root.num(root.dVrmRem), 1, "kWh") }
					]
				}
				Tile {
					width: parent.tw; height: 86
					heading: "Maintenant"
					lines: [
						{ c: root.cAct, k: "Réel", v: root.kw(root.num(root.dActPower)) },
						{ c: root.cFs, k: "forecast.solar", v: root.kw(root.num(root.dFsPower)) },
						{ c: root.cVrm, k: "VRM (heure)", v: root.kw(root.num(root.dVrmPower)) },
						{ c: root.cIrr, k: "Irradiance", v: root.f(root.num(root.dIrrNow), 0, "W/m²") }
					]
				}
			}

			// ------------------------------------------------ barres journalières
			Rectangle {
				id: dCard
				x: 8 + (canvas.width - 16) * 0.53 + 4
				y: hCard.y + hCard.height + 8
				width: canvas.width - x - 8; height: 180
				color: root.cCard; radius: 8

				Label { x: 10; y: 6; text: "Par jour · kWh"; font.pixelSize: 14 }

				Item {
					id: bars
					x: 10; y: 30
					width: parent.width - 20
					height: parent.height - 30 - 44
					readonly property real gw: width / Math.max(1, root.dayList.length)

					Rectangle { y: parent.height; width: parent.width; height: 1; color: root.cGrid }
					Repeater {
						model: root.dayList
						delegate: Item {
							id: grp
							required property string modelData
							required property int index
							readonly property bool isToday: modelData === root.today
							readonly property real vFs: root.dval(root.fsD, modelData)
							readonly property real vVrm: root.dval(root.vrmD, modelData)
							readonly property real vAct: isToday ? root.num(root.dActToday) : NaN
							readonly property int n: isToday && isFinite(vAct) ? 3 : 2
							readonly property real bw: Math.min(18, (bars.gw - 10) / n)
							x: index * bars.gw; width: bars.gw; height: bars.height

							Row {
								anchors.bottom: parent.bottom
								anchors.horizontalCenter: parent.horizontalCenter
								spacing: 2
								Rectangle {
									width: grp.bw; radius: 2; color: root.cFs; anchors.bottom: parent.bottom
									height: isFinite(grp.vFs) ? Math.max(1, grp.vFs / root.dMax * bars.height) : 0
								}
								Rectangle {
									width: grp.bw; radius: 2; color: root.cVrm; anchors.bottom: parent.bottom
									height: isFinite(grp.vVrm) ? Math.max(1, grp.vVrm / root.dMax * bars.height) : 0
								}
								Rectangle {
									visible: grp.n === 3
									width: grp.bw; radius: 2; color: root.cAct; anchors.bottom: parent.bottom
									height: isFinite(grp.vAct) ? Math.max(1, grp.vAct / root.dMax * bars.height) : 0
								}
							}
							Column {
								y: bars.height + 3
								width: parent.width
								Label {
									width: parent.width; horizontalAlignment: Text.AlignHCenter
									text: root.shortDay(grp.modelData); font.pixelSize: 11
									color: grp.isToday ? Theme.color_font_primary : Theme.color_font_secondary
								}
								Label {
									width: parent.width; horizontalAlignment: Text.AlignHCenter
									text: root.f(grp.vFs, 1, ""); font.pixelSize: 11; color: root.cFs
								}
								Label {
									width: parent.width; horizontalAlignment: Text.AlignHCenter
									text: root.f(grp.vVrm, 1, ""); font.pixelSize: 11; color: root.cVrm
								}
							}
						}
					}
				}
			}
		}
	}
}
