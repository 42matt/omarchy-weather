// Pressure, air quality and measuring stations. Kept apart from Model.js,
// which is Omarchy's own, so upstream updates stay easy to merge.

// Sea-level pressure now, and how far it has moved since midnight at the
// location. Needs the Open-Meteo hourly series to reach back to 00:00.
function pressureToday(forecastReport) {
  var current = forecastReport && forecastReport.current ? forecastReport.current : null
  if (!current) return null
  var now = parseFloat(current.pressure_msl)
  if (isNaN(now)) return null

  var out = { hPa: now, changeHPa: null, changePercent: null }
  var hourly = forecastReport.hourly
  if (!hourly || !hourly.time || !hourly.pressure_msl) return out
  var midnight = String(current.time || "").slice(0, 10) + "T00:00"
  var start = parseFloat(hourly.pressure_msl[hourly.time.indexOf(midnight)])
  if (isNaN(start) || start === 0) return out
  out.changeHPa = now - start
  out.changePercent = (now - start) / start * 100
  return out
}

// fmt is I18n.formatNumber in the panel; left out (tests), plain digits.
function writeNumber(value, decimals, fmt) {
  return typeof fmt === "function" ? fmt(value, decimals) : Number(value).toFixed(decimals)
}

function formatPressure(hPa, useImperial, fmt) {
  return useImperial ? writeNumber(hPa * 0.02953, 2, fmt) + " inHg" : writeNumber(Math.round(hPa), 0, fmt) + " hPa"
}

// "▲ 0.4%" / "▼ 1.2%" / "= 0.0%"
function formatPressureChange(percent, fmt) {
  if (percent === null || percent === undefined || isNaN(percent)) return ""
  var size = writeNumber(Math.abs(percent), 1, fmt) + "%"
  if (Math.abs(percent) < 0.05) return "= " + size
  return (percent > 0 ? "▲ " : "▼ ") + size
}

// ---- Air quality.

// Everything the chips can show, in the order they appear. "aqi" is the
// overall index; its field depends on the unit system (see airField).
var airMetrics = [
  { key: "aqi", label: "AQI" },
  { key: "pm2_5", label: "PM2.5" },
  { key: "pm10", label: "PM10" },
  { key: "nitrogen_dioxide", label: "NO₂" },
  { key: "ozone", label: "O₃" },
  { key: "sulphur_dioxide", label: "SO₂" },
  { key: "carbon_monoxide", label: "CO" },
  { key: "dust", label: "Dust" },
  { key: "grass_pollen", label: "Grass pollen" },
  { key: "birch_pollen", label: "Birch pollen" },
  { key: "alder_pollen", label: "Alder pollen" },
  { key: "mugwort_pollen", label: "Mugwort pollen" },
  { key: "ragweed_pollen", label: "Ragweed pollen" },
  { key: "olive_pollen", label: "Olive pollen" }
]

var defaultAirSelection = ["aqi", "pm2_5", "pm10"]

function airField(key, useUsAqi) {
  if (key !== "aqi") return key
  return useUsAqi ? "us_aqi" : "european_aqi"
}

function airRequestFields() {
  var fields = ["european_aqi", "us_aqi"]
  for (var i = 1; i < airMetrics.length; ++i) fields.push(airMetrics[i].key)
  return fields.join(",")
}

// Known keys only, in canonical order; never empty.
function normalizeAirSelection(keys) {
  var out = []
  for (var i = 0; i < airMetrics.length; ++i)
    if (keys && keys.indexOf(airMetrics[i].key) !== -1) out.push(airMetrics[i].key)
  return out.length > 0 ? out : defaultAirSelection.slice()
}

// The saved choice: {"metrics": [...], "active": "pm2_5"}.
function parseAirSettings(raw) {
  var data = null
  try { data = JSON.parse(String(raw || "")) } catch (e) {}
  var metrics = normalizeAirSelection(data ? data.metrics : null)
  var active = data && metrics.indexOf(data.active) !== -1 ? data.active : metrics[0]
  return { metrics: metrics, active: active }
}

// Adds or removes a chip. The last one cannot be removed.
function toggleAirMetric(settings, key) {
  var keys = settings.metrics.slice()
  var at = keys.indexOf(key)
  if (at === -1) keys.push(key)
  else if (keys.length > 1) keys.splice(at, 1)
  else return settings
  var metrics = normalizeAirSelection(keys)
  var active = at === -1 ? key : (metrics.indexOf(settings.active) !== -1 ? settings.active : metrics[0])
  return { metrics: metrics, active: active }
}

