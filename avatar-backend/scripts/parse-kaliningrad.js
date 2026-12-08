// ============================================
// ПАРСЕР: КАЛИНИНГРАД — МАЛЫЕ БИЗНЕСЫ БЕЗ САЙТОВ
// ============================================
// Источник данных: OpenStreetMap через Overpass API
// Запуск:  node avatar-backend/scripts/parse-kaliningrad.js
//         node avatar-backend/scripts/parse-kaliningrad.js --category=barbershop

const fs = require("fs");

// ============================================
// КОНФИГ
// ============================================
const USER_AGENT = "AAvatar-kaliningrad-parser/1.0 (local use)";
// Публичный Overpass часто перегружен — перебираем зеркала.
// Можно задать своё: OVERPASS_URL=http://host/api/interpreter
const OVERPASS_ENDPOINTS = process.env.OVERPASS_URL
  ? [process.env.OVERPASS_URL]
  : [
      "https://overpass-api.de/api/interpreter",
      "https://overpass.kumi.systems/api/interpreter",
      "https://overpass.private.coffee/api/interpreter",
    ];
const KALININGRAD_CENTER = { lat: 54.7104, lon: 20.4522 };
const KALININGRAD_BBOX = [54.55, 19.6, 55.35, 21.6]; // [south, west, north, east] — bounding box Калининграда
const MAX_RADIUS_KM = 50;

const ONLY_CATEGORY = (process.argv.find((a) => a.startsWith("--category=")) || "").split("=")[1];
const OUT_FILE = ONLY_CATEGORY
  ? `kaliningrad-businesses-${ONLY_CATEGORY}.json`
  : "kaliningrad-businesses.json";

// ============================================
// КАТЕГОРИИ (малый бизнес: без сайта — кандидаты на лендинг)
// ============================================
const CATEGORIES = [
  { id: "barbershop", label: "Барбершоп / стрижка", tags: ['["shop"="hairdresser"]'] },
  { id: "beauty_salon", label: "Салон красоты / SPA / маникюр", tags: ['["shop"="beauty"]'] },
  { id: "tattoo", label: "Тату-салон", tags: ['["shop"="tattoo"]'] },
  { id: "piercing", label: "Пирсинг", tags: ['["shop"="piercing"]'] },
  { id: "lawyer", label: "Юрист / адвокат", tags: ['["office"="lawyer"]'] },
  { id: "dentist", label: "Стоматология", tags: ['["amenity"="dentist"]'] },
  { id: "massage", label: "Массаж / спа", tags: ['["shop"="massage"]'] },
  { id: "fitness", label: "Спортзал / фитнес", tags: ['["leisure"="fitness"]'] },
];

const ONLY_CATEGORY = (process.argv.find((a) => a.startsWith("--category=")) || "").split("=")[1];

// ============================================
// ХЕЛПЕРЫ
// ============================================
function log(msg) {
  console.log(`[${new Date().toISOString()}] ${msg}`);
}

function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

function haversineKm(a, b) {
  const R = 6371;
  const dLat = ((b.lat - a.lat) * Math.PI) / 180;
  const dLon = ((b.lon - a.lon) * Math.PI) / 180;
  const lat1 = (a.lat * Math.PI) / 180;
  const lat2 = (b.lat * Math.PI) / 180;
  const h =
    Math.sin(dLat / 2) * Math.sin(dLat / 2) +
    Math.cos(lat1) * Math.cos(lat2) * Math.sin(dLon / 2) * Math.sin(dLon / 2);
  return 2 * R * Math.asin(Math.sqrt(h));
}

async function overpassQuery(query) {
  let lastErr = null;

  for (let round = 1; round <= 2; round++) {
    for (const endpoint of OVERPASS_ENDPOINTS) {
      try {
        const res = await fetch(`${endpoint}?data=${encodeURIComponent(query)}`, {
          headers: { "User-Agent": USER_AGENT, Accept: "application/json" },
          signal: AbortSignal.timeout(45000),
        });

        if (!res.ok) {
          lastErr = new Error(`HTTP ${res.status}`);
          log(`  ${endpoint} -> HTTP ${res.status}, пробую дальше...`);
          continue;
        }

        const text = await res.text();
        if (!text.trimStart().startsWith("{")) {
          // Overpass при перегрузке отдаёт текстовую заглушку, а не JSON
          lastErr = new Error("не-JSON ответ (Overpass перегружен)");
          log(`  ${endpoint} -> перегрузка, пробую дальше...`);
          continue;
        }

        const data = JSON.parse(text);
        if (data.error) {
          lastErr = new Error(data.error.message || "Overpass error");
          continue;
        }
        return data.elements || [];
      } catch (e) {
        lastErr = e;
      }
    }

    log(`Все зеркала Overpass не ответили (круг ${round}/2), жду...`);
    await sleep(3000 * round);
  }

  throw lastErr || new Error("Overpass failed");
}

