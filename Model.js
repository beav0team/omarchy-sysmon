// Pure parsers for /proc and ps output, kept out of the QML so they can be
// exercised without a shell session (tests/model.test.mjs).
//
// Every function accepts malformed input and returns a safe empty value; a
// kernel file that changed shape must never take the bar down.

function clamp(value, min, max) {
  var n = Number(value)
  if (!isFinite(n)) return min
  return Math.max(min, Math.min(max, n))
}

// /proc/stat: "cpu  user nice system idle iowait irq softirq steal ..." and one
// "cpuN" line per core. The counters only ever grow until suspend/resume, so
// the caller differences two samples.
function parseStat(text) {
  var lines = String(text || "").split("\n")
  var total = null
  var cores = []

  for (var i = 0; i < lines.length; i++) {
    var line = lines[i].replace(/^\s+|\s+$/g, "")
    if (line.indexOf("cpu") !== 0) continue

    var parts = line.split(/\s+/)
    var name = parts[0]
    if (name !== "cpu" && !/^cpu\d+$/.test(name)) continue

    // user nice system idle iowait irq softirq steal
    var values = []
    var sum = 0
    for (var j = 1; j <= 8; j++) {
      var n = Number(parts[j])
      if (!isFinite(n) || n < 0) n = 0
      values.push(n)
      sum += n
    }
    if (sum <= 0) continue

    var sample = { total: sum, idle: values[3] + values[4] }
    if (name === "cpu") total = sample
    else cores.push(sample)
  }

  if (!total) return null
  return { total: total, cores: cores }
}

// Fraction of time spent busy between two parseStat() samples, 0..1.
function usage(previous, current) {
  if (!previous || !current) return 0
  var totalDelta = Number(current.total) - Number(previous.total)
  var idleDelta = Number(current.idle) - Number(previous.idle)
  if (!(totalDelta > 0)) return 0
  return clamp(1 - idleDelta / totalDelta, 0, 1)
}

function usageSeries(previous, current) {
  var result = []
  if (!previous || !current) return result
  if (!Array.isArray(previous.cores) || !Array.isArray(current.cores)) return result
  var count = Math.min(previous.cores.length, current.cores.length)
  for (var i = 0; i < count; i++) result.push(usage(previous.cores[i], current.cores[i]))
  return result
}

// /proc/meminfo, in kB as the kernel prints it.
function parseMeminfo(text) {
  var fields = {}
  var lines = String(text || "").split("\n")
  for (var i = 0; i < lines.length; i++) {
    var match = /^([A-Za-z0-9_()]+):\s*(\d+)\s*kB\s*$/.exec(lines[i].replace(/^\s+|\s+$/g, ""))
    if (match) fields[match[1]] = Number(match[2])
  }

  var total = fields.MemTotal || 0
  if (total <= 0) return null

  var available = fields.MemAvailable
  if (available === undefined) available = (fields.MemFree || 0) + (fields.Buffers || 0) + (fields.Cached || 0)

  var swapTotal = fields.SwapTotal || 0
  var swapFree = fields.SwapFree || 0

  return {
    total: total,
    available: clamp(available, 0, total),
    used: clamp(total - available, 0, total),
    swapTotal: swapTotal,
    swapUsed: clamp(swapTotal - swapFree, 0, swapTotal)
  }
}

// /proc/loadavg: "0.42 0.38 0.35 1/1234 5678".
function parseLoadavg(text) {
  var parts = String(text || "").replace(/^\s+|\s+$/g, "").split(/\s+/)
  var result = []
  for (var i = 0; i < 3; i++) {
    var n = Number(parts[i])
    result.push(isFinite(n) && n >= 0 ? n : 0)
  }
  return result
}

// ps -eo pid=,comm=,%cpu=,%mem= output, best first.
function parseTopProcesses(text, limit) {
  var max = Math.min(20, Math.max(1, Number(limit) || 6))
  var result = []
  var lines = String(text || "").split("\n")

  for (var i = 0; i < lines.length && result.length < max; i++) {
    var line = lines[i].replace(/^\s+|\s+$/g, "")
    if (!line) continue

    var match = /^(\d+)\s+(\S+)\s+([\d.]+)\s+([\d.]+)$/.exec(line)
    if (!match) continue

    // ps itself always lands near the top: its %cpu is a lifetime average and
    // it has only just started. It is the sampler, not load.
    if (match[2] === "ps") continue

    result.push({
      pid: Number(match[1]),
      name: safeName(match[2]),
      cpu: clamp(match[3], 0, 100000),
      mem: clamp(match[4], 0, 100)
    })
  }

  return result
}

// Process names are shown, never interpreted: drop control characters and cap
// the length so a hostile name cannot flood the row or the panel.
function safeName(value) {
  var text = String(value || "").replace(/[\u0000-\u001f\u007f]/g, "").replace(/^\s+|\s+$/g, "")
  if (text.length > 40) text = text.slice(0, 40) + "…"
  return text
}

// kB in, human string out, with the language's decimal separator.
function formatBytes(kilobytes, formatNumber) {
  var bytes = Number(kilobytes) * 1024
  if (!isFinite(bytes) || bytes <= 0) return "0 B"

  var units = ["B", "KB", "MB", "GB", "TB"]
  var value = bytes
  var unit = 0
  while (value >= 1024 && unit < units.length - 1) {
    value = value / 1024
    unit += 1
  }

  var decimals = value >= 100 ? 0 : 1
  var text = typeof formatNumber === "function"
    ? formatNumber(value, decimals)
    : value.toFixed(decimals)
  return text + " " + units[unit]
}
