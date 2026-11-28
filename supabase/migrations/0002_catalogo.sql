-- =====================================================================
-- Somar Tap · Fase 1 · Catálogo, pedidos y ticket
-- Categorías y productos (con tallas/colores/extras desde Emprendedor),
-- catálogo público por slug, pedido que se guarda y se manda por WhatsApp,
-- ticket digital, visitas y estadísticas del panel.
-- Igual que en 0001: lo público y lo sensible pasa por funciones RPC.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. MÁS DATOS DEL NEGOCIO (entregas, pagos, horario, redes)
-- ---------------------------------------------------------------------
alter table public.businesses
  add column hours            text check (char_length(hours) <= 120),
  add column is_open          boolean not null default true,     -- "cerrado por hoy"
  add column delivery_enabled boolean not null default true,
  add column pickup_enabled   boolean not null default true,
  add column delivery_fee     numeric(10,2) not null default 0 check (delivery_fee >= 0 and delivery_fee < 10000),
  add column delivery_note    text check (char_length(delivery_note) <= 160),
  add column payment_note     text check (char_length(payment_note) <= 240),
  add column facebook         text check (char_length(facebook) <= 120),
  add column instagram        text check (char_length(instagram) <= 120),
  add column order_counter    integer not null default 0;          -- consecutivo de pedidos (solo lo cambia place_order)

grant update (hours, is_open, delivery_enabled, pickup_enabled, delivery_fee, delivery_note,
              payment_note, facebook, instagram)
  on public.businesses to authenticated;

insert into public.reserved_slugs (slug) values ('productos'), ('qr'), ('catalogo'), ('demo')
on conflict do nothing;

-- ---------------------------------------------------------------------
-- 2. CATEGORÍAS
-- ---------------------------------------------------------------------
create table public.categories (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses(id) on delete cascade,
  name        text not null check (char_length(name) between 1 and 40),
  sort_order  integer not null default 0,
  created_at  timestamptz not null default now()
);
create index categories_business_idx on public.categories(business_id);

