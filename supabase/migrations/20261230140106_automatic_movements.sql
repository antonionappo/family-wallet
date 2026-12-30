alter table public.movements add column notes text check (notes is null or length(notes)<=2000);
-- Additive integration. A pending automatic expense is one real movement; a
-- discarded expense has only its immutable acquisition record left.
create table public.integration_devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  family_id uuid not null references public.families(id) on delete cascade,
  wallet_id uuid not null references public.wallets(id),
  source text not null check (source in ('apple_pay')),
  label text not null check (length(label) between 1 and 80),
  token_hash text not null unique,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now()+interval '365 days',
  revoked_at timestamptz,
  last_sent_at timestamptz,
  window_start timestamptz not null default now(),
  window_count integer not null default 0
);
create table public.automatic_movements (
  id uuid primary key default gen_random_uuid(),
  device_id uuid references public.integration_devices(id) on delete set null,
  family_id uuid not null references public.families(id) on delete cascade,
  acquired_by uuid not null references auth.users(id),
  source text not null check(source in ('apple_pay','bank','csv','receipt','other')),
  external_id text not null,
  original jsonb not null,
  merchant_key text not null,
  acquired_at timestamptz not null,
  received_at timestamptz not null default now(),
  movement_id uuid unique references public.movements(id) on delete set null,
  status text not null default 'pending' check(status in ('pending','confirmed','discarded')),
  needs_category boolean not null default true,
  reviewed_at timestamptz,
  reviewed_by uuid references auth.users(id),
  unique(acquired_by,source,external_id)
);
create index automatic_movements_family_status on public.automatic_movements(family_id,status,received_at desc);
create index automatic_movements_history on public.automatic_movements(acquired_by,merchant_key,reviewed_at desc) where status='confirmed';
create table public.integration_events (
  id bigint generated always as identity primary key,
  device_id uuid not null references public.integration_devices(id) on delete cascade,
  sent_at timestamptz not null default now(),
  code text not null
);
create index integration_events_device_time on public.integration_events(device_id,sent_at desc);
alter table public.integration_devices enable row level security;
alter table public.automatic_movements enable row level security;
alter table public.integration_events enable row level security;
revoke all on public.integration_devices,public.automatic_movements,public.integration_events from public,anon,authenticated;
grant select(id,user_id,family_id,wallet_id,source,label,created_at,expires_at,revoked_at,last_sent_at) on public.integration_devices to authenticated;
grant select on public.automatic_movements,public.integration_events to authenticated;
grant all on public.integration_devices,public.automatic_movements,public.integration_events to service_role;
grant usage,select on sequence public.integration_events_id_seq to service_role;
create policy device_read on public.integration_devices for select to authenticated using(user_id=(select auth.uid()));
create policy auto_read on public.automatic_movements for select to authenticated using(private.is_family_member(family_id));
create policy event_read on public.integration_events for select to authenticated using(exists(select 1 from public.integration_devices d where d.id=device_id and d.user_id=(select auth.uid())));

-- Keep existing creator-only permissions for normal entries. Pending automatic
-- records may be changed only through the transactional review operation.
create function private.is_pending_automatic(mid uuid) returns boolean language sql stable security definer set search_path='' as $$
  select exists(select 1 from public.automatic_movements a where a.movement_id=mid and a.status='pending' and private.is_family_member(a.family_id));
$$;
revoke all on function private.is_pending_automatic(uuid) from public,anon;
grant execute on function private.is_pending_automatic(uuid) to authenticated;
create policy pending_auto_no_update on public.movements as restrictive for update to authenticated using(not private.is_pending_automatic(id)) with check(not private.is_pending_automatic(id));
create policy pending_auto_no_delete on public.movements as restrictive for delete to authenticated using(not private.is_pending_automatic(id));

