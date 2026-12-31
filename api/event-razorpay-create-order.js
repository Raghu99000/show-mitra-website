import crypto from "node:crypto";
const json=(res,status,body)=>res.status(status).json(body);
const env=process.env;
function dbHeaders(){const h={apikey:env.SUPABASE_SERVICE_ROLE_KEY};if(env.SUPABASE_SERVICE_ROLE_KEY?.startsWith("eyJ"))h.Authorization="Bearer "+env.SUPABASE_SERVICE_ROLE_KEY;return h;}
async function dbFetch(path,options={}){return fetch(env.SUPABASE_URL+"/rest/v1/"+path,{...options,headers:{...dbHeaders(),...(options.headers||{})}});}
export default async function handler(req,res){
 if(req.method!=="POST")return json(res,405,{error:"Use POST"});
 const token=String(req.headers.authorization||"").replace(/^Bearer\s+/i,"");
 const {event_id,ticket_type_id=null,quantity=1,mobile}=req.body||{};
 if(!token||!event_id||!Number.isInteger(quantity)||quantity<1||quantity>10||!/^[0-9]{10}$/.test(String(mobile||"")))return json(res,400,{error:"Booking details are incomplete."});
 const key=env.RAZORPAY_TEST_KEY_ID||env.RAZORPAY_KEY_ID,secret=env.RAZORPAY_TEST_KEY_SECRET||env.RAZORPAY_KEY_SECRET;
 if(!env.SUPABASE_URL||!env.SUPABASE_SERVICE_ROLE_KEY||!key||!secret)return json(res,500,{error:"Payment configuration is incomplete."});
 try{
  const ur=await fetch(env.SUPABASE_URL+"/auth/v1/user",{headers:{apikey:env.SUPABASE_SERVICE_ROLE_KEY,Authorization:"Bearer "+token}});
  if(!ur.ok)return json(res,401,{error:"Please log in again."});
  const user=await ur.json();
  const er=await dbFetch("events?id=eq."+encodeURIComponent(event_id)+"&select=id,title,starts_at,ends_at,price_from,status");
  if(!er.ok){const detail=await er.text();return json(res,502,{error:"Could not load event from Supabase.",details:detail.slice(0,500)});}
  const events=await er.json(),event=events[0];
  if(!event||event.status!=="published"||!event.starts_at||Date.parse(event.starts_at)<=Date.now())return json(res,400,{error:"This event is not available for booking."});
  let unit=Number(event.price_from),ticketName="General";
  if(ticket_type_id){
   const tr=await dbFetch("event_ticket_types?id=eq."+encodeURIComponent(ticket_type_id)+"&event_id=eq."+encodeURIComponent(event_id)+"&is_active=eq.true&select=id,ticket_name,price");
   const tickets=await tr.json();if(!tr.ok||!tickets[0])return json(res,400,{error:"Selected ticket type is unavailable."});
   unit=Number(tickets[0].price);ticketName=tickets[0].ticket_name;
  }
  if(!Number.isFinite(unit)||unit<=0)return json(res,400,{error:"Ticket price is invalid."});
  const customerName=user.user_metadata?.full_name||user.user_metadata?.name||(user.email||"Customer").split("@")[0];
  const id=crypto.randomUUID();
  const insert=await dbFetch("event_bookings",{method:"POST",headers:{"Content-Type":"application/json",Prefer:"return=representation"},body:JSON.stringify({id,event_id,ticket_type_id,user_id:user.id,customer_name:customerName,customer_mobile:String(mobile),customer_email:user.email||"",ticket_quantity:quantity,payment_status:"pending"})});
  const rows=await insert.json();if(!insert.ok)throw new Error(rows.message||"Could not create booking.");
  const booking=rows[0],platformFee=25*quantity,platformGst=platformFee*0.18,amount=Math.round((Number(booking.ticket_amount)+platformFee+platformGst)*100);
  if(!Number.isSafeInteger(amount)||amount<100)throw new Error("Invalid payment amount.");
  const auth=Buffer.from(key+":"+secret).toString("base64");
  const rr=await fetch("https://api.razorpay.com/v1/orders",{method:"POST",headers:{Authorization:"Basic "+auth,"Content-Type":"application/json"},body:JSON.stringify({amount,currency:"INR",receipt:id.slice(0,40),notes:{showmitra_event_booking_id:id}})});
  const order=await rr.json();if(!rr.ok)throw new Error(order.error?.description||"Razorpay order failed.");
  const saved=await dbFetch("event_bookings?id=eq."+id,{method:"PATCH",headers:{"Content-Type":"application/json",Prefer:"return=minimal"},body:JSON.stringify({razorpay_order_id:order.id})});
  if(!saved.ok)throw new Error("Could not link payment order to booking.");
  return json(res,200,{key_id:key,order_id:order.id,amount:order.amount,currency:order.currency,booking_id:id,event_title:event.title,ticket_name:ticketName,platform_fee_per_ticket:25,platform_gst_rate:18});
 }catch(e){return json(res,500,{error:e.message||"Unable to start payment."});}
}