-- ---------------------------------------------------------------------
-- 3. PRODUCTOS
-- options (variantes) es una lista de grupos:
--   [{"name":"Talla","required":true,"multi":false,
--     "choices":[{"label":"S","price":0},{"label":"XL","price":50}]}]
-- ---------------------------------------------------------------------
create table public.products (
  id            uuid primary key default gen_random_uuid(),
  business_id   uuid not null references public.businesses(id) on delete cascade,
  category_id   uuid references public.categories(id) on delete set null,
  name          text not null check (char_length(name) between 1 and 80),
  description   text check (char_length(description) <= 400),
  price         numeric(10,2) not null check (price >= 0 and price < 1000000),
  compare_price numeric(10,2) check (compare_price is null or (compare_price >= 0 and compare_price < 1000000)),
  image_url     text,
  options       jsonb not null default '[]'::jsonb,
  available     boolean not null default true,
  featured      boolean not null default false,
  sort_order    integer not null default 0,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create index products_business_idx on public.products(business_id);

-- Revisa la forma de las variantes (para que el catálogo y place_order no se rompan)
create or replace function public.valid_options(p jsonb)
returns boolean
language plpgsql immutable set search_path = ''
as $$
declare g jsonb; c jsonb; names text[] := '{}'; labels text[];
begin
  if p is null or jsonb_typeof(p) <> 'array' or jsonb_array_length(p) > 6 then return false; end if;
  for g in select value from jsonb_array_elements(p) loop
    if jsonb_typeof(g) <> 'object'
       or char_length(coalesce(g->>'name', '')) not between 1 and 30
       or (g->>'name') = any(names)
       or coalesce(jsonb_typeof(g->'choices'), '') <> 'array' then
      return false;
    end if;
    if jsonb_array_length(g->'choices') not between 1 and 30 then return false; end if;
    names := names || (g->>'name');
    labels := '{}';
    for c in select value from jsonb_array_elements(g->'choices') loop
      if jsonb_typeof(c) <> 'object'
         or char_length(coalesce(c->>'label', '')) not between 1 and 30
         or (c->>'label') = any(labels)
         or coalesce(c->>'price', '0') !~ '^[0-9]{1,6}(\.[0-9]{1,2})?$' then
        return false;
      end if;
      labels := labels || (c->>'label');
    end loop;
  end loop;
  return true;
end;
$$;

-- Límite de productos por plan, variantes solo en planes que las incluyen
create or replace function public.products_guard()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare v_max integer; v_count integer;
begin
  if tg_op = 'INSERT' then
    select p.max_products into v_max from public.plans p where p.id = public.effective_plan(new.business_id);
    if v_max is not null then
      select count(*) into v_count from public.products where business_id = new.business_id;
      if v_count >= v_max then
        raise exception 'Tu plan permite hasta % productos. Mejora tu plan para agregar más.', v_max using errcode = 'P0001';
      end if;
    end if;
  elsif new.business_id <> old.business_id then
    raise exception 'No se puede mover un producto a otro negocio' using errcode = 'P0001';
  end if;

  if not public.valid_options(new.options) then
    raise exception 'Las opciones del producto no son válidas' using errcode = 'P0001';
  end if;
  if jsonb_array_length(new.options) > 0
     and (tg_op = 'INSERT' or new.options is distinct from old.options)
     and not public.plan_allows(new.business_id, 'variantes') then
    raise exception 'Las tallas, colores y extras vienen en el plan Emprendedor o superior.' using errcode = 'P0001';
  end if;

  if new.category_id is not null
     and not exists (select 1 from public.categories where id = new.category_id and business_id = new.business_id) then
    raise exception 'Categoría no válida' using errcode = 'P0001';
  end if;

  new.updated_at := now();
  return new;
end;
$$;

create trigger products_guard
  before insert or update on public.products
  for each row execute function public.products_guard();

create or replace function public.categories_guard()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'INSERT' and (select count(*) from public.categories where business_id = new.business_id) >= 50 then
    raise exception 'Máximo 50 categorías' using errcode = 'P0001';
  end if;
  if tg_op = 'UPDATE' and new.business_id <> old.business_id then
    raise exception 'No se puede mover una categoría a otro negocio' using errcode = 'P0001';
  end if;
  return new;
end;
$$;

create trigger categories_guard
  before insert or update on public.categories
  for each row execute function public.categories_guard();

-- ---------------------------------------------------------------------
-- 4. PEDIDOS
-- Se guardan siempre (dan el número y el ticket). El comercio los ve
-- en su panel si su plan incluye 'pedidos_panel' (Emprendedor o más).
-- ---------------------------------------------------------------------
create table public.orders (
  id              uuid primary key default gen_random_uuid(),
  business_id     uuid not null references public.businesses(id) on delete cascade,
  number          integer not null,
  public_code     text not null unique default substr(replace(gen_random_uuid()::text, '-', ''), 1, 12),
  customer_name   text not null,
  customer_phone  text,
  fulfillment     text not null check (fulfillment in ('domicilio','recoger')),
  address         text,
  payment_method  text not null check (payment_method in ('efectivo','transferencia','tigo_money','tarjeta')),
  note            text,
  items           jsonb not null,
  subtotal        numeric(10,2) not null,
  delivery_fee    numeric(10,2) not null default 0,
  total           numeric(10,2) not null,
  status          text not null default 'nuevo'
                  check (status in ('nuevo','confirmado','preparando','listo','en_camino','entregado','cancelado')),
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  unique (business_id, number)
);
create index orders_business_created_idx on public.orders(business_id, created_at desc);

-- ---------------------------------------------------------------------
-- 5. VISITAS AL CATÁLOGO (un contador por día)
-- ---------------------------------------------------------------------
create table public.catalog_visits (
  business_id uuid not null references public.businesses(id) on delete cascade,
  day         date not null,
  visits      integer not null default 0,
  primary key (business_id, day)
);

-- Día de hoy en Honduras
create or replace function public.hn_today()
returns date
language sql stable set search_path = ''
as $$ select (now() at time zone 'America/Tegucigalpa')::date; $$;

-- ---------------------------------------------------------------------
-- 6. FUNCIONES PÚBLICAS (sin sesión)
-- ---------------------------------------------------------------------

-- Todo lo que necesita la página del catálogo en una sola llamada
create or replace function public.get_catalog(p_slug text)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'business', jsonb_build_object(
      'id', b.id, 'name', b.name, 'slug', b.slug, 'rubro', b.rubro, 'whatsapp', b.whatsapp,
      'description', b.description, 'address', b.address, 'logo_url', b.logo_url,
      'primary_color', b.primary_color, 'accent_color', b.accent_color,
      'hours', b.hours, 'is_open', b.is_open,
      'delivery_enabled', b.delivery_enabled, 'pickup_enabled', b.pickup_enabled,
      'delivery_fee', b.delivery_fee, 'delivery_note', b.delivery_note,
      'payment_note', b.payment_note, 'facebook', b.facebook, 'instagram', b.instagram,
      'show_badge', not coalesce(public.plan_allows(b.id, 'marca_propia'), false)
    ),
    'categories', coalesce((
      select jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name) order by c.sort_order, c.name)
      from public.categories c where c.business_id = b.id
    ), '[]'::jsonb),
    'products', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'category_id', p.category_id, 'name', p.name, 'description', p.description,
        'price', p.price, 'compare_price', p.compare_price, 'image_url', p.image_url,
        'options', p.options, 'featured', p.featured
      ) order by p.sort_order, p.created_at)
      from public.products p where p.business_id = b.id and p.available
    ), '[]'::jsonb)
  )
  from public.businesses b
  where b.slug = lower(trim(p_slug)) and b.active;
