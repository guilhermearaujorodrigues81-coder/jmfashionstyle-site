-- Ative Cron e pg_net no Supabase. Crie no Vault os segredos studio_wa_url
-- (URL completa da função studio-wa) e studio_wa_secret (mesmo valor de STUDIO_WA_CRON_SECRET).
do $$
begin
 if not exists(select 1 from vault.decrypted_secrets where name='studio_wa_url'
   and decrypted_secret ~ '^https://[a-z0-9]+[.]supabase[.]co/functions/v1/studio-wa$')
 or not exists(select 1 from vault.decrypted_secrets where name='studio_wa_secret' and length(decrypted_secret)>=32)
 then raise exception 'Confira a URL e o segredo no Vault'; end if;
end $$;
select cron.schedule('studio-jm-wa','* * * * *',$job$
 select net.http_post(
 url:=(select decrypted_secret from vault.decrypted_secrets where name='studio_wa_url'),
 headers:=jsonb_build_object('Content-Type','application/json','x-studio-secret',
 (select decrypted_secret from vault.decrypted_secrets where name='studio_wa_secret')),
 body:='{}'::jsonb,timeout_milliseconds:=50000)
 where exists(select 1 from public.studio_wa_jobs where state='queued' and due_at<=now());
$job$);
