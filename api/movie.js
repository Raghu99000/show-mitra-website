
module.exports = async (req, res) => {
  try {
    if (req.method !== "GET") {
      return res.status(405).json({
        success: false,
        error: "Method not allowed"
      });
    }

    const token = process.env.TMDB_READ_ACCESS_TOKEN;
    const id = String(req.query.id || "").trim();

    if (!token) {
      return res.status(500).json({
        success: false,
        error: "TMDB token missing in Vercel"
      });
    }

    if (!/^\d+$/.test(id)) {
      return res.status(400).json({
        success: false,
        error: "Valid movie ID is required"
      });
    }

    const response = await fetch(
      `https://api.themoviedb.org/3/movie/${id}?language=en-IN`,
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
        error: "Movie details not found"
      });
    }

    const movie = await response.json();

    return res.status(200).json({
      success: true,
      movie: {
        id: movie.id,
        title: movie.title,
        overview: movie.overview,
        release_date: movie.release_date,
        rating: movie.vote_average,
        language: movie.original_language,
        genres: (movie.genres || []).map(g => g.name),
        runtime: movie.runtime,
        poster_url: movie.poster_path
          ? `https://image.tmdb.org/t/p/w500${movie.poster_path}`
          : null,
        backdrop_url: movie.backdrop_path
          ? `https://image.tmdb.org/t/p/w1280${movie.backdrop_path}`
          : null
      }
    });

  } catch (error) {
    console.error("Movie details error:", error);

    return res.status(500).json({
      success: false,
      error: "Unable to load movie details"
    });
  }
};