$$;

-- Suma una visita del día
create or replace function public.track_visit(p_slug text)
returns void
language sql volatile security definer set search_path = ''
as $$
  insert into public.catalog_visits (business_id, day, visits)
  select b.id, public.hn_today(), 1 from public.businesses b where b.slug = lower(trim(p_slug)) and b.active
  on conflict (business_id, day) do update set visits = public.catalog_visits.visits + 1;
$$;

-- El cliente hace su pedido. Precios, extras y envío los calcula el servidor.
-- p_items: [{"product_id":"…","qty":2,"note":"sin cebolla","options":[{"group":"Talla","choice":"M"}]}]
create or replace function public.place_order(
  p_slug text, p_customer_name text, p_customer_phone text, p_fulfillment text,
  p_address text, p_payment_method text, p_note text, p_items jsonb
)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_biz     public.businesses;
  v_prod    public.products;
  v_item    jsonb;
  v_sel     jsonb;
  v_group   jsonb;
  v_choice  jsonb;
  v_opts    jsonb;
  v_lines   jsonb := '[]'::jsonb;
  v_qty     integer;
  v_unit    numeric(10,2);
  v_price   numeric(10,2);
  v_subtotal numeric(10,2) := 0;
  v_fee     numeric(10,2) := 0;
  v_phone   text;
  v_number  integer;
  v_order   public.orders;