create function private.create_integration_device(wid uuid, device_label text) returns jsonb language plpgsql security definer set search_path='' as $$
declare uid uuid:=auth.uid(); w public.wallets%rowtype; tok text; did uuid;
begin
  if uid is null or device_label is null or length(trim(device_label)) not between 1 and 80 then raise exception 'Configurazione non valida'; end if;
  select * into w from public.wallets where id=wid and visibility='family' and not archived;
  if not found or not exists(select 1 from public.family_members where family_id=w.family_id and user_id=uid) then raise exception 'Portafoglio non disponibile'; end if;
  -- Serialize device creation for this family member, including device limit.
  perform 1 from public.family_members where family_id=w.family_id and user_id=uid for update;
  if (select count(*) from public.integration_devices where user_id=uid and family_id=w.family_id and revoked_at is null and expires_at>now())>=10 then raise exception 'Limite dispositivi raggiunto'; end if;
  tok:='fw_'||encode(extensions.gen_random_bytes(32),'hex');
  insert into public.integration_devices(user_id,family_id,wallet_id,source,label,token_hash) values(uid,w.family_id,w.id,'apple_pay',trim(device_label),encode(extensions.digest(tok,'sha256'),'hex')) returning id into did;
  return jsonb_build_object('id',did,'token',tok);
end; $$;
create function private.revoke_integration_device(did uuid) returns boolean language plpgsql security definer set search_path='' as $$
begin
  if auth.uid() is null then return false; end if;
  update public.integration_devices set revoked_at=now() where id=did and user_id=auth.uid() and revoked_at is null;
  return found;
end; $$;
create function public.create_integration_device(wid uuid, device_label text) returns jsonb language sql security invoker set search_path='' as $$ select private.create_integration_device(wid,device_label); $$;
create function public.revoke_integration_device(did uuid) returns boolean language sql security invoker set search_path='' as $$ select private.revoke_integration_device(did); $$;
revoke all on function private.create_integration_device(uuid,text),private.revoke_integration_device(uuid),public.create_integration_device(uuid,text),public.revoke_integration_device(uuid) from public,anon;
grant execute on function private.create_integration_device(uuid,text),private.revoke_integration_device(uuid),public.create_integration_device(uuid,text),public.revoke_integration_device(uuid) to authenticated;

