import crypto from "node:crypto";

const json = (res, status, body) => res.status(status).json(body);

export default async function handler(req, res) {
  if (req.method !== "POST") return json(res, 405, { error: "Use POST method" });

  const { booking_id } = req.body || {};
  if (!booking_id || !/^[0-9a-f-]{36}$/i.test(booking_id)) {
    return json(res, 400, { error: "A valid booking ID is required." });
  }

  const { SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, RAZORPAY_KEY_ID, RAZORPAY_KEY_SECRET } = process.env;
  if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY || !RAZORPAY_KEY_ID || !RAZORPAY_KEY_SECRET) {
    return json(res, 500, { error: "Payment server environment variables are missing." });
  }

  try {
    // New Supabase sb_secret_* keys are API keys, not JWTs:
    // send them in apikey only. Legacy service_role JWTs need both headers.
    const supabaseHeaders = { apikey: SUPABASE_SERVICE_ROLE_KEY };
    if (SUPABASE_SERVICE_ROLE_KEY.startsWith("eyJ")) {
      supabaseHeaders.Authorization = `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`;
    }
    const db = await fetch(
      `${SUPABASE_URL}/rest/v1/bookings?id=eq.${encodeURIComponent(booking_id)}&select=id,total_amount,payment_status,booking_status,payment_reference`,
      { headers: supabaseHeaders }
    );
    if (!db.ok) {
      const dbError = await db.text();
      console.error("ShowMitra booking lookup failed:", db.status, dbError);
      let safeDiagnostic = "Supabase rejected the server credentials or table request.";
      try {
        const parsed = JSON.parse(dbError);
        safeDiagnostic = [parsed.code, parsed.message, parsed.details, parsed.hint]
          .filter(value => typeof value === "string" && value.length)
          .join(" — ")
          .slice(0, 700) || safeDiagnostic;
      } catch {
        safeDiagnostic = dbError.replace(/sb_(?:secret|publishable)_[^\s"']+/g, "[REDACTED]").slice(0, 700) || safeDiagnostic;
      }
      return json(res, 502, {
        error: "Could not load booking from Supabase.",
        diagnostic: `Supabase HTTP ${db.status}: ${safeDiagnostic}`
      });
    }
    const rows = await db.json();
    const booking = rows[0];
    if (!booking) return json(res, 404, { error: "Booking not found." });
    if (booking.payment_status === "paid" || booking.booking_status === "confirmed") {
      return json(res, 409, { error: "This booking is already paid." });
    }

    const amount = Math.round(Number(booking.total_amount) * 100);
    if (!Number.isSafeInteger(amount) || amount < 100) {
      return json(res, 400, { error: "Invalid booking amount." });
    }

    const auth = Buffer.from(`${RAZORPAY_KEY_ID}:${RAZORPAY_KEY_SECRET}`).toString("base64");
    const orderResponse = await fetch("https://api.razorpay.com/v1/orders", {
      method: "POST",
      headers: { Authorization: `Basic ${auth}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        amount,
        currency: "INR",
        receipt: String(booking.id).slice(0, 40),
        notes: { showmitra_booking_id: booking.id }
      })
    });
    const order = await orderResponse.json();
    if (!orderResponse.ok) {
      return json(res, 502, { error: order.error?.description || "Razorpay could not create the order." });
    }

    const saveOrder = await fetch(
      `${SUPABASE_URL}/rest/v1/bookings?id=eq.${encodeURIComponent(booking.id)}`,
      {
        method: "PATCH",
        headers: {
          ...supabaseHeaders,
          "Content-Type": "application/json",
          Prefer: "return=minimal"
        },
        body: JSON.stringify({ payment_reference: order.id })
      }
    );
    if (!saveOrder.ok) throw new Error("Could not link the payment order to the booking.");

    return json(res, 200, {
      key_id: RAZORPAY_KEY_ID,
      order_id: order.id,
      amount: order.amount,
      currency: order.currency,
      booking_id: booking.id,
      customer: {}
    });
  } catch (error) {
    return json(res, 500, { error: error.message || "Unable to start payment." });
  }
}
