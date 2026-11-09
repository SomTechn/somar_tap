-- =====================================================================
-- Somar Tap · Fase 0 · Esquema base
-- Planes, comercios, suscripciones, pagos de plan y super-admin.
-- Todo cambio sensible (crear negocio, pagar, aprobar) pasa por
-- funciones RPC con SECURITY DEFINER, así las reglas RLS quedan simples
-- y el navegador nunca escribe directo en tablas críticas.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. PLANES
-- ---------------------------------------------------------------------
create table public.plans (
  id            text primary key,              -- vitrina | emprendedor | negocio | pro
  name          text    not null,
  price_month   numeric(10,2) not null default 0,
  price_year    numeric(10,2) not null default 0,
  max_products  integer,                       -- null = ilimitado
  max_users     integer not null default 1,
  max_branches  integer not null default 1,
  features      text[]  not null default '{}', -- claves que usa plan_allows()
  sort_order    integer not null default 0
);

insert into public.plans (id, name, price_month, price_year, max_products, max_users, max_branches, features, sort_order) values
  ('vitrina',     'Vitrina',       0,    0,   30,  1,  1,
     array['catalogo','pedido_whatsapp'], 1),
  ('emprendedor', 'Emprendedor',  199, 1990, 200,  1,  1,
     array['catalogo','pedido_whatsapp','marca_propia','variantes','pedidos_panel','ticket_digital'], 2),
  ('negocio',     'Negocio',      449, 4490, null, 3,  1,
     array['catalogo','pedido_whatsapp','marca_propia','variantes','pedidos_panel','ticket_digital',
           'seguimiento_vivo','ticket_impreso','roles','clientes_puntos','cupones','envios','reportes'], 3),
  ('pro',         'Pro',          899, 8990, null, 10, 2,
     array['catalogo','pedido_whatsapp','marca_propia','variantes','pedidos_panel','ticket_digital',
           'seguimiento_vivo','ticket_impreso','roles','clientes_puntos','cupones','envios','reportes',
           'pantalla_cocina','modo_totem','inventario','sucursales','dominio_propio'], 4);

-- ---------------------------------------------------------------------
-- 2. SUPER-ADMIN DE LA PLATAFORMA
-- ---------------------------------------------------------------------
create table public.platform_admins (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create or replace function public.is_platform_admin()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.platform_admins where user_id = (select auth.uid()));
$$;

-- ---------------------------------------------------------------------
-- 3. COMERCIOS
-- ---------------------------------------------------------------------
create sequence public.business_code_seq start 100;

create table public.businesses (
  id             uuid primary key default gen_random_uuid(),
  owner_id       uuid not null references auth.users(id) on delete restrict,
  business_code  integer not null unique default nextval('public.business_code_seq'),
  name           text not null check (char_length(name) between 2 and 80),
  slug           text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and char_length(slug) between 3 and 40),
  rubro          text not null default 'comida'
                 check (rubro in ('comida','ropa','zapatos','accesorios','servicios','otros')),
  whatsapp       text not null check (whatsapp ~ '^[0-9]{8,15}$'),
  description    text,
  address        text,
  logo_url       text,
  primary_color  text not null default '#0f766e' check (primary_color ~ '^#[0-9a-fA-F]{6}$'),
  accent_color   text not null default '#f59e0b' check (accent_color  ~ '^#[0-9a-fA-F]{6}$'),
  active         boolean not null default true,
  created_at     timestamptz not null default now()
);

create index businesses_owner_idx on public.businesses(owner_id);

-- Slugs que chocan con páginas de la app
create table public.reserved_slugs (slug text primary key);
insert into public.reserved_slugs (slug) values
  ('admin'),('panel'),('ingresar'),('registro'),('login'),('registrar'),('api'),('app'),
  ('planes'),('precios'),('ayuda'),('soporte'),('terminos'),('privacidad'),('assets'),
  ('p'),('t'),('ticket'),('pedido'),('pedidos'),('tienda'),('somar'),('somartap'),('www');

