import QtQuick
import Quickshell
import Quickshell.Io
import "AirModel.js" as Air

// The air section's data: recently used stations, the OpenAQ key, the stations
// around the weather city, and the readings of the active one.
Item {
  id: store
  visible: false

  // The metric on screen; only its sensor is fetched.
  property string metric: ""

  readonly property string placesPath: Quickshell.env("HOME") + "/.local/state/omarchy/settings/weather-air-stations.json"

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

  // ---- OpenAQ key. Kept in the system keyring (Secret Service), never in a
  //      file of this plugin, so it cannot end up in a git commit.
  property bool hasKey: false
  // "encrypted" | "plain" | "unknown": a keyring without a password stores
  // its secrets as readable text, and the setup page says so.
  property string keyringProtection: "unknown"
  // How secret-tool finds our entry.
  readonly property string secretId: "service 42matt.weather account openaq"

  Component.onCompleted: {
    keyCheckProc.running = true
    keyringProc.running = true
  }

  Process {
    id: keyCheckProc
    command: ["sh", "-c", "secret-tool lookup " + store.secretId + " >/dev/null 2>&1"]
    onExited: function(exitCode) {
      if (exitCode !== 0) return
      store.hasKey = true
      store.findStations(null)
      store.fetchReadings()
    }
  }

  // Reads only the first bytes of the default keyring, which name its format.
  Process {
    id: keyringProc
    command: ["sh", "-c", "d=\"${XDG_DATA_HOME:-$HOME/.local/share}/keyrings\"; n=$(cat \"$d/default\" 2>/dev/null); "
      + "case \"$(head -c 12 \"$d/${n:-login}.keyring\" 2>/dev/null | tr -d '\\0')\" in "
      + "GnomeKeyring*) echo encrypted ;; '[keyring]'*) echo plain ;; *) echo unknown ;; esac"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: store.keyringProtection = String(text || "").trim() || "unknown"
    }
  }

  function saveKey(text) {
    var key = String(text || "").trim()
    if (!/^[A-Za-z0-9_-]{8,200}$/.test(key)) {
      error = "rejected"
      return
    }
    error = ""
    keySaveProc.environment = { WEATHER_OPENAQ_KEY: key }
    keySaveProc.running = true
  }

  function removeKey() {
    Quickshell.execDetached(["sh", "-c", "secret-tool clear " + secretId])
    stationProc.running = false
    hasKey = false
    stations = []
    readings = ({})
    listedSpot = ""
    loading = false
    error = ""
  }

  // The key travels by environment and pipe, never as a command argument,
  // which other users could see in the process list.
  Process {
    id: keySaveProc
    command: ["sh", "-c", "printf %s \"$WEATHER_OPENAQ_KEY\" | secret-tool store --label='Weather: OpenAQ API key' " + store.secretId]
    onExited: function(exitCode) {
      keySaveProc.environment = ({})
      if (exitCode !== 0) {
        store.error = "keyring"
        return
      }
      store.hasKey = true
      store.readings = ({})
      store.listedSpot = ""
      keyringProc.running = true
      store.findStations(null)
      store.fetchReadings()
    }
  }

  function openAq(path) {
    return ["sh", "-c", "printf 'X-API-Key: %s\\n' \"$(secret-tool lookup " + secretId + ")\""
      + " | curl -sS --max-time 10 --max-filesize 8000000 -H @- -w '\\n%{http_code}' \"$1\"",
      "sh", "https://api.openaq.org/v3/" + path]
  }

  // curl's output is the body, then the status on its own line.
  function response(text) {
    var raw = String(text || "")
    var cut = raw.lastIndexOf("\n")
    var status = parseInt(raw.slice(cut + 1), 10)
    var failure = ""
    if (status === 401 || status === 403) failure = "rejected"
    else if (status === 429) failure = "rate"
    else if (status !== 200) failure = "unreachable"
    return { status: status, body: raw.slice(0, cut), error: failure }
  }

  // ---- Stations around the weather city. Only the city's rough coordinates
  //      are sent; there is no address to type.
  property var around: null
  property var stations: []
  property bool loading: false
  // "" | "rejected" | "rate" | "unreachable" | "keyring"
  property string error: ""
  // Which spot the list is for, and when it arrived (kept for an hour).
  property string listedSpot: ""
  property real listedAt: 0
  // Something to open the dropdown for. Without a key it opens the setup page.
  readonly property bool available: !hasKey || error !== "" || places.length > 0 || stations.length > 0

  function findStations(point) {
    if (point) around = point
    if (!around || !hasKey) return
    // Two decimals is about a kilometre: plenty for a 25 km search.
    var spot = Number(around.latitude).toFixed(2) + "," + Number(around.longitude).toFixed(2)
    if (spot === listedSpot && (loading || Date.now() - listedAt < 3600000)) return
    listedSpot = spot
    listedAt = 0
    error = ""
    stations = []
    loading = true
    stationProc.running = false
    Qt.callLater(function() {
      stationProc.command = store.openAq("locations?coordinates=" + store.listedSpot + "&radius=25000&limit=1000")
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
        store.loading = false
        store.error = reply.error
        // A bad key brings the setup page back.
        if (reply.status === 401 || reply.status === 403) store.hasKey = false
        if (reply.error) return
        try {
          store.stations = Air.parseStations(reply.body, Date.now())
          store.listedAt = Date.now()
        } catch (e) {
          store.error = "unreachable"
        }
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
    if (!hasKey || !wantedSensor || readingProc.running) return
    var cached = readings[wantedSensor]
    if (cached && Date.now() - cached.at < 600000) return
    fetchingSensor = wantedSensor
    fetchingMetric = metric
    var from = new Date(Date.now() - 48 * 3600000).toISOString().slice(0, 19) + "Z"
    readingProc.command = openAq("sensors/" + fetchingSensor + "/hours?limit=100&datetime_from=" + from)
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
          try { entry.values = Air.parseStationHours(reply.body, store.fetchingMetric) }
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
}
