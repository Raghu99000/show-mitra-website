export default async function handler(req, res) {
  if (req.method !== "POST") {
    return res.status(405).json({ error: "Use POST method" });
  }

  const secret = req.headers["x-import-secret"];

  if (!process.env.THEATRE_IMPORT_SECRET ||
      secret !== process.env.THEATRE_IMPORT_SECRET) {
    return res.status(401).json({ error: "Unauthorized" });
  }

  const supabaseUrl = process.env.SUPABASE_URL;
  const serviceKey = process.env.SUPABASE_SERVICE_ROLE_KEY;

  if (!supabaseUrl || !serviceKey) {
    return res.status(500).json({ error: "Supabase environment variables missing" });
  }

  try {
    const query = `
      [out:json][timeout:90];
      (
        node["amenity"="cinema"](area:3600304716);
        way["amenity"="cinema"](area:3600304716);
        relation["amenity"="cinema"](area:3600304716);
      );
      out center tags;
    `;

    const osmResponse = await fetch(
      "https://overpass-api.de/api/interpreter",
      {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: "data=" + encodeURIComponent(query)
      }
    );

    if (!osmResponse.ok) {
      throw new Error("OpenStreetMap request failed: " + osmResponse.status);
    }

    const osmData = await osmResponse.json();

    const theatres = osmData.elements
      .filter(item => item.tags && item.tags.name)
      .map(item => ({
        name: item.tags.name,
        city: item.tags["addr:city"] || null,
        address: [
          item.tags["addr:housenumber"],
          item.tags["addr:street"],
          item.tags["addr:suburb"]
        ].filter(Boolean).join(", ") || null,
        state: item.tags["addr:state"] || null,
        latitude: item.lat ?? item.center?.lat ?? null,
        longitude: item.lon ?? item.center?.lon ?? null,
        brand: item.tags.brand || null,
        operator: item.tags.operator || null,
        osm_type: item.type,
        osm_id: String(item.id),
        data_source: "OpenStreetMap"
      }));

    let imported = 0;

    for (let i = 0; i < theatres.length; i += 200) {
      const batch = theatres.slice(i, i + 200);

      const response = await fetch(
        `${supabaseUrl}/rest/v1/theatres?on_conflict=osm_type,osm_id`,
        {
          method: "POST",
          headers: {
            "apikey": serviceKey,
            "Authorization": `Bearer ${serviceKey}`,
            "Content-Type": "application/json",
            "Prefer": "resolution=merge-duplicates"
          },
          body: JSON.stringify(batch)
        }
      );

      if (!response.ok) {
        throw new Error("Supabase import failed: " + await response.text());
      }

      imported += batch.length;
    }

    return res.status(200).json({
      success: true,
      found: theatres.length,
      imported,
      message: "Import completed. OpenStreetMap data may be incomplete."
    });

  } catch (error) {
    return res.status(500).json({
      success: false,
      error: error.message
    });
  }
}