-- Callable exclusively by the server-side function. Token restricted to
-- ingestion and bound to the current membership; no client-supplied user IDs.
create function public.ingest_automatic_movement(device_token text,payload jsonb) returns jsonb language plpgsql security invoker set search_path='' as $$
declare d public.integration_devices%rowtype; w public.wallets%rowtype; a public.automatic_movements%rowtype; merchant text; mk text; ext text; amt numeric; ts timestamptz; tt timestamptz; day date; cat text; descr text; person uuid; mid uuid; aid uuid; confident boolean:=false; result_code text:='accepted'; clean jsonb;
begin
  if device_token is null or device_token !~ '^fw_[a-f0-9]{64}$' then return jsonb_build_object('ok',false,'code','invalid_token'); end if;
  select * into d from public.integration_devices where token_hash=encode(extensions.digest(device_token,'sha256'),'hex') for update;
  if not found or d.revoked_at is not null or d.expires_at<=now() or not exists(select 1 from public.family_members where family_id=d.family_id and user_id=d.user_id) then return jsonb_build_object('ok',false,'code','invalid_token'); end if;
  if d.window_start>now()-interval '1 minute' and d.window_count>=60 then return jsonb_build_object('ok',false,'code','rate_limited'); end if;
  update public.integration_devices set last_sent_at=now(),window_start=case when window_start<=now()-interval '1 minute' then now() else window_start end,window_count=case when window_start<=now()-interval '1 minute' then 1 else window_count+1 end where id=d.id;
  -- Only whitelisted structured fields are persisted; never store the token.
  begin
    if jsonb_typeof(payload) is distinct from 'object' or octet_length(payload::text)>8192 or payload->>'source' is distinct from d.source or payload->>'currency' is distinct from 'EUR' or jsonb_typeof(payload->'amount') is distinct from 'number' then raise exception 'invalid'; end if;
    merchant:=trim(payload->>'merchant'); ext:=payload->>'external_id'; amt:=(payload->>'amount')::numeric;
    if merchant is null or length(merchant) not between 1 and 200 or ext is null or ext !~ '^[A-Za-z0-9_-]{16,128}$' or amt is null or amt<=0 or amt>1000000 or scale(amt)>2 or length(coalesce(payload->>'card',''))>200 or coalesce(payload->>'acquired_at','') !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})$' then raise exception 'invalid'; end if;
    ts:=(payload->>'acquired_at')::timestamptz;
    if nullif(payload->>'transaction_at','') is not null then
      if payload->>'transaction_at' !~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:\d{2})$' then raise exception 'invalid'; end if;
      tt:=(payload->>'transaction_at')::timestamptz;
    end if;
    if ts>now()+interval '10 minutes' or ts<now()-interval '730 days' or (tt is not null and (tt>ts+interval '10 minutes' or tt<now()-interval '730 days')) then raise exception 'invalid'; end if;
  exception when others then
    insert into public.integration_events(device_id,code) values(d.id,'invalid_payload');
    return jsonb_build_object('ok',false,'code','invalid_payload');
  end;
  clean:=jsonb_build_object('source',d.source,'external_id',ext,'amount',amt,'currency','EUR','merchant',merchant,'card',nullif(payload->>'card',''),'acquired_at',ts,'transaction_at',tt);
  -- Device locks serialize a device; this transaction lock additionally
  -- serializes a retry across two devices belonging to the same user.
  perform pg_advisory_xact_lock(hashtextextended(d.user_id::text||':'||d.source||':'||ext,0));
  select * into a from public.automatic_movements where acquired_by=d.user_id and source=d.source and external_id=ext;
  if found then
    result_code:=case when a.original=clean and a.family_id=d.family_id then 'duplicate' else 'id_conflict' end;
    insert into public.integration_events(device_id,code) values(d.id,result_code);
    return jsonb_build_object('ok',result_code='duplicate','code',result_code,'id',case when result_code='duplicate' then a.id else null end);
  end if;
  select * into w from public.wallets where id=d.wallet_id and family_id=d.family_id and visibility='family' and not archived;
  if not found then insert into public.integration_events(device_id,code) values(d.id,'invalid_wallet'); return jsonb_build_object('ok',false,'code','invalid_wallet'); end if;
  mk:=lower(regexp_replace(trim(merchant),'\s+',' ','g'));
  -- Learn from the user's latest validated acquisition of this merchant,
  -- falling back to exact description matches in their actual family history.
  select m.category,m.description,ww.id into cat,descr,mid from public.automatic_movements prev join public.movements m on m.id=prev.movement_id join public.wallets ww on ww.id=m.wallet_id
    where prev.family_id=d.family_id and prev.acquired_by=d.user_id and prev.merchant_key=mk and prev.status='confirmed' and ww.family_id=d.family_id and ww.visibility='family' and not ww.archived
    and exists(select 1 from public.wallet_categories c where c.family_id=d.family_id and not c.archived and c.name=m.category)
    order by prev.reviewed_at desc limit 1;
  if cat is null then
    select m.category,m.description,m.wallet_id into cat,descr,mid from public.movements m join public.wallets ww on ww.id=m.wallet_id
      where m.created_by=d.user_id and m.kind='expense' and m.transfer_id is null and ww.family_id=d.family_id and ww.visibility='family' and not ww.archived and lower(regexp_replace(trim(m.description),'\s+',' ','g'))=mk
      and not exists(select 1 from public.automatic_movements x where x.movement_id=m.id and x.status='pending')
      and exists(select 1 from public.wallet_categories c where c.family_id=d.family_id and not c.archived and c.name=m.category)
      order by m.occurred_on desc,m.id desc limit 1;
  end if;
  if cat is not null then confident:=true; select * into w from public.wallets where id=mid; else
    select name into cat from public.wallet_categories where family_id=d.family_id and not archived and lower(name)='altro' order by id limit 1;
  end if;
  select id into person from public.family_people where family_id=d.family_id and user_id=d.user_id and not archived order by id limit 1;
  day:=(coalesce(tt,ts) at time zone 'Europe/Rome')::date;
  insert into public.movements(wallet_id,created_by,description,amount,kind,category,occurred_on,spent_by,family_person_id)
    values(w.id,d.user_id,coalesce(descr,merchant),amt,'expense',coalesce(cat,''),day,d.user_id,person) returning id into mid;
  insert into public.automatic_movements(device_id,family_id,acquired_by,source,external_id,original,merchant_key,acquired_at,movement_id,needs_category)
    values(d.id,d.family_id,d.user_id,d.source,ext,clean,mk,ts,mid,not confident) returning id into aid;
  insert into public.integration_events(device_id,code) values(d.id,'accepted');
  return jsonb_build_object('ok',true,'code','accepted','id',aid);
