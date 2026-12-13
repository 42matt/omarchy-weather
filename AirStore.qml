import QtQuick
import Quickshell
import Quickshell.Io
import "AirModel.js" as Air

// The air section's data: recently used stations, the stations around the
// weather city, and the readings of the active one. Stations come from GIOŚ,
// Poland's state air monitoring; it needs no account or key.
Item {
  id: store
  visible: false

  // The metric on screen; only its sensor is fetched.
  property string metric: ""

  readonly property string api: "https://api.gios.gov.pl/pjp-api/v1/rest/"
  readonly property string placesPath: Quickshell.env("HOME") + "/.local/state/omarchy/settings/weather-air-gios.json"

  // ---- Recently used stations.
  property var saved: ({ places: [], active: -1 })
  readonly property var places: saved.places
  readonly property int activeIndex: saved.active
  readonly property var place: activeIndex >= 0 ? places[activeIndex] : null
  // Changes only when the model has to be asked about somewhere else.
  readonly property string placeKey: place ? place.latitude + "," + place.longitude : ""

  function save(next) {
    saved = next
    Quickshell.execDetached(["sh", "-c", "mkdir -p \"${1%/*}\" && printf '%s\\n' \"$2\" > \"$1\"",
      "sh", placesPath, JSON.stringify(next)])
  }

  function useCity() { save({ places: places, active: -1 }) }

  // The forecast is then asked for the station's own coordinates.
  function useStation(station) { save(Air.usePlace(places, station)) }

  property FileView placesFile: FileView {
    path: store.placesPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: store.saved = Air.parsePlaces(text())
  }

  // curl's output is the body, then the status on its own line.
  function response(text) {
    var raw = String(text || "")
    var cut = raw.lastIndexOf("\n")
    var status = parseInt(raw.slice(cut + 1), 10)
    var failure = ""
    if (status === 429) failure = "rate"
    else if (status !== 200) failure = "unreachable"
    return { status: status, body: raw.slice(0, cut), error: failure }
  }

  function get(path) {
    return ["sh", "-c", "curl -sS --max-time 10 --max-filesize 8000000 -w '\\n%{http_code}' \"$1\"", "sh", api + path]
  }

  // ---- Stations around the weather city. Everything is filtered here: the
  //      network is asked for its whole list, not for the city.
  property var around: null
  property var stations: []
  property var candidates: []
  property bool loading: false
  // "" | "rate" | "unreachable"
  property string error: ""
  // Which spot the list is for, and when it arrived (kept for an hour).
  property string listedSpot: ""
  property real listedAt: 0
  // Something to open the dropdown for.
  readonly property bool available: places.length > 0 || stations.length > 0 || loading || error !== ""

  function findStations(point) {
    if (point) around = point
    if (!around) return
    var spot = Number(around.latitude).toFixed(2) + "," + Number(around.longitude).toFixed(2)
    if (spot === listedSpot && (loading || Date.now() - listedAt < 3600000)) return
    listedSpot = spot
    listedAt = 0
    error = ""
    stations = []
    loading = true
    stationProc.running = false
    sensorProc.running = false
    Qt.callLater(function() {
      stationProc.command = store.get("station/findAll?size=500")
      stationProc.running = true
    })
  }

  Process {
    id: stationProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (!String(text || "")) return
        var reply = store.response(text)
        store.error = reply.error
        if (reply.error) { store.loading = false; return }
        try {
          store.candidates = Air.parseStations(reply.body, Number(store.around.latitude), Number(store.around.longitude), 25, 8)
        } catch (e) {
          store.error = "unreachable"
          store.loading = false
          return
        }
        if (store.candidates.length === 0) {
          store.loading = false
          store.listedAt = Date.now()
          return
        }
        // One request per station for what it measures, one after another.
        sensorProc.command = ["sh", "-c",
          "for id; do printf '%s\\t' \"$id\"; curl -sS --max-time 10 \"$0/station/sensors/$id?size=500\" | tr -d '\\n'; printf '\\n'; done",
          store.api.replace(/\/$/, "")].concat(store.candidates.map(function(c) { return String(c.id) }))
        sensorProc.running = true
      }
    }
  }

  Process {
    id: sensorProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var byId = {}
        String(text || "").split("\n").forEach(function(line) {
          var cut = line.indexOf("\t")
          if (cut < 0) return
          try { byId[line.slice(0, cut)] = Air.parseSensors(line.slice(cut + 1)) } catch (e) {}
        })
        store.stations = store.candidates.filter(function(c) {
          c.sensors = byId[String(c.id)] || {}
          return Object.keys(c.sensors).length > 0
        })
        store.loading = false
        store.listedAt = Date.now()
        if (store.stations.length === 0) store.error = "unreachable"
      }
    }
  }

  // ---- Readings of the active station, cached per sensor for ten minutes.
  property var readings: ({})
  property int fetchingSensor: 0
  property string fetchingMetric: ""
  readonly property int wantedSensor: place && place.station.sensors[metric] ? place.station.sensors[metric] : 0
  readonly property var activeReadings: readings[wantedSensor] ? readings[wantedSensor].values : []
  readonly property string readingError: readings[wantedSensor] ? readings[wantedSensor].error : ""

  onWantedSensorChanged: fetchReadings()

  function fetchReadings() {
    if (!wantedSensor || readingProc.running) return
    var cached = readings[wantedSensor]
    if (cached && Date.now() - cached.at < 600000) return
    fetchingSensor = wantedSensor
    fetchingMetric = metric
    readingProc.command = get("data/getData/" + fetchingSensor + "?size=100")
    readingProc.running = true
  }

  Process {
    id: readingProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var reply = store.response(text)
        var previous = store.readings[store.fetchingSensor]
        var entry = { at: Date.now(), values: previous ? previous.values : [], error: reply.error }
        if (!reply.error) {
          try { entry.values = Air.parseStationData(reply.body, store.fetchingMetric) }
          catch (e) { entry.error = "unreachable" }
        }
        var next = Object.assign({}, store.readings)
        next[store.fetchingSensor] = entry
        store.readings = next
        // The chip may have changed while this one was loading.
        Qt.callLater(store.fetchReadings)
      }
    }
  }

  Component.onCompleted: fetchReadings()
}
