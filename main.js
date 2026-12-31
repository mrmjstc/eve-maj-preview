"use strict";

const REPO = "mrmjstc/eve-maj-preview";

// From the README's Performance table: CPU in ms per second (shown as % of one core), memory in MB.
// The cards above the chart repeat the logs, switching and memory figures.
const BENCHMARKS = [
  { tool: "EVE-Maj Preview 1.0.12", ours: true, idle: 0.47, logs: 1.11, switching: 2.04, memory: 6 },
  { tool: "EVE-APM Preview 0.9.9", idle: 1.04, logs: 3, switching: 4.5, memory: 14 },
  { tool: "EVE-O Preview (Proopai) 8.0.2.1", note: "doesn't read logs", idle: 13.25, logs: 13.22, switching: 13.04, memory: 34 },
  { tool: "EVE-O Preview (Phrynohyas) 5.1.0", note: "doesn't read logs", idle: 15.22, logs: 14.97, switching: 14.85, memory: 41 },
  { tool: "EVE-X-Preview (khivus) 1.7.0.8", idle: 15.99, logs: 16.14, switching: 18.39, memory: 18 },
  { tool: "EVE-O Preview (EveOPlus) 10.1.0.35", idle: 17.32, logs: 16.54, switching: 31.55, memory: 157 },
  { tool: "Nicotine 0.6.0", note: "doesn't read logs", idle: 24.07, logs: 24.9, switching: 25.14, memory: 65 },
  { tool: "EVE-IW-Preview 0.20.52", idle: 15.62, logs: 30.56, switching: 28.35, memory: 108 },
  { tool: "EVE MultiPreview 3.1.24", idle: 8.88, logs: 58.36, switching: 46.38, memory: 158 },
  { tool: "EVE-O Preview (lemonpies) 9.0.0", idle: 44.45, logs: 69.01, switching: 61.66, memory: 48 },
];

const CPU_UNIT = "Share of one core. Lower is better.";

const METRICS = {
  idle: { title: "CPU use while idle", unit: CPU_UNIT },
  logs: { title: "CPU use while chat and combat are busy", unit: CPU_UNIT },
  switching: { title: "CPU use while switching clients every second", unit: CPU_UNIT },
  memory: { title: "Memory use", unit: "With 20 clients open. Lower is better." },
};

function formatValue(value, metric) {
  return metric === "memory" ? value + " MB" : (value / 10).toFixed(2) + "%";
}

function renderChart(metric) {
  const chart = document.getElementById("chart");
  const spec = METRICS[metric];
  document.getElementById("chart-title").textContent = spec.title;
  document.getElementById("chart-unit").textContent = spec.unit;

  const rows = [...BENCHMARKS].sort((first, second) => first[metric] - second[metric]);
  const max = Math.max(...rows.map((row) => row[metric]));

  chart.replaceChildren();
  for (const row of rows) {
    const label = document.createElement("div");
    label.className = "chart-label" + (row.ours ? " is-ours" : "");
    label.textContent = row.tool;
    label.title = row.tool;

    const track = document.createElement("div");
    track.className = "chart-track";
    const bar = document.createElement("div");
    bar.className = "chart-bar" + (row.ours ? " is-ours" : "");
    bar.style.width = "0%";
    const value = document.createElement("span");
    value.className = "chart-value";
    value.textContent = formatValue(row[metric], metric);
    track.append(bar, value);
    track.addEventListener("mousemove", (event) => showTooltip(event, row, metric));
    track.addEventListener("mouseleave", hideTooltip);

    chart.append(label, track);
    // Leaves room on the right for the value label.
    requestAnimationFrame(() => { bar.style.width = (row[metric] / max) * 82 + "%"; });
  }
}

