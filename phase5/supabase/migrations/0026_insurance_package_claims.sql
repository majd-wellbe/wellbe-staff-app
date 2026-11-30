-- 0026 (30 Nov 2026, applied live as "insurance_package_claims")
-- A package sold on insurance is claimed ONCE, when its last session is done; the insurer pays about 90 days after the papers go (Majd).
-- insurance_claims.per_package marks those claims; app_ins_submit takes { pkg } for them (one claim per package).
-- Month claims (clients insured without a package, e.g. Anji) keep working as before: one per client and month.
-- Staff app: "Waiting from insurance" counts insured packages per package and never as cash until the claim is marked paid.
-- Also set live the same day (data, not schema):
--   insurance_packages: PKG-0272 MedNet 15%, PKG-0281 La Medical 15%, PKG-0312 Best Assistance 15% (price $400 -> $270)
--   staff joe pay: { "own": 8, "ownFrom": "2026-11-30" } = his own clients ("Client of Joe") pay the center, he gets their price per session minus $8 a person.
alter table public.insurance_claims add column if not exists per_package boolean not null default false;

create or replace function public.api_app_ins_submit(p jsonb) returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare me jsonb := app.need(array['owner', 'assistant']); cl uuid := app.ops_cid(p->>'cid'); mon text := left(coalesce(p->>'month', ''), 7); amt numeric := app.ops_num(p->'amount');
  sent date; lid text; ids uuid[]; pk uuid; pkl text := nullif(app.ops_clean(p->>'pkg', 40), '');
begin
  if mon !~ '^\d{4}-\d{2}$' then raise exception 'Month missing'; end if;
  if cl is null then raise exception 'Client % not found', upper(coalesce(p->>'cid', '')); end if;
  if pkl is not null then
    select id into pk from public.packages where legacy_id = pkl and client_id = cl;
    if pk is null then raise exception 'Package % not found', pkl; end if;
    if exists (select 1 from public.insurance_claims where per_package and pk = any(package_ids)) then raise exception 'This package is already submitted'; end if;
  elsif exists (select 1 from public.insurance_claims where client_id = cl and to_char(month, 'YYYY-MM') = mon and not per_package) then
    raise exception 'This month is already submitted';
  end if;
  if not coalesce(amt > 0, false) then raise exception 'Amount missing'; end if;
  sent := coalesce(app.ops_ymd(p->>'submitted'), app_today());
  lid := app.next_legacy('CLM', 'public.insurance_claims', 4);
  if pk is not null then ids := array[pk];
  else
    select coalesce(array_agg(k.id order by x.n), '{}') into ids from regexp_split_to_table(app.ops_clean(p->>'pkgs', 200), '[,\s]+') with ordinality x(v, n)
      join public.packages k on k.legacy_id = x.v;
  end if;
  insert into public.insurance_claims (legacy_id, client_id, insurer, month, sessions, amount_cents, package_ids, submitted, expected, reference, status, by_who, per_package)
  values (lid, cl, app.ops_clean(p->>'insurer', 60), (mon || '-01')::date, coalesce(app.ops_num(p->'sessions'), 0)::int, round(amt * 100), ids, sent, sent + 90,
          app.ops_clean(p->>'ref', 80), 'Submitted', me->>'name', pk is not null);
  return jsonb_build_object('id', lid, 'expected', sent + 90);
end $function$;