-- ---------------------------------------------------------------------
-- 4. SUSCRIPCIONES (una por comercio)
-- ---------------------------------------------------------------------
create table public.subscriptions (
  business_id        uuid primary key references public.businesses(id) on delete cascade,
  plan_id            text not null references public.plans(id) default 'vitrina',
  status             text not null default 'trial'
                     check (status in ('trial','active','expired','canceled')),
  trial_ends_at      timestamptz,
  current_period_end timestamptz,
  founder_price      boolean not null default false,  -- precio fundador en plan Negocio
  updated_at         timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- 5. PAGOS DE PLAN (transferencia, depósito o Tigo Money con comprobante)
-- ---------------------------------------------------------------------
create table public.payments (
  id            uuid primary key default gen_random_uuid(),
  business_id   uuid not null references public.businesses(id) on delete cascade,
  plan_id       text not null references public.plans(id),
  period        text not null check (period in ('mensual','anual')),
  amount        numeric(10,2) not null,
  method        text not null check (method in ('transferencia','deposito','tigo_money','efectivo')),
  reference     text,
  receipt_path  text,                      -- ruta en el bucket privado 'receipts'
  status        text not null default 'pendiente'
                check (status in ('pendiente','aprobado','rechazado')),
  admin_note    text,
  reviewed_by   uuid references auth.users(id),
  reviewed_at   timestamptz,
  created_at    timestamptz not null default now()
);

create index payments_business_idx on public.payments(business_id);
create index payments_status_idx   on public.payments(status);

-- ---------------------------------------------------------------------
-- 6. LÓGICA DE PLANES
-- ---------------------------------------------------------------------

-- Plan que realmente aplica hoy: prueba vigente → Negocio;
-- pagado y dentro del período + 5 días de gracia → su plan; si no → Vitrina.
create or replace function public.effective_plan(p_business_id uuid)
returns text
language sql stable security definer set search_path = ''
as $$
  select coalesce((
    select case
      when s.status = 'trial'  and s.trial_ends_at > now() then 'negocio'
      when s.status = 'active' and s.current_period_end + interval '5 days' > now() then s.plan_id
      else null
    end
    from public.subscriptions s
    where s.business_id = p_business_id
  ), 'vitrina');
$$;

create or replace function public.plan_allows(p_business_id uuid, p_feature text)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select p_feature = any(p.features)
  from public.plans p
  where p.id = public.effective_plan(p_business_id);
$$;

-- ¿El slug está libre? (lo usa el formulario de registro, también sin sesión)
create or replace function public.slug_available(p_slug text)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select p_slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'
     and char_length(p_slug) between 3 and 40
     and not exists (select 1 from public.businesses where slug = p_slug)
     and not exists (select 1 from public.reserved_slugs where slug = p_slug);
$$;

-- Crear el negocio del usuario que inició sesión + 14 días de prueba del plan Negocio
create or replace function public.register_business(
  p_name text, p_slug text, p_rubro text, p_whatsapp text
)
returns public.businesses
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_biz public.businesses;
begin
  if v_uid is null then
    raise exception 'Debes iniciar sesión' using errcode = '28000';
  end if;
  if exists (select 1 from public.businesses where owner_id = v_uid) then
    raise exception 'Ya tienes un negocio registrado' using errcode = 'P0001';
  end if;
  if not public.slug_available(lower(trim(p_slug))) then
    raise exception 'Esa dirección ya está en uso o no es válida' using errcode = 'P0002';
  end if;

  insert into public.businesses (owner_id, name, slug, rubro, whatsapp)
  values (v_uid, trim(p_name), lower(trim(p_slug)), p_rubro, regexp_replace(p_whatsapp, '[^0-9]', '', 'g'))
  returning * into v_biz;

  insert into public.subscriptions (business_id, plan_id, status, trial_ends_at)
  values (v_biz.id, 'negocio', 'trial', now() + interval '14 days');

  return v_biz;
end;
$$;

-- El comercio reporta un pago; el monto lo calcula el servidor, no el navegador
create or replace function public.submit_payment(
  p_plan_id text, p_period text, p_method text, p_reference text, p_receipt_path text
)
returns public.payments
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_biz uuid;
  v_amount numeric(10,2);
  v_founder boolean;
  v_pay public.payments;
begin
  select id into v_biz from public.businesses where owner_id = v_uid;
  if v_biz is null then
    raise exception 'No tienes un negocio registrado' using errcode = 'P0001';
  end if;
  if p_plan_id = 'vitrina' then
    raise exception 'El plan Vitrina es gratis' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.payments where business_id = v_biz and status = 'pendiente') then
    raise exception 'Ya tienes un pago en revisión' using errcode = 'P0001';
  end if;
  if p_receipt_path is not null and p_receipt_path not like v_biz::text || '/%' then
    raise exception 'Comprobante inválido' using errcode = 'P0001';
  end if;

  select founder_price into v_founder from public.subscriptions where business_id = v_biz;

  select case when p_period = 'anual' then price_year else price_month end
    into v_amount from public.plans where id = p_plan_id;
  if v_amount is null then
    raise exception 'Plan no válido' using errcode = 'P0001';
  end if;
  if coalesce(v_founder, false) and p_plan_id = 'negocio' then
    v_amount := case when p_period = 'anual' then 3490 else 349 end;
  end if;

  insert into public.payments (business_id, plan_id, period, amount, method, reference, receipt_path)
  values (v_biz, p_plan_id, p_period, v_amount, p_method, nullif(trim(p_reference), ''), p_receipt_path)
  returning * into v_pay;

  return v_pay;
