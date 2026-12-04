export default async function handler(req, res) {
  if (req.method !== "POST") {
    return res.status(405).json({ error: "Use POST method" });
  }

  if (req.headers["x-import-secret"] !== process.env.THEATRE_IMPORT_SECRET) {
    return res.status(401).json({ error: "Unauthorized" });
  }

  const states = [
    "Andhra Pradesh", "Arunachal Pradesh", "Assam", "Bihar",
    "Chhattisgarh", "Goa", "Gujarat", "Haryana",
    "Himachal Pradesh", "Jharkhand", "Karnataka", "Kerala",
    "Madhya Pradesh", "Maharashtra", "Manipur", "Meghalaya",
    "Mizoram", "Nagaland", "Odisha", "Punjab",
    "Rajasthan", "Sikkim", "Tamil Nadu", "Telangana",
    "Tripura", "Uttar Pradesh", "Uttarakhand", "West Bengal",
    "Andaman and Nicobar Islands", "Chandigarh",
    "Dadra and Nagar Haveli and Daman and Diu",
    "Delhi", "Jammu and Kashmir", "Ladakh",
    "Lakshadweep", "Puducherry"
  ];

  const state = req.body?.state;

  if (!states.includes(state)) {
    return res.status(400).json({
      error: "Invalid state",
      availableStates: states
    });
  }

  const supabaseUrl = process.env.SUPABASE_URL;
  const serviceKey = process.env.SUPABASE_SERVICE_ROLE_KEY;

  if (!supabaseUrl || !serviceKey) {
    return res.status(500).json({
      error: "Supabase environment variables missing"
    });
  }

  try {
    const query = `
      [out:json][timeout:25];
      area["name"="${state}"]["admin_level"="4"]->.searchArea;
      (
        node["amenity"="cinema"](area.searchArea);
        way["amenity"="cinema"](area.searchArea);
        relation["amenity"="cinema"](area.searchArea);
      );
      out center tags;
    `;

    const osmResponse = await fetch(
      "https://overpass-api.de/api/interpreter",
      {
        method: "POST",
       headers: {
  "Content-Type": "application/x-www-form-urlencoded",
  "User-Agent": "ShowMitra/1.0 (https://showmitrawebsitevercel.vercel.app)",
  "Accept": "application/json"
},
        body: "data=" + encodeURIComponent(query)
      }
    );

    if (!osmResponse.ok) {
      throw new Error("OpenStreetMap request failed: " + osmResponse.status);
    }

    const osmData = await osmResponse.json();

    const theatres = osmData.elements
      .filter(item => item.tags?.name)
      .map(item => ({
        name: item.tags.name,
        city: item.tags["addr:city"] || null,
        address: [
          item.tags["addr:housenumber"],
          item.tags["addr:street"],
          item.tags["addr:suburb"]
        ].filter(Boolean).join(", ") || null,
        state: item.tags["addr:state"] || state,
        latitude: item.lat ?? item.center?.lat ?? null,
        longitude: item.lon ?? item.center?.lon ?? null,
        brand: item.tags.brand || null,
        operator: item.tags.operator || null,
        osm_type: item.type,
        osm_id: String(item.id),
        data_source: "OpenStreetMap"
      }));

    let imported = 0;

    for (let i = 0; i < theatres.length; i += 100) {
      const batch = theatres.slice(i, i + 100);

      const response = await fetch(
        `${supabaseUrl}/rest/v1/theatres?on_conflict=osm_type,osm_id`,
        {
          method: "POST",
          headers: {
            apikey: serviceKey,
            Authorization: `Bearer ${serviceKey}`,
            "Content-Type": "application/json",
            Prefer: "resolution=merge-duplicates"
          },
          body: JSON.stringify(batch)
        }
      );

      if (!response.ok) {
        throw new Error(await response.text());
      }

      imported += batch.length;
    }

    return res.status(200).json({
      success: true,
      state,
      found: theatres.length,
      imported,
      message: "State import completed"
    });

  } catch (error) {
    return res.status(500).json({
      success: false,
      error: error.message
    });
  }
}
