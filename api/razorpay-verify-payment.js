import crypto from "node:crypto";

const json = (res, status, body) => res.status(status).json(body);

export default async function handler(req, res) {
  if (req.method !== "POST") return json(res, 405, { error: "Use POST method" });

  const { booking_id, razorpay_order_id, razorpay_payment_id, razorpay_signature } = req.body || {};
  if (![booking_id, razorpay_order_id, razorpay_payment_id, razorpay_signature].every(v => typeof v === "string" && v.length)) {
    return json(res, 400, { error: "Payment verification details are incomplete." });
  }

  const { SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, RAZORPAY_KEY_ID, RAZORPAY_KEY_SECRET } = process.env;
  if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY || !RAZORPAY_KEY_ID || !RAZORPAY_KEY_SECRET) {
    return json(res, 500, { error: "Payment server environment variables are missing." });
  }

  try {
    // New Supabase sb_secret_* keys are API keys, not JWTs:
    // send them in apikey only. Legacy service_role JWTs need both headers.
    const dbHeaders = { apikey: SUPABASE_SERVICE_ROLE_KEY };
    if (SUPABASE_SERVICE_ROLE_KEY.startsWith("eyJ")) {
      dbHeaders.Authorization = `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`;
    }
    const db = await fetch(
      `${SUPABASE_URL}/rest/v1/bookings?id=eq.${encodeURIComponent(booking_id)}&select=id,total_amount,quantity,payment_status,booking_status,payment_reference`,
      { headers: dbHeaders }
    );
    if (!db.ok) throw new Error("Could not load booking.");
    const rows = await db.json();
    const booking = rows[0];
    if (!booking) return json(res, 404, { error: "Booking not found." });
    if (booking.payment_status === "paid") {
      // A previous verification may have marked the booking paid but failed
      // before crediting the wallet. Retry the idempotent wallet credit.
      if (booking.payment_reference !== razorpay_payment_id) {
        return json(res, 400, { error: "This booking is already paid with a different payment reference." });
      }
      const walletRetry = await fetch(`${SUPABASE_URL}/rest/v1/rpc/record_showmitra_commission`, {
        method: "POST",
        headers: { ...dbHeaders, "Content-Type": "application/json" },
        body: JSON.stringify({
          p_booking_id: String(booking.id),
          p_payment_id: razorpay_payment_id
        })
      });
      if (!walletRetry.ok) {
        const detail = await walletRetry.text();
        console.error("Wallet credit retry failed:", detail);
        return json(res, 500, { error: "Booking is paid, but wallet credit is pending. Please retry verification; do not pay again." });
      }
      return json(res, 200, { success: true, booking_id, wallet_credited: true });
    }

    if (booking.payment_reference !== razorpay_order_id) {
      return json(res, 400, { error: "Payment order does not match this booking." });
    }

    const expected = crypto
      .createHmac("sha256", RAZORPAY_KEY_SECRET)
      .update(`${razorpay_order_id}|${razorpay_payment_id}`)
      .digest("hex");
    const a = Buffer.from(expected);
    const b = Buffer.from(razorpay_signature);
    if (a.length !== b.length || !crypto.timingSafeEqual(a, b)) {
      return json(res, 400, { error: "Payment signature verification failed." });
    }

    const auth = Buffer.from(`${RAZORPAY_KEY_ID}:${RAZORPAY_KEY_SECRET}`).toString("base64");
    const paymentResponse = await fetch(
      `https://api.razorpay.com/v1/payments/${encodeURIComponent(razorpay_payment_id)}`,
      { headers: { Authorization: `Basic ${auth}` } }
    );
    const payment = await paymentResponse.json();
    if (!paymentResponse.ok) throw new Error(payment.error?.description || "Could not verify payment with Razorpay.");

    const expectedAmount = Math.round(Number(booking.total_amount) * 100);
    if (
      payment.order_id !== razorpay_order_id ||
      payment.amount !== expectedAmount ||
      payment.currency !== "INR" ||
      payment.status !== "captured"
    ) {
      return json(res, 400, { error: "Payment is not captured or the amount does not match. Please contact ShowMitra support if money was deducted." });
    }

    const update = await fetch(
      `${SUPABASE_URL}/rest/v1/bookings?id=eq.${encodeURIComponent(booking.id)}`,
      {
        method: "PATCH",
        headers: {
          ...dbHeaders,
          "Content-Type": "application/json",
          Prefer: "return=minimal"
        },
        body: JSON.stringify({
          payment_status: "paid",
          booking_status: "confirmed",
          payment_reference: razorpay_payment_id
        })
      }
    );
    if (!update.ok) throw new Error("Payment was captured, but ShowMitra could not update the booking. Contact support with payment ID " + razorpay_payment_id);

    // Keep the seats permanently booked once payment is confirmed.
    const seatUpdate = await fetch(
      `${SUPABASE_URL}/rest/v1/booked_seats?booking_id=eq.${encodeURIComponent(booking.id)}`,
      {
        method: "PATCH",
        headers: {
          ...dbHeaders,
          "Content-Type": "application/json",
          Prefer: "return=minimal"
        },
        body: JSON.stringify({ expires_at: null })
      }
    );
    if (!seatUpdate.ok) {
      console.error("Could not finalize seat holds for paid booking", booking.id, await seatUpdate.text());
    }

    // Credit ShowMitra's ₹20-per-ticket platform-fee ledger only after Razorpay capture
    // and booking confirmation. The database function prevents duplicate credits.
    const walletResponse = await fetch(
      `${SUPABASE_URL}/rest/v1/rpc/record_showmitra_commission`,
      {
        method: "POST",
        headers: {
          ...dbHeaders,
          "Content-Type": "application/json"
        },
        body: JSON.stringify({
          p_booking_id: String(booking.id),
          p_payment_id: razorpay_payment_id
        })
      }
    );
    if (!walletResponse.ok) {
      const detail = await walletResponse.text();
      console.error("Booking paid but wallet credit failed:", detail);
      return json(res, 500, {
        error: "Payment is confirmed, but ShowMitra wallet credit is pending. Please retry verification; do not pay again.",
        booking_id: booking.id,
        payment_id: razorpay_payment_id
      });
    }

    return json(res, 200, {
      success: true,
      booking_id: booking.id,
      payment_id: razorpay_payment_id,
      wallet_credited: true
    });
  } catch (error) {
    return json(res, 500, { error: error.message || "Payment verification failed." });
  }
}