begin
  select * into v_biz from public.businesses where slug = lower(trim(p_slug)) and active;
  if v_biz.id is null then
    raise exception 'Este negocio no está disponible' using errcode = 'P0001';
  end if;
  if not v_biz.is_open then
    raise exception 'El negocio no está recibiendo pedidos en este momento' using errcode = 'P0001';
  end if;

  if char_length(trim(coalesce(p_customer_name, ''))) not between 2 and 60 then
    raise exception 'Escribe tu nombre' using errcode = 'P0001';
  end if;
  v_phone := nullif(regexp_replace(coalesce(p_customer_phone, ''), '[^0-9]', '', 'g'), '');
  if v_phone is not null and char_length(v_phone) = 8 then v_phone := '504' || v_phone; end if;
  if v_phone is not null and char_length(v_phone) not between 11 and 15 then
    raise exception 'Revisa tu número de WhatsApp' using errcode = 'P0001';
  end if;

  if p_fulfillment not in ('domicilio','recoger') then
    raise exception 'Elige si es a domicilio o para recoger' using errcode = 'P0001';
  end if;
  if p_fulfillment = 'domicilio' and not v_biz.delivery_enabled then
    raise exception 'Este negocio no hace envíos a domicilio' using errcode = 'P0001';
  end if;
  if p_fulfillment = 'recoger' and not v_biz.pickup_enabled then
    raise exception 'Este negocio solo hace envíos a domicilio' using errcode = 'P0001';
  end if;
  if p_fulfillment = 'domicilio' and char_length(trim(coalesce(p_address, ''))) < 5 then
    raise exception 'Escribe tu dirección de entrega' using errcode = 'P0001';
  end if;
  if p_payment_method not in ('efectivo','transferencia','tigo_money','tarjeta') then
    raise exception 'Elige cómo vas a pagar' using errcode = 'P0001';
  end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Tu pedido está vacío' using errcode = 'P0001';
  end if;
  if jsonb_array_length(p_items) > 50 then
    raise exception 'Máximo 50 productos distintos por pedido' using errcode = 'P0001';
  end if;

  -- Freno simple contra abuso
  if (select count(*) from public.orders
       where business_id = v_biz.id and created_at > now() - interval '1 hour') >= 150 then
    raise exception 'Hay muchos pedidos en este momento. Intenta en unos minutos.' using errcode = 'P0001';
  end if;

  for v_item in select value from jsonb_array_elements(p_items) loop
    if jsonb_typeof(v_item) <> 'object'
       or coalesce(v_item->>'qty', '') !~ '^[0-9]{1,2}$'
       or coalesce(v_item->>'product_id', '') !~ '^[0-9a-f-]{36}$' then
      raise exception 'Pedido no válido' using errcode = 'P0001';
    end if;
    v_qty := (v_item->>'qty')::integer;
    if v_qty < 1 then
      raise exception 'Cantidad no válida' using errcode = 'P0001';
    end if;

    select * into v_prod from public.products
     where id = (v_item->>'product_id')::uuid and business_id = v_biz.id;
    if v_prod.id is null or not v_prod.available then
      raise exception 'Un producto de tu pedido ya no está disponible. Revisa tu carrito.' using errcode = 'P0001';
    end if;

    v_unit := v_prod.price;
    v_opts := '[]'::jsonb;

    if v_item ? 'options' and jsonb_typeof(v_item->'options') <> 'array' then
      raise exception 'Pedido no válido' using errcode = 'P0001';
    end if;

    for v_sel in select value from jsonb_array_elements(coalesce(v_item->'options', '[]'::jsonb)) loop
      select g.value into v_group from jsonb_array_elements(v_prod.options) g
       where g.value->>'name' = v_sel->>'group' limit 1;
      if v_group is null then
        raise exception 'Una opción de % ya no existe. Revisa tu carrito.', v_prod.name using errcode = 'P0001';
      end if;
      select c.value into v_choice from jsonb_array_elements(v_group->'choices') c
       where c.value->>'label' = v_sel->>'choice' limit 1;
      if v_choice is null then
        raise exception 'Una opción de % ya no existe. Revisa tu carrito.', v_prod.name using errcode = 'P0001';
      end if;
      if exists (
        select 1 from jsonb_array_elements(v_opts) o
         where o.value->>'group' = v_group->>'name'
           and (o.value->>'choice' = v_choice->>'label' or not coalesce((v_group->>'multi')::boolean, false))
      ) then
        raise exception 'Elegiste dos veces % en %', v_group->>'name', v_prod.name using errcode = 'P0001';
      end if;
      v_price := coalesce((v_choice->>'price')::numeric, 0);
      v_unit := v_unit + v_price;
      v_opts := v_opts || jsonb_build_array(jsonb_build_object(
        'group', v_group->>'name', 'choice', v_choice->>'label', 'price', v_price));
    end loop;

    for v_group in select value from jsonb_array_elements(v_prod.options) loop
      if coalesce((v_group->>'required')::boolean, false)
         and not exists (select 1 from jsonb_array_elements(v_opts) o where o.value->>'group' = v_group->>'name') then
        raise exception 'Elige % para %', lower(v_group->>'name'), v_prod.name using errcode = 'P0001';
      end if;
    end loop;

    v_subtotal := v_subtotal + v_unit * v_qty;
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'product_id', v_prod.id, 'name', v_prod.name, 'qty', v_qty, 'unit_price', v_unit,
      'options', v_opts, 'note', left(nullif(trim(coalesce(v_item->>'note', '')), ''), 140),
      'line_total', v_unit * v_qty));
  end loop;

  if p_fulfillment = 'domicilio' then v_fee := v_biz.delivery_fee; end if;

  update public.businesses set order_counter = order_counter + 1
   where id = v_biz.id returning order_counter into v_number;

  insert into public.orders (business_id, number, customer_name, customer_phone, fulfillment, address,
                             payment_method, note, items, subtotal, delivery_fee, total)
  values (v_biz.id, v_number, trim(p_customer_name), v_phone, p_fulfillment,
          case when p_fulfillment = 'domicilio' then left(trim(p_address), 240) end,
          p_payment_method, left(nullif(trim(coalesce(p_note, '')), ''), 300),
          v_lines, v_subtotal, v_fee, v_subtotal + v_fee)
  returning * into v_order;

  return jsonb_build_object(
    'number', v_order.number, 'code', v_order.public_code, 'items', v_order.items,
    'subtotal', v_order.subtotal, 'delivery_fee', v_order.delivery_fee, 'total', v_order.total,
    'created_at', v_order.created_at);
