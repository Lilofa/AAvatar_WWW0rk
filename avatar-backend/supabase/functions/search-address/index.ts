import { serve } from "https://deno.land/std@0.224.0/http/server.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const userAgent = "AvatarApp/1.0 (support@avatar-team.ru)";

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });

  try {
    const body = await req.json().catch(() => ({}));
    const query = typeof body?.query === "string" ? body.query.trim() : "";
    if (query.length < 3) return json({ ok: true, results: [] });

    const nominatim = await searchNominatim(query);
    const results = nominatim.length > 0 ? nominatim : await searchPhoton(query);
    return json({ ok: true, results });
  } catch (_e) {
    return json({ ok: true, results: [] });
  }
});

async function searchNominatim(query: string) {
  try {
    const url = new URL("https://nominatim.openstreetmap.org/search");
    url.searchParams.set("q", query);
    url.searchParams.set("format", "json");
    url.searchParams.set("addressdetails", "1");
    url.searchParams.set("limit", "10");
    url.searchParams.set("countrycodes", "ru");
    url.searchParams.set("accept-language", "ru");

    const res = await fetch(url.toString(), {
      headers: { "User-Agent": userAgent, "Accept-Language": "ru" },
      signal: AbortSignal.timeout(5000),
    });
    if (!res.ok) return [];
    const data = await res.json();
    if (!Array.isArray(data)) return [];

    return data
      .map((item: any) => ({
        display_name: String(item.display_name ?? "").trim(),
        lat: Number(item.lat),
        lng: Number(item.lon),
        type: item.type,
      }))
      .filter((item) =>
        item.display_name.length > 0 &&
        Number.isFinite(item.lat) &&
        Number.isFinite(item.lng)
      );
  } catch (_e) {
    return [];
  }
}

async function searchPhoton(query: string) {
  try {
    const url = new URL("https://photon.komoot.io/api/");
    url.searchParams.set("q", query);
    url.searchParams.set("lang", "ru");
    url.searchParams.set("limit", "10");
    url.searchParams.set("lat", "55.0302");
    url.searchParams.set("lon", "82.9204");

    const res = await fetch(url.toString(), {
      headers: { "User-Agent": userAgent, "Accept-Language": "ru" },
      signal: AbortSignal.timeout(5000),
    });
    if (!res.ok) return [];
    const data = await res.json();
    const features = Array.isArray(data?.features) ? data.features : [];

    const results = [];
    for (const feature of features) {
      const props = feature?.properties ?? {};
      if (props.countrycode && props.countrycode !== "RU") continue;
      const coords = feature?.geometry?.coordinates;
      if (!Array.isArray(coords) || coords.length < 2) continue;
      const lng = Number(coords[0]);
      const lat = Number(coords[1]);
      if (!Number.isFinite(lat) || !Number.isFinite(lng)) continue;

      const street = [props.street, props.housenumber]
        .filter((part) => typeof part === "string" && part.trim().length > 0)
        .join(", ");
      const name = typeof props.name === "string" ? props.name.trim() : "";
      const city = props.city ?? props.town ?? props.village ?? "";
      const parts = [
        name && name !== props.street ? name : "",
        street,
        props.district ?? "",
        city,
        props.state ?? "",
        props.country ?? "",
      ]
        .map((part) => String(part ?? "").trim())
        .filter((part, index, all) => part.length > 0 && all.indexOf(part) === index);

      const displayName = parts.join(", ");
      if (!displayName) continue;
      results.push({
        display_name: displayName,
        lat,
        lng,
        type: props.osm_value ?? props.type ?? "place",
      });
    }
    return results;
  } catch (_e) {
    return [];
  }
}

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}
