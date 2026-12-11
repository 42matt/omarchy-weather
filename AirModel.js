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

// ---- Air stations (OpenAQ).

// OpenAQ parameter name → our metric key.
var stationParameters = {
  pm25: "pm2_5", pm10: "pm10", no2: "nitrogen_dioxide", o3: "ozone",
  so2: "sulphur_dioxide", co: "carbon_monoxide"
}

// OpenAQ /v3/locations response → the nearest stations that reported in the
// last two days and measure something the panel can show.
function parseStations(raw, nowMs, limit) {
  var results = JSON.parse(String(raw || "")).results || []
  var now = nowMs || Date.now()
  var out = []
  for (var i = 0; i < results.length; ++i) {
    var r = results[i]
    var last = r.datetimeLast ? Date.parse(r.datetimeLast.utc) : NaN
    if (r.isMobile || !r.coordinates || isNaN(last) || now - last > 48 * 3600000) continue
    var sensors = {}
    var count = 0
    var list = r.sensors || []
    for (var j = 0; j < list.length; ++j) {
      var key = list[j].parameter ? stationParameters[list[j].parameter.name] : undefined
      if (!key) continue
      if (sensors[key] === undefined) count++
      sensors[key] = list[j].id
    }
    if (count === 0) continue
    out.push({
      id: r.id,
      name: String(r.name || r.locality || r.id).slice(0, 80),
      latitude: r.coordinates.latitude,
      longitude: r.coordinates.longitude,
      distanceKm: Math.round((r.distance || 0) / 100) / 10,
      official: r.isMonitor === true,
      sensors: sensors
    })
  }
  out.sort(function(a, b) { return a.distanceKm - b.distanceKm })
  return limit ? out.slice(0, limit) : out
}

// The graph is in µg/m³; some networks report gases by volume.
function toMicrograms(value, units, key) {
  var u = String(units || "").toLowerCase()
  if (u !== "ppm" && u !== "ppb") return value
  var molarMass = { nitrogen_dioxide: 46.01, ozone: 48.0, sulphur_dioxide: 64.07, carbon_monoxide: 28.01 }[key]
  if (!molarMass) return null
  return value * (u === "ppm" ? 1000 : 1) * molarMass / 24.45
}

// OpenAQ /v3/sensors/{id}/hours response → [{ ms, value }].
function parseStationHours(raw, key) {
  var results = JSON.parse(String(raw || "")).results || []
  var out = []
  for (var i = 0; i < results.length; ++i) {
    var r = results[i]
    var end = r.period && r.period.datetimeTo ? Date.parse(r.period.datetimeTo.utc) : NaN
    // Negative values are the networks' way of saying "broken".
    if (isNaN(end) || r.value === null || r.value === undefined || r.value < 0) continue
    var value = toMicrograms(Number(r.value), r.parameter ? r.parameter.units : "", key)
    if (value !== null) out.push({ ms: end, value: value })
  }
  return out
}

// Replaces the model's past with what the station measured; the forecast stays.
// Returns the series untouched if the station has nothing in that window.
function mergeStation(series, readings, offsetSeconds) {
  if (!series || !readings || readings.length === 0) return series
  var byHour = {}
  for (var i = 0; i < readings.length; ++i)
    byHour[new Date(readings[i].ms + (offsetSeconds || 0) * 1000).toISOString().slice(0, 13) + ":00"] = readings[i].value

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
    parseStations: parseStations,
    toMicrograms: toMicrograms,
    parseStationHours: parseStationHours,
    mergeStation: mergeStation,
    parsePlaces: parsePlaces,
    usePlace: usePlace,
    airMetrics: airMetrics
  }
}