end;
$$;

-- Ticket digital: solo con el código secreto que va en el mensaje de WhatsApp
create or replace function public.get_ticket(p_code text)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'number', o.number, 'customer_name', o.customer_name, 'fulfillment', o.fulfillment,
    'address', o.address, 'payment_method', o.payment_method, 'note', o.note, 'items', o.items,
    'subtotal', o.subtotal, 'delivery_fee', o.delivery_fee, 'total', o.total,
    'status', o.status, 'created_at', o.created_at,
    'business', jsonb_build_object('name', b.name, 'slug', b.slug, 'whatsapp', b.whatsapp,
      'logo_url', b.logo_url, 'primary_color', b.primary_color, 'payment_note', b.payment_note)
  )
  from public.orders o join public.businesses b on b.id = o.business_id
  where o.public_code = p_code;
$$;

-- ---------------------------------------------------------------------
-- 7. FUNCIONES DEL COMERCIO
-- ---------------------------------------------------------------------

-- Números del panel (se ven en todos los planes: sirven para invitar a mejorar)
create or replace function public.my_stats()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object(
    'visits_30d', coalesce((select sum(v.visits) from public.catalog_visits v
                            where v.business_id = b.id and v.day > public.hn_today() - 30), 0),
    'visits_today', coalesce((select v.visits from public.catalog_visits v
                              where v.business_id = b.id and v.day = public.hn_today()), 0),
    'orders_today', (select count(*) from public.orders o where o.business_id = b.id
                       and (o.created_at at time zone 'America/Tegucigalpa')::date = public.hn_today()
                       and o.status <> 'cancelado'),
    'orders_month', (select count(*) from public.orders o where o.business_id = b.id
                       and date_trunc('month', o.created_at at time zone 'America/Tegucigalpa')
                         = date_trunc('month', now() at time zone 'America/Tegucigalpa')
                       and o.status <> 'cancelado'),
    'sales_month', coalesce((select sum(o.total) from public.orders o where o.business_id = b.id
                       and date_trunc('month', o.created_at at time zone 'America/Tegucigalpa')
                         = date_trunc('month', now() at time zone 'America/Tegucigalpa')
                       and o.status <> 'cancelado'), 0),
    'products', (select count(*) from public.products p where p.business_id = b.id)
  )
  from public.businesses b
  where b.owner_id = (select auth.uid());
