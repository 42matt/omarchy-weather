import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "AirModel.js" as Air

// Air quality: one chip per metric you chose, and a graph of the active one
// from yesterday to the end of the forecast. "+" opens the list to choose;
// the pin picks a measuring station.
//
// Every color, font and size comes from the bar and the theme, so the section
// follows a theme switch like the rest of the panel.
Column {
  id: section
  spacing: Style.space(10)

  // The weather panel.
  property var panel: null
  readonly property var strings: panel.strings
  readonly property var store: panel.airStore
  readonly property color foreground: panel.bar.foreground
  readonly property color dim: Qt.darker(foreground, 1.5)
  readonly property string fontFamily: panel.bar.fontFamily

  property bool choosing: false

  readonly property string activeKey: panel.airSettings.active
  readonly property string field: Air.airField(activeKey, panel.useImperial)
  readonly property var station: store.place ? store.place.station : null
  // The model's series, with the past replaced by station readings if any.
  readonly property var series: {
    var reopened = panel.opened
    var model = Air.airSeries(panel.airReport, field, Date.now())
    return model ? Air.mergeStation(model, store.activeReadings, panel.airReport.utc_offset_seconds) : null
  }
  readonly property bool measured: !!series && series.measured === true
  // Stations lag an hour or more, so "current" is their latest reading.
  readonly property int currentIndex: !series ? -1 : (measured ? series.latestIndex : series.nowIndex)
  // The hour under the mouse, or -1.
  property int hoverIndex: -1
  // The reading above the graph stays on the current hour; hovering only marks the graph and shows a tooltip.
  readonly property int shownIndex: currentIndex
  readonly property int hoverMark: !series ? -1
    : (hoverIndex >= 0 && hoverIndex < series.points.length ? hoverIndex : currentIndex)
  readonly property var hovered: (series && hoverIndex >= 0 && hoverIndex < series.points.length) ? series.points[hoverIndex] : null
  readonly property var shown: shownIndex >= 0 ? series.points[shownIndex] : null
  readonly property int level: shown ? Air.airLevel(field, shown.value) : -1

  function number(value) {
    return Air.formatAirValue(value, Commons.I18n.formatNumber)
  }

  function metricLabel(key) {
    for (var i = 0; i < Air.airMetrics.length; ++i)
      if (Air.airMetrics[i].key === key) return strings.t("metric." + key, Air.airMetrics[i].label)
    return key
  }

  function levelName(value) {
    var key = Air.airLevelKey(field, value)
    return key ? strings.t(key) : ""
  }

  // The theme's own warning colors; the level's name is always beside it.
  function levelColor(value) {
    if (value >= 3) return Commons.Color.urgent
    if (value === 2) return Commons.Color.warning
    return Commons.Color.accent
  }

  function dayLabel(time) {
    var day = new Date(time.slice(0, 10) + "T12:00:00")
    var today = new Date(series.points[series.nowIndex].time.slice(0, 10) + "T12:00:00")
    var days = Math.round((day - today) / 86400000)
    if (days === -1) return strings.t("day.yesterday")
    if (days === 0) return strings.t("day.today")
    if (days === 1) return strings.t("day.tomorrow")
    return Qt.locale(Commons.I18n.formatLocale).standaloneDayName(day.getDay(), Locale.LongFormat)
  }

  function when(time) {
    return dayLabel(time) + " " + time.slice(11, 13) + ":00"
  }

  function pick(value) {
    // Read everything first: closing the picker destroys the dropdown.
    var panel = section.panel
    var store = section.store
    var chosen = null
    store.places.forEach(function(p) { if (String(p.station.id) === value) chosen = p.station })
    if (!chosen) store.stations.forEach(function(s) { if (String(s.id) === value) chosen = s })
    Qt.callLater(function() {
      panel.pickingStation = false
      if (value === "key") panel.airSetupOpen = true
      else if (value === "city") store.useCity()
      else if (chosen) {
        // Land on something the station actually measures.
        if (!chosen.sensors[panel.airSettings.active]) {
          var best = chosen.sensors.pm2_5 ? "pm2_5" : Object.keys(chosen.sensors)[0]
          if (panel.airSettings.metrics.indexOf(best) === -1) panel.toggleAirMetric(best)
          else panel.showAirMetric(best)
        }
        store.useStation(chosen)
      }
    })
  }

  // ---- Current reading on the left; where the data comes from on the right.
  Item {
    width: parent.width
    height: Math.max(section.series ? reading.height : 0, stationChip.height)

    Row {
      id: reading
      visible: !!section.series
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(8)

      Text {
        id: bigValue
        textFormat: Text.PlainText
        text: section.shown ? section.number(section.shown.value) : ""
        color: section.foreground
        font.family: section.fontFamily
        font.pixelSize: Style.font.title
      }
      Text {
        textFormat: Text.PlainText
        visible: text !== ""
        anchors.baseline: bigValue.baseline
        // The index has no unit worth printing.
        text: section.series && section.activeKey !== "aqi" ? section.series.unit : ""
        color: section.dim
        font.family: section.fontFamily
        font.pixelSize: Style.font.caption
      }
      Rectangle {
        visible: section.level >= 0
        anchors.verticalCenter: parent.verticalCenter
        width: Style.space(8)
        height: width
        radius: width / 2
        color: section.levelColor(section.level)
      }
      Text {
        textFormat: Text.PlainText
        visible: text !== ""
        anchors.baseline: bigValue.baseline
        text: section.levelName(section.level)
        color: section.foreground
        font.family: section.fontFamily
        font.pixelSize: Style.font.bodySmall
      }
      Text {
        textFormat: Text.PlainText
        anchors.baseline: bigValue.baseline
        text: {
          if (!section.shown) return ""
          if (section.shownIndex === section.series.nowIndex) return "· " + section.strings.t("air.now")
          var time = section.when(section.shown.time)
          if (section.measured) return "· " + section.strings.t("air.measuredAtTime").arg(time)
          return "· " + (section.shownIndex > section.series.nowIndex ? section.strings.t("air.forecastAtTime").arg(time) : time)
        }
        color: section.dim
        font.family: section.fontFamily
        font.pixelSize: Style.font.caption
      }
    }

    // The weather model, or the measuring station; click to choose.
    Button {
      id: stationChip
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      text: (section.store.place ? section.store.place.name : section.strings.t("air.sourceModel")).toUpperCase() + " ▾"
      iconText: "\u{F034E}"
      iconSize: Style.font.body
      tooltipText: section.strings.t("station.button")
      enabled: section.store.available || section.panel.pickingStation
      bordered: section.panel.pickingStation || !!section.store.place
      foreground: Qt.darker(section.foreground, 1.4)
      fontFamily: section.fontFamily
      fontSize: Style.font.body
      verticalPadding: Style.space(2)
      onClicked: {
        // Without a key, explain first.
        if (!section.store.hasKey) section.panel.airSetupOpen = true
        else section.panel.pickingStation = !section.panel.pickingStation
      }
    }
  }

  // ---- The station dropdown, Omarchy's own, built only while picking.
  Loader {
    width: parent.width
    active: section.panel.pickingStation
    visible: active

    sourceComponent: SearchableDropdown {
      id: dropdown
      showLabel: false
      foreground: section.foreground
      fontFamily: section.fontFamily
      placeholderText: section.strings.t("station.search")
      emptyText: section.store.loading ? section.strings.t("station.loading") : section.strings.t("station.empty")
      value: section.store.place ? String(section.store.place.station.id) : "city"
      options: {
        var out = [{ value: "city", label: section.strings.t("station.city"), description: section.strings.t("air.model") }]
        var used = {}
        section.store.places.forEach(function(p) {
          used[p.station.id] = true
          out.push({ value: String(p.station.id), label: p.name, description: section.strings.t("station.recent") })
        })
        section.store.stations.forEach(function(s) {
          if (used[s.id]) return
          out.push({
            value: String(s.id),
            label: s.name,
            description: section.strings.t(s.official ? "station.official" : "station.sensor").arg(Commons.I18n.formatNumber(s.distanceKm))
          })
        })
        out.push({ value: "key", label: section.strings.t("station.key") })
        return out
      }

      onChanged: function(picked) { section.pick(picked) }
      onPopupOpenChanged: {
        section.panel.stationMenuOpen = popupOpen
        if (!popupOpen) section.panel.focusContent()
      }
      Component.onCompleted: Qt.callLater(dropdown.open)
      Component.onDestruction: section.panel.stationMenuOpen = false
    }
  }

  // ---- Chips. While choosing, every metric is listed and a click toggles it.
  Flow {
    width: parent.width
    spacing: Style.space(6)

    Repeater {
      model: section.choosing ? Air.airMetrics.map(function(metric) { return metric.key }) : section.panel.airSettings.metrics

      Button {
        required property string modelData
        readonly property bool picked: section.panel.airSettings.metrics.indexOf(modelData) !== -1
        text: section.metricLabel(modelData)
        iconText: section.choosing && picked ? "✓" : ""
        iconSize: Style.font.caption
        selected: section.choosing ? picked : modelData === section.activeKey
        bordered: true
        foreground: section.foreground
        fontFamily: section.fontFamily
        fontSize: Style.font.caption
        verticalPadding: Style.space(2)
        onClicked: {
          if (section.choosing) section.panel.toggleAirMetric(modelData)
          else section.panel.showAirMetric(modelData)
        }
      }
    }

    Button {
      text: section.choosing ? section.strings.t("air.done") : "+"
      tooltipText: section.choosing ? "" : section.strings.t("air.choose")
      bordered: true
      foreground: section.foreground
      fontFamily: section.fontFamily
      fontSize: Style.font.caption
      verticalPadding: Style.space(2)
      onClicked: section.choosing = !section.choosing
    }
  }

  // ---- Graph: solid up to now, dashed for the forecast.
  Item {
    visible: !!section.series
    width: parent.width
    height: Style.space(96)

    Canvas {
      id: graph
      anchors.fill: parent

      readonly property var series: section.series
      readonly property int marked: section.hoverMark
      readonly property color ink: Commons.Color.accent
      readonly property color faint: section.dim
      readonly property string labelFont: Style.font.caption + "px \"" + section.fontFamily + "\""

      // Room for the scale's top number and the day names.
      readonly property real topPad: Style.font.caption + Style.space(4)
      readonly property real bottomPad: Style.font.caption + Style.space(6)
      readonly property real ceiling: {
        if (!series) return 1
        var max = 0
        for (var i = 0; i < series.points.length; ++i) max = Math.max(max, series.points[i].value || 0)
        // Round up to 1, 2, 5 × 10ⁿ so a quiet day does not look dramatic.
        var target = Math.max(10, max * 1.1)
        var step = Math.pow(10, Math.floor(Math.log(target) / Math.LN10))
        return target <= step * 2 ? step * 2 : (target <= step * 5 ? step * 5 : step * 10)
      }

      onSeriesChanged: requestPaint()
      onMarkedChanged: requestPaint()
      onInkChanged: requestPaint()
      onFaintChanged: requestPaint()
      onLabelFontChanged: requestPaint()
      onWidthChanged: requestPaint()
      onHeightChanged: requestPaint()

      function xAt(i) { return series.points.length > 1 ? i * (width - 2) / (series.points.length - 1) + 1 : 1 }
      function yAt(value) { return height - bottomPad - value / ceiling * (height - bottomPad - topPad) }

      function rule(ctx, x1, y1, x2, y2, alpha) {
        ctx.globalAlpha = alpha
        ctx.strokeStyle = faint
        ctx.lineWidth = 1
        ctx.beginPath()
        ctx.moveTo(x1, y1)
        ctx.lineTo(x2, y2)
        ctx.stroke()
        ctx.globalAlpha = 1
      }

      // One stroke from hour `from` to hour `to`, broken where data is missing.
      // Dashed leaves out every third step.
      function trace(ctx, from, to, dashed) {
        ctx.strokeStyle = ink
        ctx.lineWidth = 2
        ctx.lineJoin = "round"
        ctx.beginPath()
        var drawing = false
        for (var i = from; i <= to; ++i) {
          var value = series.points[i].value
          if (value === null) { drawing = false; continue }
          var gap = dashed && (i - from) % 3 === 0
          if (drawing && !gap) ctx.lineTo(xAt(i), yAt(value))
          else ctx.moveTo(xAt(i), yAt(value))
          drawing = true
        }
        ctx.stroke()
      }

      onPaint: {
        var ctx = getContext("2d")
        ctx.reset()
        if (!series) return
        var base = yAt(0)
        ctx.font = labelFont

        rule(ctx, 0, base, width, base, 0.6)
        rule(ctx, 0, yAt(ceiling), width, yAt(ceiling), 0.25)
        ctx.fillStyle = faint
        ctx.textAlign = "left"
        ctx.fillText(String(ceiling), 0, yAt(ceiling) - 3)

        // Day boundaries, each day named at its start.
        for (var i = 0; i < series.points.length; ++i) {
          var time = series.points[i].time
          if (time.slice(11, 13) !== "00") continue
          if (i > 0) rule(ctx, xAt(i), topPad, xAt(i), base, 0.25)
          ctx.fillStyle = faint
          ctx.fillText(section.dayLabel(time), xAt(i) + 3, height - 3)
        }

        trace(ctx, 0, series.nowIndex, false)
        trace(ctx, series.nowIndex, series.points.length - 1, true)

        // Now, and the hour under the mouse.
        rule(ctx, xAt(series.nowIndex), topPad, xAt(series.nowIndex), base, 1)
        if (marked >= 0 && marked !== series.nowIndex) rule(ctx, xAt(marked), topPad, xAt(marked), base, 0.6)
        var point = marked >= 0 ? series.points[marked] : null
        if (point && point.value !== null) {
          ctx.fillStyle = ink
          ctx.beginPath()
          ctx.arc(xAt(marked), yAt(point.value), 4, 0, 2 * Math.PI)
          ctx.fill()
        }
      }
    }

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      onPositionChanged: function(mouse) {
        if (!section.series) return
        var i = Math.round(mouse.x / width * (section.series.points.length - 1))
        section.hoverIndex = Math.max(0, Math.min(section.series.points.length - 1, i))
      }
      onExited: section.hoverIndex = -1
    }

    // Hover info: the hour's value, level and time, floating over the graph.
    Rectangle {
      id: tip
      visible: !!section.hovered
      readonly property real anchorX: section.hovered ? graph.xAt(section.hoverIndex) : 0
      x: Math.max(0, Math.min(parent.width - width, anchorX - width / 2))
      y: 0
      width: tipText.implicitWidth + Style.space(16)
      height: tipText.implicitHeight + Style.space(8)
      radius: Style.cornerRadius
      color: Qt.rgba(0, 0, 0, 0.75)
      border.width: 1
      border.color: Qt.rgba(section.foreground.r, section.foreground.g, section.foreground.b, 0.2)

      Text {
        id: tipText
        anchors.centerIn: parent
        textFormat: Text.PlainText
        color: section.foreground
        font.family: section.fontFamily
        font.pixelSize: Style.font.bodySmall
        text: {
          var h = section.hovered
          if (!h) return ""
          var value = h.value === null ? "—" : section.number(h.value) + (section.activeKey !== "aqi" ? " " + section.series.unit : "")
          var name = h.value === null ? "" : section.levelName(Air.airLevel(section.field, h.value))
          return section.when(h.time) + "  ·  " + value + (name ? "  ·  " + name : "")
        }
      }
    }
  }

  // ---- Where it is heading.
  Note {
    visible: !!section.series && section.series.peakIndex >= 0 && section.series.points[section.series.peakIndex].value > 0
    font.pixelSize: Style.font.bodySmall
    text: {
      if (!visible) return ""
      var peak = section.series.points[section.series.peakIndex]
      var name = section.levelName(Air.airLevel(section.field, peak.value))
      return section.strings.t("air.peak").arg(section.number(peak.value) + (name ? " (" + name + ")" : "")).arg(section.when(peak.time))
    }
  }

  // ---- Where the numbers come from.
  Note {
    visible: !!section.series && !!section.station
    text: {
      if (!section.station) return ""
      if (section.measured)
        return section.strings.t("air.measuredBy").arg(section.station.name).arg(Commons.I18n.formatNumber(section.station.distanceKm))
      if (!section.station.sensors[section.activeKey]) return section.strings.t("air.notMeasured")
      if (section.store.readingError) return section.strings.t("error." + section.store.readingError)
      return section.strings.t("air.noReadings")
    }
  }

  Note {
    visible: !section.series
    text: section.panel.airReport ? section.strings.t("air.noData") : section.strings.t("air.fetching")
  }

  component Note: Text {
    textFormat: Text.PlainText
    width: section.width
    wrapMode: Text.Wrap
    color: section.dim
    font.family: section.fontFamily
    font.pixelSize: Style.font.caption
  }
}
