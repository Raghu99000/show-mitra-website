
module.exports = async (req, res) => {
  try {
    if (req.method !== 'GET') {
      return res.status(405).json({
        success: false,
        error: 'Method not allowed'
      });
    }

    const SUPABASE_URL = process.env.SUPABASE_URL;
    const SUPABASE_KEY = process.env.SUPABASE_ANON_KEY;

    if (!SUPABASE_URL || !SUPABASE_KEY) {
      return res.status(500).json({
        success: false,
        error: 'Supabase environment variables are missing'
      });
    }

    if (req.query.states === '1') {
      const stateParams = new URLSearchParams({
        select: 'state',
        state: 'not.is.null',
        order: 'state.asc',
        limit: '2000'
      });

      const stateResponse = await fetch(
        `${SUPABASE_URL}/rest/v1/theatres?${stateParams}`,
        {
          headers: {
            apikey: SUPABASE_KEY,
            Authorization: `Bearer ${SUPABASE_KEY}`
          }
        }
      );

      const stateData = await stateResponse.json();

      if (!stateResponse.ok) {
        return res.status(stateResponse.status).json({
          success: false,
          error: stateData.message || 'Unable to load states'
        });
      }

      const states = [
        ...new Set(stateData.map(row => row.state).filter(Boolean))
      ].sort((a, b) => a.localeCompare(b));

      return res.status(200).json({ success: true, states });
    }

    const search = String(req.query.search || '')
      .trim().replace(/[,*()]/g, ' ').slice(0, 100);

    const city = String(req.query.city || '')
      .trim().replace(/[,*()]/g, ' ').slice(0, 100);

    const state = String(req.query.state || '')
      .trim().replace(/[,*()]/g, ' ').slice(0, 100);

    const page = Math.max(
      0,
      Math.min(10000, parseInt(req.query.page || '0', 10) || 0)
    );

    const limit = Math.max(
      1,
      Math.min(100, parseInt(req.query.limit || '60', 10) || 60)
    );

    const params = new URLSearchParams({
      select: 'id,name,city,address,state,latitude,longitude,brand,operator',
      order: 'name.asc',
      limit: String(limit),
      offset: String(page * limit)
    });

    if (city) params.set('city', `ilike.*${city}*`);
    if (state) params.set('state', `ilike.*${state}*`);

    if (search) {
      params.set(
        'or',
        `(name.ilike.*${search}*,city.ilike.*${search}*,state.ilike.*${search}*,address.ilike.*${search}*,brand.ilike.*${search}*,operator.ilike.*${search}*)`
      );
    }

    const response = await fetch(
      `${SUPABASE_URL}/rest/v1/theatres?${params}`,
      {
        headers: {
          apikey: SUPABASE_KEY,
          Authorization: `Bearer ${SUPABASE_KEY}`,
          Prefer: 'count=exact',
          Range: `${page * limit}-${page * limit + limit - 1}`
        }
      }
    );

    const data = await response.json();

    if (!response.ok) {
      return res.status(response.status).json({
        success: false,
        error: data.message || 'Unable to load theatres'
      });
    }

    const range = response.headers.get('content-range') || '';
    const countPart = range.split('/')[1];
    const total =
      countPart && countPart !== '*' ? Number(countPart) : data.length;

    return res.status(200).json({
      success: true,
      total,
      page,
      limit,
      theatres: data
    });

  } catch (error) {
    return res.status(500).json({
      success: false,
      error: error.message || 'Server error'
    });
  }
};