end; $$;
revoke all on function public.ingest_automatic_movement(text,jsonb) from public,anon,authenticated;
grant execute on function public.ingest_automatic_movement(text,jsonb) to service_role;

-- Reviews are atomic. Membership is checked at the moment of review; the
-- target wallet must stay in the original family (no private wallet leakage).
create function private.review_automatic_movement(aid uuid, action text, changes jsonb default null) returns boolean language plpgsql security definer set search_path='' as $$
declare uid uuid:=auth.uid(); a public.automatic_movements%rowtype; m public.movements%rowtype; w public.wallets%rowtype;
begin
  if uid is null or action not in ('confirm','discard') then raise exception 'Operazione non autorizzata'; end if;
  select * into a from public.automatic_movements where id=aid and status='pending' for update;
  if not found or not exists(select 1 from public.family_members where family_id=a.family_id and user_id=uid) then raise exception 'Movimento non disponibile'; end if;
  select * into m from public.movements where id=a.movement_id for update;
  if not found then raise exception 'Movimento non disponibile'; end if;
  if action='discard' then
    update public.automatic_movements set status='discarded',reviewed_at=now(),reviewed_by=uid where id=aid;
    delete from public.movements where id=m.id;
    return true;
  end if;
  if changes is null and a.needs_category then raise exception 'Verifica la categoria prima di confermare'; end if;
  if changes is not null then
    m.wallet_id:=(changes->>'wallet_id')::uuid; m.category:=trim(changes->>'category'); m.description:=trim(changes->>'description');
    m.amount:=(changes->>'amount')::numeric; m.occurred_on:=(changes->>'occurred_on')::date;
    m.notes:=nullif(trim(changes->>'notes'),''); m.spent_by:=(changes->>'spent_by')::uuid; m.family_person_id:=nullif(changes->>'family_person_id','')::uuid;
  end if;
  select * into w from public.wallets where id=m.wallet_id and family_id=a.family_id and visibility='family' and not archived;
  if not found or m.amount is null or m.amount<=0 or m.amount>1000000 or scale(m.amount)>2 or m.occurred_on is null or coalesce(length(m.notes),0)>2000 or coalesce(length(m.description),0) not between 1 and 200 or not exists(select 1 from public.wallet_categories where family_id=a.family_id and not archived and name=m.category) or not exists(select 1 from public.family_members where family_id=a.family_id and user_id=m.spent_by) then raise exception 'Completa i dati del movimento'; end if;
  if (m.family_person_id is null and exists(select 1 from public.family_people where family_id=a.family_id and not archived)) or (m.family_person_id is not null and not exists(select 1 from public.family_people where id=m.family_person_id and family_id=a.family_id and not archived and (user_id is null or user_id=m.spent_by))) then raise exception 'Verifica il familiare'; end if;
  update public.movements set wallet_id=m.wallet_id,category=m.category,description=m.description,amount=m.amount,occurred_on=m.occurred_on,spent_by=m.spent_by,family_person_id=m.family_person_id,notes=m.notes where id=m.id;
  update public.automatic_movements set status='confirmed',needs_category=false,reviewed_at=now(),reviewed_by=uid where id=aid;
  return true;
end; $$;
create function public.review_automatic_movement(aid uuid,action text,changes jsonb default null) returns boolean language sql security invoker set search_path='' as $$ select private.review_automatic_movement(aid,action,changes); $$;
create function public.confirm_automatic_movements(ids uuid[]) returns integer language plpgsql security invoker set search_path='' as $$
declare aid uuid; n integer:=0;
begin
  if ids is null or cardinality(ids) not between 1 and 100 then raise exception 'Selezione non valida'; end if;
  for aid in select distinct unnest(ids) order by 1 loop perform private.review_automatic_movement(aid,'confirm',null); n:=n+1; end loop;
  return n;
end; $$;
revoke all on function private.review_automatic_movement(uuid,text,jsonb),public.review_automatic_movement(uuid,text,jsonb),public.confirm_automatic_movements(uuid[]) from public,anon;
grant execute on function private.review_automatic_movement(uuid,text,jsonb),public.review_automatic_movement(uuid,text,jsonb),public.confirm_automatic_movements(uuid[]) to authenticated;
