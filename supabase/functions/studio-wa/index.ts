import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

function bodyFor(kind: string, phone: string, starts: string) {
  const digits=phone.replace(/\D/g,"");
  if(!/^(55)?[1-9][0-9]9[0-9]{8}$/.test(digits))return null;
  const date=new Date(starts), timeZone="America/Sao_Paulo";
  const params=[date.toLocaleDateString("pt-BR",{timeZone}),
    date.toLocaleTimeString("pt-BR",{timeZone,hour:"2-digit",minute:"2-digit",hourCycle:"h23"})];
  return {messaging_product:"whatsapp",to:digits.length===11?"55"+digits:digits,type:"template",
    template:{name:kind==="confirmed"?"studiojm_confirmado":"studiojm_lembrete",
      language:{code:"pt_BR"},components:[{type:"body",parameters:params.map(text=>({type:"text",text}))}]}};
}

Deno.serve(async req=>{
  const env=(name: string)=>Deno.env.get(name);
  const secret=env("STUDIO_WA_CRON_SECRET");
  if(req.method!=="POST" || !secret || req.headers.get("x-studio-secret")!==secret)
    return new Response("Unauthorized",{status:401});
  const token=env("STUDIO_WA_TOKEN"), number=env("STUDIO_WA_PHONE_ID");
  const version=env("META_GRAPH_VERSION");
  if(env("STUDIO_WA_ENABLED")!=="true" || !token || !number || !/^\d+$/.test(number) ||
     !version || !/^v\d+\.\d+$/.test(version))return Response.json({active:false});
  const db=createClient(env("SUPABASE_URL")!,env("SUPABASE_SERVICE_ROLE_KEY")!,{auth:{persistSession:false}});
  const active=await db.rpc("studio_wa_active");
  if(active.error || active.data!==true)return Response.json({active:false});
  let processed=0;
  const deadline=Date.now()+35000;
  while(processed<20 && Date.now()<deadline){
    const {data,error}=await db.rpc("studio_claim_wa");
    if(error)return new Response("Queue unavailable",{status:503});
    const row=data?.[0];
    if(!row)break;
    const body=bodyFor(row.kind,row.phone||"",row.starts_at);
    let state="skipped",provider_id=null,failure=null;
    if(body){
      try{
        const response=await fetch("https://graph.facebook.com/"+version+"/"+number+"/messages",{
          method:"POST",headers:{Authorization:"Bearer "+token,"Content-Type":"application/json"},
          body:JSON.stringify(body),signal:AbortSignal.timeout(8000)
        });
        const result=await response.json();
        provider_id=result.messages?.[0]?.id||null;
        state=response.ok && provider_id?"accepted":"failed";
        if(state==="failed")failure="Meta "+(result.error?.code||response.status);
      }catch{state="failed";failure="Resultado incerto. Conferir na Meta antes de reenviar."}
    }
    const saved=await db.from("studio_wa_jobs").update({state,provider_id,failure})
      .eq("id",row.job).eq("state","processing");
    if(saved.error)return new Response("Status unavailable",{status:503});
    processed++;
  }
  return Response.json({processed});
});
