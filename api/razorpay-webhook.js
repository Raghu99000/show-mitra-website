import crypto from "node:crypto";

export const config = { api: { bodyParser: false } };

const json = (res, status, body) => res.status(status).json(body);
const env = process.env;

async function rawBody(req) {
  const chunks = [];
  for await (const chunk of req) chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk));
  return Buffer.concat(chunks);
}

function dbHeaders() {
  const h = { apikey: env.SUPABASE_SERVICE_ROLE_KEY };
  if (env.SUPABASE_SERVICE_ROLE_KEY?.startsWith("eyJ")) {
    h.Authorization = "Bearer " + env.SUPABASE_SERVICE_ROLE_KEY;
  }
  return h;
}

async function db(path, options = {}) {
  return fetch(env.SUPABASE_URL + "/rest/v1/" + path, {
    ...options,
    headers: { ...dbHeaders(), ...(options.headers || {}) }
  });
}

export default async function handler(req, res) {
  if (req.method !== "POST") return json(res, 405, { error: "Use POST" });

  const webhookSecret = env.RAZORPAY_WEBHOOK_SECRET;
  if (!webhookSecret || !env.SUPABASE_URL || !env.SUPABASE_SERVICE_ROLE_KEY) {
    return json(res, 500, { error: "Webhook server configuration is incomplete." });
  }

  try {
    const raw = await rawBody(req);
    const received = String(req.headers["x-razorpay-signature"] || "");
    const expected = crypto.createHmac("sha256", webhookSecret).update(raw).digest("hex");
    const a = Buffer.from(expected);
    const b = Buffer.from(received);
    if (!received || a.length !== b.length || !crypto.timingSafeEqual(a, b)) {
      return json(res, 400, { error: "Invalid webhook signature." });
    }

    const event = JSON.parse(raw.toString("utf8"));
    if (!["payment.captured", "order.paid"].includes(event.event)) {
      return json(res, 200, { received: true, ignored: true });
    }

    const payment = event.payload?.payment?.entity;
    const order = event.payload?.order?.entity;
    const paymentId = payment?.id;
    const orderId = payment?.order_id || order?.id;
    if (!paymentId || !orderId) return json(res, 200, { received: true, ignored: true });
    if (payment && (payment.status !== "captured" || payment.currency !== "INR")) {
      return json(res, 200, { received: true, ignored: true });
    }

    // Event ticket bookings are finalized through the same idempotent database RPC
    // used by the customer checkout verification endpoint.
    const eventLookup = await db(
      "event_bookings?razorpay_order_id=eq." + encodeURIComponent(orderId) +
      "&select=id,payment_status,ticket_amount,ticket_quantity"
    );
    if (!eventLookup.ok) throw new Error("Could not look up event booking.");
    const eventBookings = await eventLookup.json();

    if (eventBookings[0]) {
      const booking = eventBookings[0];
      const key = env.RAZORPAY_KEY_ID || env.RAZORPAY_TEST_KEY_ID;
      const secret = env.RAZORPAY_KEY_SECRET || env.RAZORPAY_TEST_KEY_SECRET;
      if (!key || !secret) throw new Error("Razorpay API credentials are missing.");
      const auth = Buffer.from(key + ":" + secret).toString("base64");
      const paymentResponse = await fetch(
        "https://api.razorpay.com/v1/payments/" + encodeURIComponent(paymentId),
        { headers: { Authorization: "Basic " + auth } }
      );
      const verifiedPayment = await paymentResponse.json();
      const expectedAmount = Math.round((Number(booking.ticket_amount) +
        25 * Number(booking.ticket_quantity || 1) * 1.18) * 100);
      if (!paymentResponse.ok || verifiedPayment.order_id !== orderId ||
          verifiedPayment.amount !== expectedAmount || verifiedPayment.currency !== "INR" ||
          verifiedPayment.status !== "captured") {
        throw new Error("Captured event payment details do not match booking.");
      }
      const checkoutSignature = crypto.createHmac("sha256", secret)
        .update(orderId + "|" + paymentId).digest("hex");
      const finalized = await db("rpc/finalize_showmitra_event_razorpay", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          p_booking_id: booking.id,
          p_order_id: orderId,
          p_payment_id: paymentId,
          p_signature: checkoutSignature
        })
      });
      if (!finalized.ok) throw new Error("Could not finalize event ticket.");
      return json(res, 200, { received: true, event_booking_finalized: true });
    }

    // Movie bookings: confirm the booking, release the temporary seat expiry,
    // and credit the commission using the existing idempotent database RPC.
    const movieLookup = await db(
      "bookings?payment_reference=eq." + encodeURIComponent(orderId) +
      "&select=id,total_amount,payment_status,booking_status,quantity"
    );
    if (!movieLookup.ok) throw new Error("Could not look up movie booking.");
    const movieBookings = await movieLookup.json();
    if (!movieBookings[0]) return json(res, 200, { received: true, unmatched: true });

    const booking = movieBookings[0];
    const key = env.RAZORPAY_KEY_ID || env.RAZORPAY_TEST_KEY_ID;
    const secret = env.RAZORPAY_KEY_SECRET || env.RAZORPAY_TEST_KEY_SECRET;
    if (!key || !secret) throw new Error("Razorpay API credentials are missing.");
    const auth = Buffer.from(key + ":" + secret).toString("base64");
    const paymentResponse = await fetch(
      "https://api.razorpay.com/v1/payments/" + encodeURIComponent(paymentId),
      { headers: { Authorization: "Basic " + auth } }
    );
    const verifiedPayment = await paymentResponse.json();
    if (!paymentResponse.ok || verifiedPayment.order_id !== orderId ||
        verifiedPayment.amount !== Math.round(Number(booking.total_amount) * 100) ||
        verifiedPayment.currency !== "INR" || verifiedPayment.status !== "captured") {
      throw new Error("Captured movie payment details do not match booking.");
    }

    if (booking.payment_status !== "paid") {
      const updated = await db("bookings?id=eq." + encodeURIComponent(booking.id), {
        method: "PATCH",
        headers: { "Content-Type": "application/json", Prefer: "return=minimal" },
        body: JSON.stringify({
          payment_status: "paid",
          booking_status: "confirmed",
          payment_reference: paymentId
        })
      });
      if (!updated.ok) throw new Error("Could not confirm movie booking.");
    }

    const seats = await db("booked_seats?booking_id=eq." + encodeURIComponent(booking.id), {
      method: "PATCH",
      headers: { "Content-Type": "application/json", Prefer: "return=minimal" },
      body: JSON.stringify({ expires_at: null })
    });
    if (!seats.ok) throw new Error("Could not finalize booked seats.");

    const commission = await db("rpc/record_showmitra_commission", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ p_booking_id: String(booking.id), p_payment_id: paymentId })
    });
    if (!commission.ok) throw new Error("Booking confirmed; commission ledger update is pending.");

    return json(res, 200, { received: true, movie_booking_finalized: true });
  } catch (error) {
    console.error("Razorpay webhook error:", error);
    return json(res, 500, { error: "Webhook processing failed; Razorpay can retry delivery." });
  }
}