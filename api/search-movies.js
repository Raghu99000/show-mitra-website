module.exports = async (req, res) => {
  try {
    if (req.method !== "GET") {
      return res.status(405).json({ success: false, error: "Method not allowed" });
    }
    const token = process.env.TMDB_READ_ACCESS_TOKEN;
    if (!token) {
      return res.status(500).json({ success: false, error: "TMDB token missing in Vercel" });
    }
    const query = String(req.query.query || "").trim();
    if (query.length < 2) {
      return res.status(400).json({ success: false, error: "Enter at least 2 characters" });
    }
    const url = new URL("https://api.themoviedb.org/3/search/movie");
    url.searchParams.set("query", query);
    url.searchParams.set("language", "en-IN");
    url.searchParams.set("region", "IN");
    url.searchParams.set("include_adult", "false");
    const response = await fetch(url, {
      headers: { Authorization: `Bearer ${token}`, Accept: "application/json" }
    });
    const data = await response.json();
    if (!response.ok) {
      return res.status(502).json({ success: false, error: data.status_message || "TMDB search failed" });
    }
    return res.status(200).json({
      success: true,
      results: (data.results || []).slice(0, 12).map(movie => ({
        id: movie.id,
        title: movie.title,
        overview: movie.overview,
        release_date: movie.release_date,
        language: movie.original_language,
        poster_url: movie.poster_path ? `https://image.tmdb.org/t/p/w500${movie.poster_path}` : null
      }))
    });
  } catch (error) {
    console.error("TMDB search error:", error);
    return res.status(500).json({ success: false, error: "Unable to search TMDB" });
  }
};