// Hourly values of one metric, with the index of the current hour and the
// highest value still ahead. Hours are local to the location. null when the
// source has nothing for it (pollen is only forecast for Europe).
function airSeries(airReport, field, nowMs) {
  var hourly = airReport && airReport.hourly ? airReport.hourly : null
  if (!hourly || !hourly.time || !hourly[field]) return null

  var offset = (airReport.utc_offset_seconds || 0) * 1000
  var nowKey = new Date((nowMs || Date.now()) + offset).toISOString().slice(0, 13) + ":00"
  var points = []
  var nowIndex = -1
  var peakIndex = -1
  var known = 0
  for (var i = 0; i < hourly.time.length; ++i) {
    var time = String(hourly.time[i])
    var raw = hourly[field][i]
    var value = raw === null || raw === undefined ? null : Number(raw)
    points.push({ time: time, value: value })
    if (value !== null) known++
    if (time <= nowKey) nowIndex = i
    if (time > nowKey && value !== null && (peakIndex < 0 || value > points[peakIndex].value)) peakIndex = i
  }
  if (known === 0) return null

  return {
    points: points,
    nowIndex: Math.max(0, nowIndex),
    peakIndex: peakIndex,
    unit: airReport.hourly_units && airReport.hourly_units[field] ? airReport.hourly_units[field] : ""
  }
}

// Upper bounds of each level, from the European Air Quality Index (and the US
// AQI for "us_aqi"). Metrics without an official scale get no level.
var airBands = {
  european_aqi: [20, 40, 60, 80, 100],
  us_aqi: [50, 100, 150, 200, 300],
  pm2_5: [10, 20, 25, 50, 75],
  pm10: [20, 40, 50, 100, 150],
  nitrogen_dioxide: [40, 90, 120, 230, 340],
  ozone: [50, 100, 130, 240, 380],
  sulphur_dioxide: [100, 200, 350, 500, 750]
}

// 0 (best) to 5 (worst), or -1 when there is no scale.
function airLevel(field, value) {
  var bands = airBands[field]
  if (!bands || value === null || value === undefined || isNaN(value)) return -1
  for (var i = 0; i < bands.length; ++i)
    if (value <= bands[i]) return i
  return bands.length
}

// The translation key naming a level, "" when there is none.
function airLevelKey(field, level) {
  if (level < 0) return ""
  return "level." + (field === "us_aqi" ? "us" : "eu") + "." + level
}

function formatAirValue(value, fmt) {
  if (value === null || value === undefined || isNaN(value)) return "—"
  var decimals = value < 10 && Math.round(value * 10) % 10 !== 0 ? 1 : 0
  return writeNumber(value, decimals, fmt)
}

// ---- Air stations (GIOŚ, Poland's state monitoring network; no key needed).

// GIOŚ indicator code → our metric key.
var stationParameters = {
  "PM2.5": "pm2_5", "PM10": "pm10", "NO2": "nitrogen_dioxide", "O3": "ozone",
  "SO2": "sulphur_dioxide", "CO": "carbon_monoxide"
}

function distanceKm(lat1, lon1, lat2, lon2) {
  var rad = Math.PI / 180
  var a = Math.pow(Math.sin((lat2 - lat1) * rad / 2), 2)
    + Math.cos(lat1 * rad) * Math.cos(lat2 * rad) * Math.pow(Math.sin((lon2 - lon1) * rad / 2), 2)
  return 12742 * Math.asin(Math.min(1, Math.sqrt(a)))
}

// Drops the city prefix the network puts on every name: "Warszawa, ul. Wokalna".
function stationName(raw) {
  var name = String(raw || "").trim()
  var cut = name.indexOf(", ")
  return (cut > 0 && cut < name.length - 2 ? name.slice(cut + 2) : name).slice(0, 60)
}

// GIOŚ /station/findAll → the stations within `radiusKm` of the point, nearest
// first. Their sensors come from a second request.
function parseStations(raw, latitude, longitude, radiusKm, limit) {
  var list = JSON.parse(String(raw || ""))["Lista stacji pomiarowych"] || []
  var out = []
  for (var i = 0; i < list.length; ++i) {
    var r = list[i]
    var lat = parseFloat(r["WGS84 φ N"])
    var lon = parseFloat(r["WGS84 λ E"])
    if (isNaN(lat) || isNaN(lon)) continue
    var km = distanceKm(latitude, longitude, lat, lon)
    if (km > radiusKm) continue
    out.push({
      id: r["Identyfikator stacji"],
      name: stationName(r["Nazwa stacji"]),
      latitude: lat,
      longitude: lon,
      distanceKm: Math.round(km * 10) / 10,
      official: true,
      sensors: {}
    })
  }
  out.sort(function(a, b) { return a.distanceKm - b.distanceKm })
  return limit ? out.slice(0, limit) : out
}

