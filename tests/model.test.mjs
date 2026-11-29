// Run with: node --test tests/
//
// Model.js is a plain QML-side script, not a module, so it is evaluated once
// here and the functions are pulled out of the same source the shell loads.
import test from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { fileURLToPath } from "node:url"
import { dirname, join } from "node:path"

const here = dirname(fileURLToPath(import.meta.url))
const source = readFileSync(join(here, "..", "Model.js"), "utf8")
const Model = new Function(source + "\nreturn { parseStat, usage, usageSeries, parseMeminfo, parseLoadavg, parseTopProcesses, safeName, formatBytes, clamp };")()

const STAT = [
  "cpu  100 0 50 850 0 0 0 0 0 0",
  "cpu0 50 0 25 425 0 0 0 0 0 0",
  "cpu1 50 0 25 425 0 0 0 0 0 0",
  "intr 1 2 3",
  ""
].join("\n")

const STAT_LATER = [
  "cpu  300 0 100 1600 0 0 0 0 0 0",
  "cpu0 150 0 50 800 0 0 0 0 0 0",
  "cpu1 150 0 50 800 0 0 0 0 0 0",
  ""
].join("\n")

test("parseStat reads the total and every core", () => {
  const parsed = Model.parseStat(STAT)
  assert.equal(parsed.total.total, 1000)
  assert.equal(parsed.total.idle, 850)
  assert.equal(parsed.cores.length, 2)
  assert.equal(parsed.cores[0].total, 500)
})

test("usage differences two samples", () => {
  const before = Model.parseStat(STAT)
  const after = Model.parseStat(STAT_LATER)
  // 1000 more ticks, 750 of them idle.
  assert.equal(Model.usage(before.total, after.total), 0.25)
  assert.deepEqual(Model.usageSeries(before, after), [0.25, 0.25])
})

test("usage is fed the counter pairs from parseStat", () => {
  const before = Model.parseStat(STAT)
  const after = Model.parseStat(STAT_LATER)
  assert.equal(Model.usage(before.total, after.total), 0.25)
  // Whole parsed samples are not counters; the widget must pass `.total`.
  assert.equal(Model.usage(before, after), 0)
})

test("usage survives a reset or a missing sample", () => {
  assert.equal(Model.usage(null, { total: 10, idle: 5 }), 0)
  assert.equal(Model.usage({ total: 100, idle: 50 }, { total: 100, idle: 60 }), 0)
  assert.deepEqual(Model.usageSeries(null, null), [])
})

test("parseStat rejects junk", () => {
  assert.equal(Model.parseStat(""), null)
  assert.equal(Model.parseStat("cpu  0 0 0 0 0 0 0 0"), null)
})

test("parseMeminfo converts to kB and derives used", () => {
  const mem = Model.parseMeminfo([
    "MemTotal:       16000000 kB",
    "MemFree:         1000000 kB",
    "MemAvailable:    8000000 kB",
    "Buffers:          500000 kB",
    "Cached:          2000000 kB",
    "SwapTotal:       4000000 kB",
    "SwapFree:        1000000 kB",
    ""
  ].join("\n"))

  assert.equal(mem.total, 16000000)
  assert.equal(mem.available, 8000000)
  assert.equal(mem.used, 8000000)
  assert.equal(mem.swapUsed, 3000000)
})

test("parseMeminfo falls back to free+buffers+cached", () => {
  const mem = Model.parseMeminfo([
    "MemTotal:       1000 kB",
    "MemFree:         100 kB",
    "Buffers:          50 kB",
    "Cached:          250 kB",
    ""
  ].join("\n"))
  assert.equal(mem.available, 400)
  assert.equal(mem.used, 600)
  assert.equal(mem.swapTotal, 0)
})

test("parseLoadavg always returns three numbers", () => {
  assert.deepEqual(Model.parseLoadavg("0.42 0.38 0.35 1/1234 5678"), [0.42, 0.38, 0.35])
  assert.deepEqual(Model.parseLoadavg("garbage"), [0, 0, 0])
})

test("parseTopProcesses caps rows and strips control characters", () => {
  const rows = Model.parseTopProcesses([
    "  1200 firefox  42.5  8.1",
    "  1300 kwin_wayland  12.0  3.2",
    "  bad line",
    "  1400 bad\u0007name  1.0  0.1",
    ""
  ].join("\n"), 5)

  assert.equal(rows.length, 3)
  assert.equal(rows[0].name, "firefox")
  assert.equal(rows[2].name, "badname")
})

test("the sampler itself is left out of the process list", () => {
  const rows = Model.parseTopProcesses([
    "  9999 ps  400.0  0.1",
    "  1200 firefox  42.5  8.1",
    ""
  ].join("\n"), 5)

  assert.equal(rows.length, 1)
  assert.equal(rows[0].name, "firefox")
})

test("process names are plain text and length-capped", () => {
  const name = Model.safeName("<img src=x onerror=alert(1)>")
  assert.equal(name, "<img src=x onerror=alert(1)>")
  assert.equal(Model.safeName("x".repeat(100)).length, 41)
})

test("formatBytes uses the supplied number formatter", () => {
  assert.equal(Model.formatBytes(0), "0 B")
  assert.equal(Model.formatBytes(1024 * 1024), "1.0 GB")
  assert.equal(Model.formatBytes(1024 * 1024, (v, d) => v.toFixed(d).replace(".", ",")), "1,0 GB")
})