function buildOverpassQuery(category) {
  const filters = category.tags.map((t) => `node${t}(${KALININGRAD_BBOX.join(", ")});`).join("\n    ");
  return [
    "[out:json][timeout:90];",
    "(",
    `  ${filters}`,
    ");",
    "out center;",
  ].join("\n");
}

function getElementCoords(el) {
  const lat = el?.lat ?? el?.center?.lat;
  const lon = el?.lon ?? el?.center?.lon;
  if (typeof lat !== "number" || typeof lon !== "number") return null;
  return { lat, lon };
}

function elementAddress(tags) {
  const street = [tags["addr:housenumber"], tags["addr:street"]].filter(Boolean).join(" ");
  const address = [street, tags["addr:city"], tags["addr:postcode"]].filter(Boolean).join(", ");
  return address || tags.vicinity || "";
}

// ============================================
// ПАРС
// ============================================
async function main() {
  log("=== ПАРСЕР: КАЛИНИНГРАД — МАЛЫЕ БИЗНЕСЫ БЕЗ САЙТОВ ===");

  const categories = ONLY_CATEGORY ? CATEGORIES.filter((c) => c.id === ONLY_CATEGORY) : CATEGORIES;
  const results = [];
  const failed = [];
  let succeeded = 0;

  for (const cat of categories) {
    log(`--- ${cat.label} ---`);
    const query = buildOverpassQuery(cat);

    let elements;
    try {
      elements = await overpassQuery(query);
      succeeded++;
    } catch (e) {
      log(`Ошибка запроса "${cat.label}": ${e.message}`);
      failed.push(cat.label);
      continue;
    }
    log(`Получено OSM-объектов: ${elements.length}`);

    for (const el of elements) {
      const coords = getElementCoords(el);
      if (!coords) continue;

      const tags = el.tags || {};
      const hasWebsite = Boolean(tags.website || tags["contact:website"]);
      if (hasWebsite) continue; // Уже есть сайт — нам не нужны

      const distanceKm = haversineKm(KALININGRAD_CENTER, coords);
      if (distanceKm > MAX_RADIUS_KM) continue;

      results.push({
        category: cat.id,
        categoryLabel: cat.label,
        name: tags.name || tags["name:ru"] || "Без названия",
        osmId: el.id,
        osmType: el.type,
        lat: coords.lat,
        lon: coords.lon,
        distanceKm: Math.round(distanceKm * 100) / 100,
        address: elementAddress(tags),
        phone: tags.phone || tags["contact:phone"] || null,
        email: tags.email || tags["contact:email"] || null,
        hasWebsite,
        openingHours: tags.opening_hours || null,
      });
    }

    await sleep(1500); // polite delay между запросами
  }

  if (succeeded === 0) {
    log("⚠ Ни одна категория не собрана: Overpass недоступен.");
    log("  Файл НЕ перезаписываю, чтобы не потерять прошлые данные.");
    if (failed.length) log(`  Упали: ${failed.join(", ")}`);
    process.exitCode = 1;
    return;
  }

  results.sort((a, b) => a.distanceKm - b.distanceKm);

  log(`=== НАЙДЕНО БЕЗ САЙТОВ: ${results.length} ===`);
  if (failed.length) log(`⚠ Не собраны категории: ${failed.join(", ")}`);

  const byCategory = new Map();
  for (const r of results) {
    if (!byCategory.has(r.category)) byCategory.set(r.category, []);
    byCategory.get(r.category).push(r);
  }
  for (const [catId, arr] of byCategory) {
    log(`${catId}: ${arr.length}`);
  }

  fs.writeFileSync(OUT_FILE, JSON.stringify(results, null, 2));
  log(`Записано в ${OUT_FILE}`);

  for (const r of results.slice(0, 50)) {
    log(`${r.categoryLabel} | ${r.name} | ${r.address} | phone: ${r.phone} | ${r.distanceKm} км от центра`);
  }
}

main().catch((e) => {
  console.error("FATAL:", e);
  process.exit(1);
});