// GIOŚ /station/sensors/{id} → { metricKey: sensorId } for what the panel can show.
// A station can list a metric twice (an old and a new sensor); the newer id wins.
function parseSensors(raw) {
  var list = JSON.parse(String(raw || ""))["Lista stanowisk pomiarowych dla podanej stacji"] || []
  var sensors = {}
  for (var i = 0; i < list.length; ++i) {
    var key = stationParameters[list[i]["Wskaźnik - kod"]]
    var id = list[i]["Identyfikator stanowiska"]
    if (key && (sensors[key] === undefined || id > sensors[key])) sensors[key] = id
  }
  return sensors
}

// GIOŚ /data/getData/{sensorId} → [{ local, value }], where `local` is the
// hour as "YYYY-MM-DDTHH:00" in the station's own clock, like the forecast's.
// Gases come in µg/m³ except carbon monoxide, which is in mg/m³.
function parseStationData(raw, key) {
  var list = JSON.parse(String(raw || ""))["Lista danych pomiarowych"] || []
  var out = []
  for (var i = 0; i < list.length; ++i) {
    var value = list[i]["Wartość"]
    var date = String(list[i]["Data"] || "")
    if (value === null || value === undefined || isNaN(Number(value)) || Number(value) < 0 || date.length < 13) continue
    out.push({ local: date.slice(0, 10) + "T" + date.slice(11, 13) + ":00", value: Number(value) * (key === "carbon_monoxide" ? 1000 : 1) })
  }
  return out
}

// Replaces the model's past with what the station measured; the forecast stays.
// Returns the series untouched if the station has nothing in that window.
function mergeStation(series, readings) {
  if (!series || !readings || readings.length === 0) return series
  var byHour = {}
  for (var i = 0; i < readings.length; ++i)
    byHour[readings[i].local] = readings[i].value

  var latest = -1
  var points = series.points.map(function(point, index) {
    if (index > series.nowIndex) return point
    var value = byHour[point.time]
    if (value === undefined) return { time: point.time, value: null }
    latest = index
    return { time: point.time, value: value }
  })
  if (latest < 0) return series
  return {
    points: points,
    nowIndex: series.nowIndex,
    peakIndex: series.peakIndex,
    unit: "μg/m³",
    measured: true,
    latestIndex: latest
  }
}

// Recently used stations, newest first: {"places": [...], "active": 0}.
// -1 follows the weather city.
var maxPlaces = 5

function parsePlaces(raw) {
  var data = null
  try { data = JSON.parse(String(raw || "")) } catch (e) {}
  var places = (data && data.places && data.places.length ? data.places : []).filter(function(p) {
    return p && p.name && p.station && p.station.sensors && !isNaN(parseFloat(p.latitude)) && !isNaN(parseFloat(p.longitude))
  }).slice(0, maxPlaces)
  var active = data ? parseInt(data.active, 10) : -1
  if (isNaN(active) || active < 0 || active >= places.length) active = -1
  return { places: places, active: active }
}

// Puts a station at the front and makes it the active one.
function usePlace(places, station) {
  var entry = { name: station.name, latitude: station.latitude, longitude: station.longitude, station: station }
  var rest = places.filter(function(p) { return p.station.id !== station.id })
  return { places: [entry].concat(rest).slice(0, maxPlaces), active: 0 }
}

if (typeof module !== "undefined") {
  module.exports = {
    pressureToday: pressureToday,
    writeNumber: writeNumber,
    formatPressure: formatPressure,
    formatPressureChange: formatPressureChange,
    airField: airField,
    airRequestFields: airRequestFields,
    normalizeAirSelection: normalizeAirSelection,
    parseAirSettings: parseAirSettings,
    toggleAirMetric: toggleAirMetric,
    airSeries: airSeries,
    airLevel: airLevel,
    airLevelKey: airLevelKey,
    formatAirValue: formatAirValue,
    distanceKm: distanceKm,
    parseStations: parseStations,
    parseSensors: parseSensors,
    parseStationData: parseStationData,
    mergeStation: mergeStation,
    parsePlaces: parsePlaces,
    usePlace: usePlace,
    airMetrics: airMetrics
  }
}
