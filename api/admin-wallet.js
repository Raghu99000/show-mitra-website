const json=(res,status,body)=>res.status(status).json(body);
export default async function handler(req,res){
 if(req.method!=="GET")return json(res,405,{error:"Use GET method"});
 const SUPABASE_URL=process.env.SUPABASE_URL;
 const SUPABASE_SERVICE_ROLE_KEY=process.env.SUPABASE_SERVICE_ROLE_KEY;
 const SUPABASE_PUBLIC_KEY="sb_publishable_dBZQucklR1U4aR7oLVR-Jw__UPxqbJL";
 if(!SUPABASE_URL||!SUPABASE_SERVICE_ROLE_KEY)return json(res,500,{error:"Missing Supabase server environment variables."});
 const authHeader=req.headers.authorization||"";
 const token=authHeader.startsWith("Bearer ")?authHeader.slice(7):"";
 if(!token)return json(res,401,{error:"Please sign in again."});
 const adminHeaders={apikey:SUPABASE_SERVICE_ROLE_KEY,...(SUPABASE_SERVICE_ROLE_KEY.startsWith("eyJ")?{Authorization:"Bearer "+SUPABASE_SERVICE_ROLE_KEY}:{})};
 try{
  const auth=await fetch(SUPABASE_URL+"/auth/v1/user",{headers:{apikey:SUPABASE_PUBLIC_KEY,Authorization:"Bearer "+token}});
  if(!auth.ok)return json(res,401,{error:"Your session is invalid. Please sign in again."});
  const user=await auth.json();
  const roleRes=await fetch(SUPABASE_URL+"/rest/v1/user_roles?user_id=eq."+encodeURIComponent(user.id)+"&select=role",{
   headers:{apikey:SUPABASE_PUBLIC_KEY,Authorization:"Bearer "+token}
  });
  if(!roleRes.ok)throw new Error("Could not verify admin permissions: "+await roleRes.text());
  const roles=await roleRes.json();
  if(!roles.some(r=>r.role==="admin"))return json(res,403,{error:"Admin access required."});
  const get=async(path)=>{const r=await fetch(SUPABASE_URL+"/rest/v1/"+path,{headers:adminHeaders});if(!r.ok)throw new Error(await r.text());return r.json();};
  const [summary,transactions,withdrawals]=await Promise.all([
   get("showmitra_wallet_summary?select=*"),
   get("showmitra_wallet_transactions?select=*&order=created_at.desc&limit=100"),
   get("showmitra_withdrawal_requests?select=*&order=created_at.desc&limit=100")
  ]);
  return json(res,200,{summary,transactions,withdrawals});
 }catch(e){console.error("Admin wallet API:",e);return json(res,500,{error:"Wallet data could not be loaded. "+(e.message||"")});}
}