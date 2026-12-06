module.exports = async (req, res) => {
  try {
    if (req.method !== "GET") {
      return res.status(405).json({ success: false, error: "Method not allowed" });
    }

    const token = process.env.TMDB_READ_ACCESS_TOKEN;
    if (!token) {
      return res.status(500).json({ success: false, error: "TMDB token missing in Vercel" });
    }

    const requestedPages = Math.min(5, Math.max(1, Number(req.query.pages) || 3));
    const pages = [];
    for (let page = 1; page <= requestedPages; page++) {
      const response = await fetch(
        `https://api.themoviedb.org/3/movie/now_playing?language=en-IN&region=IN&page=${page}`,
        {
          headers: {
            Authorization: `Bearer ${token}`,
            Accept: "application/json"
          }
        }
      );
      if (!response.ok) {
        return res.status(response.status).json({
          success: false,
          error: "TMDB could not load India's current theatrical releases"
        });
      }
      const data = await response.json();
      pages.push(...(data.results || []));
      if (page >= (data.total_pages || 1)) break;
    }

    const unique = Array.from(new Map(pages.map(movie => [movie.id, movie])).values());
    return res.status(200).json({
      success: true,
      total: unique.length,
      results: unique.map(movie => ({
        id: movie.id,
        title: movie.title,
        overview: movie.overview,
        release_date: movie.release_date,
        language: movie.original_language,
        poster_url: movie.poster_path
          ? `https://image.tmdb.org/t/p/w500${movie.poster_path}`
          : null
      }))
    });
  } catch (error) {
    console.error("Now playing error:", error);
    return res.status(500).json({ success: false, error: "Unable to load current movies" });
  }
};