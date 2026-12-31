import crypto from "node:crypto";
const json=(res,status,body)=>res.status(status).json(body);
const env=process.env;
function headers(){const h={apikey:env.SUPABASE_SERVICE_ROLE_KEY};if(env.SUPABASE_SERVICE_ROLE_KEY?.startsWith("eyJ"))h.Authorization="Bearer "+env.SUPABASE_SERVICE_ROLE_KEY;return h;}
export default async function handler(req,res){
 if(req.method!=="POST")return json(res,405,{error:"Use POST"});
 const token=String(req.headers.authorization||"").replace(/^Bearer\s+/i,"");
 const {booking_id,razorpay_order_id,razorpay_payment_id,razorpay_signature}=req.body||{};
 if(!token||![booking_id,razorpay_order_id,razorpay_payment_id,razorpay_signature].every(v=>typeof v==="string"&&v))return json(res,400,{error:"Payment verification details are incomplete."});
 const key=env.RAZORPAY_TEST_KEY_ID||env.RAZORPAY_KEY_ID,secret=env.RAZORPAY_TEST_KEY_SECRET||env.RAZORPAY_KEY_SECRET;
 try{
  const ur=await fetch(env.SUPABASE_URL+"/auth/v1/user",{headers:{apikey:env.SUPABASE_SERVICE_ROLE_KEY,Authorization:"Bearer "+token}});
  if(!ur.ok)return json(res,401,{error:"Please log in again."});
  const user=await ur.json();
  const br=await fetch(env.SUPABASE_URL+"/rest/v1/event_bookings?id=eq."+encodeURIComponent(booking_id)+"&select=id,user_id,ticket_amount,ticket_quantity,payment_status,razorpay_order_id",{headers:headers()});
  if(!br.ok)return json(res,502,{error:"Could not load booking."});
  const booking=(await br.json())[0];
  if(!booking||booking.user_id!==user.id)return json(res,404,{error:"Booking not found."});
  if(booking.payment_status==="approved")return json(res,200,{success:true,ticket_code:null});
  if(booking.razorpay_order_id!==razorpay_order_id)return json(res,400,{error:"Payment order does not match booking."});
  const expected=crypto.createHmac("sha256",secret).update(razorpay_order_id+"|"+razorpay_payment_id).digest("hex");
  const a=Buffer.from(expected),b=Buffer.from(razorpay_signature);
  if(a.length!==b.length||!crypto.timingSafeEqual(a,b))return json(res,400,{error:"Payment signature verification failed."});
  const auth=Buffer.from(key+":"+secret).toString("base64");
  const pr=await fetch("https://api.razorpay.com/v1/payments/"+encodeURIComponent(razorpay_payment_id),{headers:{Authorization:"Basic "+auth}});
  const payment=await pr.json();
  if(!pr.ok||payment.order_id!==razorpay_order_id||payment.amount!==Math.round((Number(booking.ticket_amount)+(25*Number(booking.ticket_quantity||1))*1.18)*100)||payment.currency!=="INR"||payment.status!=="captured")return json(res,400,{error:"Payment is not captured or amount does not match. If money was deducted, do not pay again; contact support."});
  const rpc=await fetch(env.SUPABASE_URL+"/rest/v1/rpc/finalize_showmitra_event_razorpay",{method:"POST",headers:{...headers(),"Content-Type":"application/json"},body:JSON.stringify({p_booking_id:booking_id,p_order_id:razorpay_order_id,p_payment_id:razorpay_payment_id,p_signature:razorpay_signature})});
  const result=await rpc.json();if(!rpc.ok)throw new Error(result.message||"Payment captured but ticket finalization needs support.");
  return json(res,200,{success:true,ticket_code:result.ticket_code});
 }catch(e){return json(res,500,{error:e.message||"Payment verification failed."});}
}