function showTooltip(event, row, metric) {
  const tooltip = document.getElementById("tooltip");
  const card = tooltip.parentElement.getBoundingClientRect();
  const ratio = row.ours ? "" : ` · ${(row[metric] / BENCHMARKS[0][metric]).toFixed(1)}× EVE-Maj Preview`;
  tooltip.innerHTML = "";
  const name = document.createElement("strong");
  name.textContent = row.tool + (row.note ? ` (${row.note})` : "");
  const detail = document.createElement("span");
  detail.textContent = formatValue(row[metric], metric) + ratio;
  tooltip.append(name, detail);
  tooltip.hidden = false;

  const x = Math.min(event.clientX - card.left + 14, card.width - tooltip.offsetWidth - 8);
  tooltip.style.left = Math.max(8, x) + "px";
  tooltip.style.top = event.clientY - card.top + 14 + "px";
}

function hideTooltip() {
  document.getElementById("tooltip").hidden = true;
}

function renderTable() {
  const body = document.getElementById("bench-table");
  for (const row of BENCHMARKS) {
    const tr = document.createElement("tr");
    if (row.ours) tr.className = "is-ours";
    const cells = [
      row.tool + (row.note ? ` (${row.note})` : ""),
      formatValue(row.idle, "idle"),
      formatValue(row.logs, "logs"),
      formatValue(row.switching, "switching"),
      formatValue(row.memory, "memory"),
    ];
    for (const text of cells) {
      const td = document.createElement("td");
      td.textContent = text;
      tr.append(td);
    }
    body.append(tr);
  }
}

function setupMetricTabs() {
  const buttons = document.querySelectorAll(".metric-tabs button");
  for (const button of buttons) {
    button.addEventListener("click", () => {
      for (const other of buttons) other.setAttribute("aria-selected", String(other === button));
      renderChart(button.dataset.metric);
    });
  }
}

// Points the download buttons at the latest release's files; the plain links to the release page stay if this fails.
async function loadLatestRelease() {
  let release;
  try {
    const response = await fetch(`https://api.github.com/repos/${REPO}/releases/latest`, {
      headers: { Accept: "application/vnd.github+json" },
    });
    if (!response.ok) return;
    release = await response.json();
  } catch {
    return;
  }

  const date = new Date(release.published_at).toLocaleDateString(undefined, { year: "numeric", month: "long", day: "numeric" });
  document.getElementById("release-info").textContent = `Version ${release.tag_name.replace(/^v/, "")} · released ${date}`;

  const find = (pattern) => release.assets.find((asset) => pattern.test(asset.name));
  const link = (id, asset) => {
    if (asset) document.getElementById(id).href = asset.browser_download_url;
  };
  link("dl-setup", find(/setup\.exe$/i));
  link("dl-portable", find(/portable\.zip$/i));

  const linux = find(/linux.*\.tar\.gz$/i);
  if (linux) {
    link("dl-linux", linux);
  } else {
    document.getElementById("dl-linux").textContent = "All releases";
    document.getElementById("dl-linux").href = `https://github.com/${REPO}/releases`;
    document.getElementById("dl-linux-note").innerHTML =
      `The latest release has no Linux archive yet. Until one ships, <a href="https://github.com/${REPO}/blob/main/docs/BUILDING.md">build it from source</a>.`;
    document.getElementById("dl-linux-cmd").hidden = true;
  }
}

function setupShotTabs() {
  const shot = document.getElementById("shot");
  const buttons = document.querySelectorAll(".shot-tabs button");
  for (const button of buttons) {
    button.addEventListener("click", () => {
      for (const other of buttons) other.setAttribute("aria-selected", String(other === button));
      shot.src = button.dataset.src;
      shot.alt = button.dataset.alt;
    });
  }
}

function setupClip() {
  if (!matchMedia("(prefers-reduced-motion: reduce)").matches) return;
  const clip = document.getElementById("clip");
  clip.autoplay = false;
  clip.pause();
  clip.controls = true;
}

setupClip();
renderChart("logs");
renderTable();
setupMetricTabs();
setupShotTabs();
loadLatestRelease();