end;
$$;

-- Super-admin aprueba: activa el plan y extiende el período desde la fecha mayor
create or replace function public.approve_payment(p_payment_id uuid, p_note text default null)
returns public.subscriptions
language plpgsql security definer set search_path = ''
as $$
declare
  v_pay public.payments;
  v_sub public.subscriptions;
  v_start timestamptz;
begin
  if not public.is_platform_admin() then
    raise exception 'Solo administradores' using errcode = '42501';
  end if;

  select * into v_pay from public.payments where id = p_payment_id for update;
  if v_pay.id is null or v_pay.status <> 'pendiente' then
    raise exception 'El pago no está pendiente' using errcode = 'P0001';
  end if;

  update public.payments
     set status = 'aprobado', admin_note = p_note, reviewed_by = (select auth.uid()), reviewed_at = now()
   where id = p_payment_id;

  select * into v_sub from public.subscriptions where business_id = v_pay.business_id for update;
  v_start := greatest(now(), coalesce(v_sub.current_period_end, now()));

  update public.subscriptions
     set plan_id = v_pay.plan_id,
         status = 'active',
         current_period_end = v_start + case when v_pay.period = 'anual' then interval '12 months' else interval '1 month' end,
         updated_at = now()
   where business_id = v_pay.business_id
  returning * into v_sub;

  return v_sub;
end;
$$;

create or replace function public.reject_payment(p_payment_id uuid, p_note text)
returns public.payments
language plpgsql security definer set search_path = ''
as $$
declare v_pay public.payments;
begin
  if not public.is_platform_admin() then
    raise exception 'Solo administradores' using errcode = '42501';
  end if;
  update public.payments
     set status = 'rechazado', admin_note = p_note, reviewed_by = (select auth.uid()), reviewed_at = now()
   where id = p_payment_id and status = 'pendiente'
  returning * into v_pay;
  if v_pay.id is null then
    raise exception 'El pago no está pendiente' using errcode = 'P0001';
  end if;
  return v_pay;
end;
$$;

-- Super-admin: cambiar plan o precio fundador a mano (soporte, cortesías)
create or replace function public.admin_set_subscription(
  p_business_id uuid, p_plan_id text, p_status text, p_period_end timestamptz, p_founder boolean
)
returns public.subscriptions
language plpgsql security definer set search_path = ''
as $$
declare v_sub public.subscriptions;
begin
  if not public.is_platform_admin() then
    raise exception 'Solo administradores' using errcode = '42501';
  end if;
  update public.subscriptions
     set plan_id = p_plan_id, status = p_status, current_period_end = p_period_end,
         founder_price = p_founder, updated_at = now()
   where business_id = p_business_id
  returning * into v_sub;
  return v_sub;
end;
$$;

-- ---------------------------------------------------------------------
-- 7. SEGURIDAD (RLS)
-- ---------------------------------------------------------------------
alter table public.plans           enable row level security;
alter table public.platform_admins enable row level security;
alter table public.businesses      enable row level security;
alter table public.reserved_slugs  enable row level security;
alter table public.subscriptions   enable row level security;
alter table public.payments        enable row level security;

