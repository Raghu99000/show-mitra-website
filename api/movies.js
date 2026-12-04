
module.exports = async (req, res) => {
  try {
    if (req.method !== "GET") {
      return res.status(405).json({
        error: "Method not allowed"
      });
    }

    const token = process.env.TMDB_READ_ACCESS_TOKEN;

    if (!token) {
      return res.status(500).json({
        error: "TMDB API token is missing in Vercel"
      });
    }

    const type = req.query.type || "now_playing";

    const allowedTypes = [
      "now_playing",
      "popular",
      "upcoming",
      "top_rated"
    ];

    if (!allowedTypes.includes(type)) {
      return res.status(400).json({
        error: "Invalid movie category"
      });
    }

    const page = Math.min(
      Math.max(parseInt(req.query.page || "1", 10) || 1, 1),
      500
    );

    const url = new URL(
      `https://api.themoviedb.org/3/movie/${type}`
    );

    url.searchParams.set("language", "en-IN");
    url.searchParams.set("region", "IN");
    url.searchParams.set("page", String(page));

    const response = await fetch(url, {
      headers: {
        Authorization: `Bearer ${token}`,
        Accept: "application/json"
      }
    });

    if (!response.ok) {
  const details = await response.text();

  return res.status(502).json({
    error: "TMDB request failed",
    tmdb_status: response.status,
    details: details.slice(0, 500)
  });
}
    const data = await response.json();

    res.setHeader(
      "Cache-Control",
      "public, s-maxage=300, stale-while-revalidate=600"
    );

    return res.status(200).json({
      success: true,
      category: type,
      page: data.page,
      total_pages: data.total_pages,
      total_results: data.total_results,
      results: data.results.map(movie => ({
        id: movie.id,
        title: movie.title,
        overview: movie.overview,
        poster_url: movie.poster_path
          ? `https://image.tmdb.org/t/p/w500${movie.poster_path}`
          : null,
        backdrop_url: movie.backdrop_path
          ? `https://image.tmdb.org/t/p/w1280${movie.backdrop_path}`
          : null,
        release_date: movie.release_date,
        rating: movie.vote_average,
        language: movie.original_language,
        popularity: movie.popularity
      }))
    });

  } catch (error) {
    console.error("Movie API error:", error);

    return res.status(500).json({
      error: "Unable to load movies"
    });
  }
};
