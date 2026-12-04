
module.exports = async (req, res) => {
  try {
    if (req.method !== "GET") {
      return res.status(405).json({
        success: false,
        error: "Method not allowed"
      });
    }

    const SUPABASE_URL = process.env.SUPABASE_URL;
    const SUPABASE_KEY = process.env.SUPABASE_ANON_KEY;

    if (!SUPABASE_URL || !SUPABASE_KEY) {
      return res.status(500).json({
        success: false,
        error: "Supabase environment variables are missing"
      });
    }

    const city = req.query.city || "";
    const state = req.query.state || "";
    const search = req.query.search || "";

    const params = new URLSearchParams({
      select: "id,name,city,address,state,latitude,longitude,brand,operator",
      order: "name.asc",
      limit: "1000"
    });

    if (city) {
      params.set("city", `ilike.*${city}*`);
    }

    if (state) {
      params.set("state", `ilike.*${state}*`);
    }

    if (search) {
      params.set("name", `ilike.*${search}*`);
    }

    const response = await fetch(
      `${SUPABASE_URL}/rest/v1/theatres?${params}`,
      {
        headers: {
          apikey: SUPABASE_KEY,
          Authorization: `Bearer ${SUPABASE_KEY}`
        }
      }
    );

    const data = await response.json();

    if (!response.ok) {
      return res.status(response.status).json({
        success: false,
        error: data.message || "Unable to load theatres"
      });
    }

    return res.status(200).json({
      success: true,
      total: data.length,
      theatres: data
    });

  } catch (error) {
    return res.status(500).json({
      success: false,
      error: error.message
    });
  }
};