-- Planes: lectura pública (página de precios)
create policy "planes visibles para todos" on public.plans
  for select to anon, authenticated using (true);

-- Super-admins: cada uno ve solo su fila
create policy "admin ve su fila" on public.platform_admins
  for select to authenticated using (user_id = (select auth.uid()));

-- Negocios: lectura pública de los activos (catálogo), dueño y admin ven todo lo suyo
create policy "negocios activos son publicos" on public.businesses
  for select to anon, authenticated
  using (active or owner_id = (select auth.uid()) or (select public.is_platform_admin()));

create policy "dueño edita su negocio" on public.businesses
  for update to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

create policy "admin edita negocios" on public.businesses
  for update to authenticated
  using ((select public.is_platform_admin()));

-- El dueño solo puede cambiar estas columnas (no slug, código ni dueño)
revoke update on public.businesses from authenticated, anon;
grant update (name, rubro, whatsapp, description, address, logo_url, primary_color, accent_color)
  on public.businesses to authenticated;

-- Suscripciones: el dueño ve la suya; los cambios van por RPC
create policy "dueño ve su suscripcion" on public.subscriptions
  for select to authenticated
  using (
    business_id in (select id from public.businesses where owner_id = (select auth.uid()))
    or (select public.is_platform_admin())
  );

-- Pagos: el dueño ve los suyos; se crean y aprueban por RPC
create policy "dueño ve sus pagos" on public.payments
  for select to authenticated
  using (
    business_id in (select id from public.businesses where owner_id = (select auth.uid()))
    or (select public.is_platform_admin())
  );

-- Las funciones solo las ejecutan quienes deben
revoke execute on function public.register_business(text,text,text,text)          from public, anon;
revoke execute on function public.submit_payment(text,text,text,text,text)         from public, anon;
revoke execute on function public.approve_payment(uuid,text)                       from public, anon;
revoke execute on function public.reject_payment(uuid,text)                        from public, anon;
revoke execute on function public.admin_set_subscription(uuid,text,text,timestamptz,boolean) from public, anon;
grant  execute on function public.register_business(text,text,text,text)          to authenticated;
grant  execute on function public.submit_payment(text,text,text,text,text)         to authenticated;
grant  execute on function public.approve_payment(uuid,text)                       to authenticated;
grant  execute on function public.reject_payment(uuid,text)                        to authenticated;
grant  execute on function public.admin_set_subscription(uuid,text,text,timestamptz,boolean) to authenticated;

-- ---------------------------------------------------------------------
-- 8. STORAGE
-- media    → público (logos y fotos de productos, Fase 1)
-- receipts → privado (comprobantes de pago; solo dueño y admin)
-- Las rutas siempre empiezan con el id del negocio: <business_id>/archivo
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('media',    'media',    true,  2097152, array['image/jpeg','image/png','image/webp']),
  ('receipts', 'receipts', false, 4194304, array['image/jpeg','image/png','image/webp','application/pdf'])
on conflict (id) do nothing;

create policy "media: dueño sube a su carpeta" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'media'
    and (storage.foldername(name))[1] in (select id::text from public.businesses where owner_id = (select auth.uid()))
  );

create policy "media: dueño reemplaza o borra lo suyo" on storage.objects
  for update to authenticated
  using (
    bucket_id = 'media'
    and (storage.foldername(name))[1] in (select id::text from public.businesses where owner_id = (select auth.uid()))
  );

create policy "media: dueño borra lo suyo" on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'media'
    and (storage.foldername(name))[1] in (select id::text from public.businesses where owner_id = (select auth.uid()))
  );

create policy "receipts: dueño sube a su carpeta" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'receipts'
    and (storage.foldername(name))[1] in (select id::text from public.businesses where owner_id = (select auth.uid()))
  );

create policy "receipts: dueño y admin leen" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'receipts'
    and (
      (storage.foldername(name))[1] in (select id::text from public.businesses where owner_id = (select auth.uid()))
      or (select public.is_platform_admin())
    )
  );