$$;

create or replace function public.set_order_status(p_order_id uuid, p_status text)
returns public.orders
language plpgsql security definer set search_path = ''
as $$
declare v_order public.orders;
begin
  if p_status not in ('nuevo','confirmado','preparando','listo','en_camino','entregado','cancelado') then
    raise exception 'Estado no válido' using errcode = 'P0001';
  end if;
  select o.* into v_order from public.orders o
    join public.businesses b on b.id = o.business_id
   where o.id = p_order_id and b.owner_id = (select auth.uid());
  if v_order.id is null then
    raise exception 'Pedido no encontrado' using errcode = 'P0001';
  end if;
  if not public.plan_allows(v_order.business_id, 'pedidos_panel') then
    raise exception 'Los pedidos con estados vienen en el plan Emprendedor o superior.' using errcode = 'P0001';
  end if;
  update public.orders set status = p_status, updated_at = now()
   where id = p_order_id returning * into v_order;
  return v_order;
end;
$$;

-- ---------------------------------------------------------------------
-- 8. SEGURIDAD (RLS)
-- ---------------------------------------------------------------------
alter table public.categories     enable row level security;
alter table public.products       enable row level security;
alter table public.orders         enable row level security;
alter table public.catalog_visits enable row level security;

-- Categorías y productos: el dueño hace todo con lo suyo; el admin puede ver.
-- El público los lee por get_catalog().
create policy "dueño maneja sus categorias" on public.categories
  for all to authenticated
  using (business_id in (select id from public.businesses where owner_id = (select auth.uid())))
  with check (business_id in (select id from public.businesses where owner_id = (select auth.uid())));

create policy "admin ve categorias" on public.categories
  for select to authenticated using ((select public.is_platform_admin()));

create policy "dueño maneja sus productos" on public.products
  for all to authenticated
  using (business_id in (select id from public.businesses where owner_id = (select auth.uid())))
  with check (business_id in (select id from public.businesses where owner_id = (select auth.uid())));

create policy "admin ve productos" on public.products
  for select to authenticated using ((select public.is_platform_admin()));

-- Pedidos: el dueño los ve si su plan lo incluye; se crean y cambian por RPC
create policy "dueño ve sus pedidos segun plan" on public.orders
  for select to authenticated
  using (
    business_id in (select id from public.businesses where owner_id = (select auth.uid()))
    and public.plan_allows(business_id, 'pedidos_panel')
  );

create policy "admin ve pedidos" on public.orders
  for select to authenticated using ((select public.is_platform_admin()));

-- Visitas: solo por RPC (sin políticas = nadie lee directo)

-- Quién ejecuta qué
revoke execute on function public.get_catalog(text)  from public;
revoke execute on function public.track_visit(text)  from public;
revoke execute on function public.place_order(text,text,text,text,text,text,text,jsonb) from public;
revoke execute on function public.get_ticket(text)   from public;
revoke execute on function public.my_stats()         from public, anon;
revoke execute on function public.set_order_status(uuid,text) from public, anon;

grant execute on function public.get_catalog(text)  to anon, authenticated;
grant execute on function public.track_visit(text)  to anon, authenticated;
grant execute on function public.place_order(text,text,text,text,text,text,text,jsonb) to anon, authenticated;
grant execute on function public.get_ticket(text)   to anon, authenticated;
grant execute on function public.my_stats()         to authenticated;
grant execute on function public.set_order_status(uuid,text) to authenticated;
