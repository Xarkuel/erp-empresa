-- ERP B2B - Esquema inicial PostgreSQL para Supabase
-- Ejecutar primero en un proyecto de pruebas.
-- Backend previsto: Java + Spring Boot. No conectar Flutter directamente con credenciales privilegiadas.

create extension if not exists pgcrypto;

-- =========================================================
-- 1. DATOS MAESTROS Y ACCESO
-- =========================================================

create table if not exists public.clientes (
    id uuid primary key default gen_random_uuid(),
    codigo varchar(30) unique,
    razon_social varchar(180) not null,
    nombre_comercial varchar(180),
    cif_nif varchar(30) unique,
    email varchar(254),
    telefono varchar(40),
    activo boolean not null default true,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table if not exists public.usuarios (
    id uuid primary key default gen_random_uuid(),
    cliente_id uuid unique references public.clientes(id) on delete restrict,
    email varchar(254) not null unique,
    password_hash text not null,
    rol varchar(20) not null check (rol in ('ADMIN', 'EMPLOYEE', 'CUSTOMER')),
    activo boolean not null default true,
    ultimo_acceso timestamptz,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    constraint ck_usuario_cliente_rol check (
        (rol = 'CUSTOMER' and cliente_id is not null)
        or (rol in ('ADMIN', 'EMPLOYEE') and cliente_id is null)
    )
);

create table if not exists public.direcciones (
    id uuid primary key default gen_random_uuid(),
    cliente_id uuid not null references public.clientes(id) on delete restrict,
    tipo varchar(20) not null check (tipo in ('FISCAL', 'ENTREGA', 'OTRA')),
    alias varchar(80),
    direccion varchar(250) not null,
    codigo_postal varchar(15),
    poblacion varchar(100),
    provincia varchar(100),
    pais varchar(100) not null default 'España',
    principal boolean not null default false,
    created_at timestamptz not null default now()
);

create index if not exists idx_direcciones_cliente on public.direcciones(cliente_id);

create table if not exists public.proveedores (
    id uuid primary key default gen_random_uuid(),
    codigo varchar(30) unique,
    razon_social varchar(180) not null,
    cif_nif varchar(30),
    email varchar(254),
    telefono varchar(40),
    contacto varchar(120),
    activo boolean not null default true,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table if not exists public.productos (
    id uuid primary key default gen_random_uuid(),
    referencia varchar(60) not null unique,
    nombre varchar(180) not null,
    descripcion text,
    unidad_medida varchar(20) not null default 'ud',
    tipo_iva numeric(5,2) not null default 21.00 check (tipo_iva between 0 and 100),
    activo boolean not null default true,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

-- =========================================================
-- 2. TARIFAS Y PRECIOS
-- =========================================================

create table if not exists public.tarifas (
    id uuid primary key default gen_random_uuid(),
    nombre varchar(100) not null unique,
    descripcion text,
    activa boolean not null default true,
    created_at timestamptz not null default now()
);

-- Se conserva el histórico de asignaciones. Como máximo una tarifa activa por cliente.
create table if not exists public.cliente_tarifas (
    id uuid primary key default gen_random_uuid(),
    cliente_id uuid not null references public.clientes(id) on delete restrict,
    tarifa_id uuid not null references public.tarifas(id) on delete restrict,
    fecha_inicio date not null default current_date,
    fecha_fin date,
    activa boolean not null default true,
    created_at timestamptz not null default now(),
    constraint ck_cliente_tarifa_fechas check (fecha_fin is null or fecha_fin >= fecha_inicio)
);

create unique index if not exists uq_cliente_tarifa_activa
    on public.cliente_tarifas(cliente_id) where activa = true;

create table if not exists public.tarifa_productos (
    id uuid primary key default gen_random_uuid(),
    tarifa_id uuid not null references public.tarifas(id) on delete cascade,
    producto_id uuid not null references public.productos(id) on delete restrict,
    precio numeric(14,4) not null check (precio >= 0),
    created_at timestamptz not null default now(),
    unique (tarifa_id, producto_id)
);

create table if not exists public.precios_especiales (
    id uuid primary key default gen_random_uuid(),
    cliente_id uuid not null references public.clientes(id) on delete restrict,
    producto_id uuid not null references public.productos(id) on delete restrict,
    precio numeric(14,4) not null check (precio >= 0),
    fecha_inicio date not null default current_date,
    fecha_fin date,
    activo boolean not null default true,
    observaciones text,
    created_at timestamptz not null default now(),
    constraint ck_precio_especial_fechas check (fecha_fin is null or fecha_fin >= fecha_inicio)
);

create index if not exists idx_precio_especial_cliente_producto
    on public.precios_especiales(cliente_id, producto_id, activo);

-- Regla de aplicación recomendada: precio especial vigente > tarifa vigente > precio pendiente de asignación.
-- Evitar periodos solapados para el mismo cliente/producto desde el servicio Spring Boot.

-- =========================================================
-- 3. PEDIDOS
-- =========================================================

create table if not exists public.pedidos (
    id uuid primary key default gen_random_uuid(),
    numero varchar(40) not null unique,
    cliente_id uuid not null references public.clientes(id) on delete restrict,
    fecha_pedido timestamptz not null default now(),
    estado varchar(30) not null default 'PENDING_REVIEW'
        check (estado in (
            'PENDING_REVIEW', 'UNDER_REVIEW', 'ACCEPTED',
            'PARTIALLY_ACCEPTED', 'REJECTED', 'IN_PREPARATION',
            'PARTIALLY_DELIVERED', 'DELIVERED', 'CANCELLED'
        )),
    canal varchar(20) not null default 'PANEL'
        check (canal in ('PORTAL', 'PANEL', 'TELEFONO', 'WHATSAPP', 'AGENTE_IA')),
    direccion_entrega_texto text,
    observaciones_cliente text,
    observaciones_internas text,
    creado_por uuid references public.usuarios(id) on delete set null,
    revisado_por uuid references public.usuarios(id) on delete set null,
    fecha_revision timestamptz,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create index if not exists idx_pedidos_cliente_fecha
    on public.pedidos(cliente_id, fecha_pedido desc);
create index if not exists idx_pedidos_estado on public.pedidos(estado);

create table if not exists public.pedido_lineas (
    id uuid primary key default gen_random_uuid(),
    pedido_id uuid not null references public.pedidos(id) on delete restrict,
    numero_linea integer not null check (numero_linea > 0),
    producto_id uuid references public.productos(id) on delete restrict,
    proveedor_id uuid references public.proveedores(id) on delete restrict,
    referencia_producto varchar(60),
    descripcion_producto varchar(250) not null,
    unidad_medida varchar(20) not null default 'ud',
    cantidad_solicitada numeric(14,3) not null check (cantidad_solicitada > 0),
    cantidad_confirmada numeric(14,3) not null default 0 check (cantidad_confirmada >= 0),
    precio_unitario numeric(14,4) not null default 0 check (precio_unitario >= 0),
    tipo_iva numeric(5,2) not null default 21.00 check (tipo_iva between 0 and 100),
    descuento_porcentaje numeric(5,2) not null default 0 check (descuento_porcentaje between 0 and 100),
    estado varchar(20) not null default 'PENDING'
        check (estado in ('PENDING', 'ACCEPTED', 'PARTIAL', 'REJECTED', 'CANCELLED')),
    motivo_rechazo text,
    observaciones text,
    unique (pedido_id, numero_linea),
    constraint ck_pedido_linea_cantidad_confirmada check (cantidad_confirmada <= cantidad_solicitada),
    constraint ck_pedido_linea_rechazo check (estado <> 'REJECTED' or motivo_rechazo is not null)
);

create index if not exists idx_pedido_lineas_pedido on public.pedido_lineas(pedido_id);
create index if not exists idx_pedido_lineas_producto on public.pedido_lineas(producto_id);

-- El proveedor puede ser NULL mientras la línea está pendiente de revisión.
-- No existe una relación fija cliente-producto-proveedor: se decide en cada pedido.

-- =========================================================
-- 4. ALBARANES Y ENTREGAS PARCIALES
-- =========================================================

create table if not exists public.albaranes (
    id uuid primary key default gen_random_uuid(),
    numero varchar(40) not null unique,
    cliente_id uuid not null references public.clientes(id) on delete restrict,
    fecha_albaran timestamptz not null default now(),
    estado varchar(20) not null default 'CONFIRMED'
        check (estado in ('DRAFT', 'CONFIRMED', 'CANCELLED')),
    direccion_entrega_texto text,
    observaciones text,
    creado_por uuid references public.usuarios(id) on delete set null,
    created_at timestamptz not null default now()
);

create index if not exists idx_albaranes_cliente_fecha
    on public.albaranes(cliente_id, fecha_albaran desc);

create table if not exists public.albaran_lineas (
    id uuid primary key default gen_random_uuid(),
    albaran_id uuid not null references public.albaranes(id) on delete restrict,
    pedido_linea_id uuid not null references public.pedido_lineas(id) on delete restrict,
    numero_linea integer not null check (numero_linea > 0),
    descripcion_producto varchar(250) not null,
    unidad_medida varchar(20) not null,
    cantidad numeric(14,3) not null check (cantidad > 0),
    precio_unitario numeric(14,4) not null check (precio_unitario >= 0),
    tipo_iva numeric(5,2) not null check (tipo_iva between 0 and 100),
    descuento_porcentaje numeric(5,2) not null default 0 check (descuento_porcentaje between 0 and 100),
    unique (albaran_id, numero_linea)
);

create index if not exists idx_albaran_lineas_pedido_linea
    on public.albaran_lineas(pedido_linea_id);

-- Impide que la suma de las entregas supere la cantidad confirmada del pedido.
create or replace function public.validar_cantidad_entregada()
returns trigger
language plpgsql
as $$
declare
    v_confirmada numeric(14,3);
    v_entregada numeric(14,3);
begin
    select cantidad_confirmada
      into v_confirmada
      from public.pedido_lineas
     where id = new.pedido_linea_id
     for update;

    if not found then
        raise exception 'No existe la línea de pedido indicada';
    end if;

    select coalesce(sum(cantidad), 0)
      into v_entregada
      from public.albaran_lineas
     where pedido_linea_id = new.pedido_linea_id
       and (tg_op = 'INSERT' or id <> new.id);

    if v_entregada + new.cantidad > v_confirmada then
        raise exception 'La cantidad entregada (%) supera la cantidad confirmada (%)',
            v_entregada + new.cantidad, v_confirmada;
    end if;

    return new;
end;
$$;

drop trigger if exists trg_validar_cantidad_entregada on public.albaran_lineas;
create trigger trg_validar_cantidad_entregada
before insert or update of cantidad, pedido_linea_id
on public.albaran_lineas
for each row execute function public.validar_cantidad_entregada();

-- Comprueba que el cliente del albarán coincide con el cliente del pedido de origen.
create or replace function public.validar_cliente_albaran_linea()
returns trigger
language plpgsql
as $$
declare
    v_cliente_pedido uuid;
    v_cliente_albaran uuid;
begin
    select p.cliente_id
      into v_cliente_pedido
      from public.pedido_lineas pl
      join public.pedidos p on p.id = pl.pedido_id
     where pl.id = new.pedido_linea_id;

    select cliente_id into v_cliente_albaran
      from public.albaranes
     where id = new.albaran_id;

    if v_cliente_pedido is distinct from v_cliente_albaran then
        raise exception 'El cliente del albarán no coincide con el cliente del pedido';
    end if;

    return new;
end;
$$;

drop trigger if exists trg_validar_cliente_albaran_linea on public.albaran_lineas;
create trigger trg_validar_cliente_albaran_linea
before insert or update of albaran_id, pedido_linea_id
on public.albaran_lineas
for each row execute function public.validar_cliente_albaran_linea();

-- =========================================================
-- 5. FACTURAS
-- =========================================================

create table if not exists public.facturas (
    id uuid primary key default gen_random_uuid(),
    numero varchar(40) not null unique,
    serie varchar(10) not null default 'F',
    cliente_id uuid not null references public.clientes(id) on delete restrict,
    fecha_emision date not null default current_date,
    estado varchar(20) not null default 'DRAFT'
        check (estado in ('DRAFT', 'ISSUED', 'PARTIALLY_PAID', 'PAID', 'VOID')),
    -- Fotografía de los datos fiscales en el momento de emitir.
    cliente_razon_social varchar(180) not null,
    cliente_cif_nif varchar(30),
    cliente_direccion text,
    base_imponible numeric(14,2) not null default 0 check (base_imponible >= 0),
    total_impuestos numeric(14,2) not null default 0 check (total_impuestos >= 0),
    total numeric(14,2) not null default 0 check (total >= 0),
    observaciones text,
    emitida_por uuid references public.usuarios(id) on delete set null,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create index if not exists idx_facturas_cliente_fecha
    on public.facturas(cliente_id, fecha_emision desc);
create index if not exists idx_facturas_estado on public.facturas(estado);

-- Cada albarán completo se asigna a una única factura.
create table if not exists public.factura_albaranes (
    id uuid primary key default gen_random_uuid(),
    factura_id uuid not null references public.facturas(id) on delete restrict,
    albaran_id uuid not null unique references public.albaranes(id) on delete restrict,
    unique (factura_id, albaran_id)
);

create index if not exists idx_factura_albaranes_factura
    on public.factura_albaranes(factura_id);

-- Las líneas facturadas conservan el vínculo exacto con la línea del albarán.
create table if not exists public.factura_lineas (
    id uuid primary key default gen_random_uuid(),
    factura_id uuid not null references public.facturas(id) on delete restrict,
    albaran_linea_id uuid not null unique references public.albaran_lineas(id) on delete restrict,
    numero_linea integer not null check (numero_linea > 0),
    descripcion varchar(250) not null,
    cantidad numeric(14,3) not null check (cantidad > 0),
    unidad_medida varchar(20) not null,
    precio_unitario numeric(14,4) not null check (precio_unitario >= 0),
    tipo_iva numeric(5,2) not null check (tipo_iva between 0 and 100),
    descuento_porcentaje numeric(5,2) not null default 0 check (descuento_porcentaje between 0 and 100),
    base_linea numeric(14,2) not null check (base_linea >= 0),
    impuesto_linea numeric(14,2) not null check (impuesto_linea >= 0),
    total_linea numeric(14,2) not null check (total_linea >= 0),
    unique (factura_id, numero_linea)
);

create index if not exists idx_factura_lineas_factura
    on public.factura_lineas(factura_id);

-- Verifica que una línea facturada pertenece a un albarán incluido en esa misma factura.
create or replace function public.validar_factura_linea_origen()
returns trigger
language plpgsql
as $$
declare
    v_albaran_id uuid;
begin
    select albaran_id into v_albaran_id
      from public.albaran_lineas
     where id = new.albaran_linea_id;

    if not exists (
        select 1
          from public.factura_albaranes fa
         where fa.factura_id = new.factura_id
           and fa.albaran_id = v_albaran_id
    ) then
        raise exception 'El albarán de origen no está asociado a esta factura';
    end if;

    return new;
end;
$$;

drop trigger if exists trg_validar_factura_linea_origen on public.factura_lineas;
create trigger trg_validar_factura_linea_origen
before insert or update of factura_id, albaran_linea_id
on public.factura_lineas
for each row execute function public.validar_factura_linea_origen();

-- Comprueba que factura y albarán pertenecen al mismo cliente.
create or replace function public.validar_cliente_factura_albaran()
returns trigger
language plpgsql
as $$
declare
    v_cliente_factura uuid;
    v_cliente_albaran uuid;
begin
    select cliente_id into v_cliente_factura
      from public.facturas where id = new.factura_id;
    select cliente_id into v_cliente_albaran
      from public.albaranes where id = new.albaran_id;

    if v_cliente_factura is distinct from v_cliente_albaran then
        raise exception 'La factura y el albarán deben pertenecer al mismo cliente';
    end if;

    return new;
end;
$$;

drop trigger if exists trg_validar_cliente_factura_albaran on public.factura_albaranes;
create trigger trg_validar_cliente_factura_albaran
before insert or update of factura_id, albaran_id
on public.factura_albaranes
for each row execute function public.validar_cliente_factura_albaran();

-- =========================================================
-- 6. PAGOS
-- =========================================================

create table if not exists public.pagos (
    id uuid primary key default gen_random_uuid(),
    factura_id uuid not null references public.facturas(id) on delete restrict,
    fecha_pago timestamptz not null default now(),
    importe numeric(14,2) not null check (importe > 0),
    metodo_pago varchar(20) not null
        check (metodo_pago in ('TRANSFERENCIA', 'EFECTIVO', 'TARJETA', 'DOMICILIACION', 'OTRO')),
    referencia varchar(120),
    observaciones text,
    registrado_por uuid references public.usuarios(id) on delete set null,
    created_at timestamptz not null default now()
);

create index if not exists idx_pagos_factura_fecha
    on public.pagos(factura_id, fecha_pago);

-- =========================================================
-- 7. NUMERACIÓN CONCURRENTE DE DOCUMENTOS
-- =========================================================

create table if not exists public.contadores_documentos (
    tipo varchar(20) not null check (tipo in ('PEDIDO', 'ALBARAN', 'FACTURA')),
    serie varchar(10) not null,
    anio integer not null,
    ultimo_numero bigint not null default 0 check (ultimo_numero >= 0),
    primary key (tipo, serie, anio)
);

-- Uso desde el backend: SELECT public.siguiente_numero_documento('FACTURA', 'F', 2026);
create or replace function public.siguiente_numero_documento(
    p_tipo varchar,
    p_serie varchar,
    p_anio integer
)
returns varchar
language plpgsql
as $$
declare
    v_numero bigint;
    v_prefijo varchar(10);
begin
    insert into public.contadores_documentos(tipo, serie, anio, ultimo_numero)
    values (upper(p_tipo), p_serie, p_anio, 1)
    on conflict (tipo, serie, anio)
    do update set ultimo_numero = public.contadores_documentos.ultimo_numero + 1
    returning ultimo_numero into v_numero;

    v_prefijo := case upper(p_tipo)
        when 'PEDIDO' then 'P'
        when 'ALBARAN' then 'A'
        when 'FACTURA' then p_serie
        else upper(p_tipo)
    end;

    return v_prefijo || '-' || p_anio::text || '-' || lpad(v_numero::text, 6, '0');
end;
$$;

-- =========================================================
-- 8. updated_at AUTOMÁTICO
-- =========================================================

create or replace function public.actualizar_updated_at()
returns trigger
language plpgsql
as $$
begin
    new.updated_at = now();
    return new;
end;
$$;

drop trigger if exists trg_clientes_updated_at on public.clientes;
create trigger trg_clientes_updated_at before update on public.clientes
for each row execute function public.actualizar_updated_at();

drop trigger if exists trg_usuarios_updated_at on public.usuarios;
create trigger trg_usuarios_updated_at before update on public.usuarios
for each row execute function public.actualizar_updated_at();

drop trigger if exists trg_proveedores_updated_at on public.proveedores;
create trigger trg_proveedores_updated_at before update on public.proveedores
for each row execute function public.actualizar_updated_at();

drop trigger if exists trg_productos_updated_at on public.productos;
create trigger trg_productos_updated_at before update on public.productos
for each row execute function public.actualizar_updated_at();

drop trigger if exists trg_pedidos_updated_at on public.pedidos;
create trigger trg_pedidos_updated_at before update on public.pedidos
for each row execute function public.actualizar_updated_at();

drop trigger if exists trg_facturas_updated_at on public.facturas;
create trigger trg_facturas_updated_at before update on public.facturas
for each row execute function public.actualizar_updated_at();

-- =========================================================
-- 9. VISTAS ÚTILES PARA EL PANEL
-- =========================================================

create or replace view public.v_facturas_saldo as
select
    f.id,
    f.numero,
    f.cliente_id,
    f.fecha_emision,
    f.estado,
    f.total,
    coalesce(sum(p.importe), 0)::numeric(14,2) as total_pagado,
    greatest(f.total - coalesce(sum(p.importe), 0), 0)::numeric(14,2) as pendiente
from public.facturas f
left join public.pagos p on p.factura_id = f.id
group by f.id, f.numero, f.cliente_id, f.fecha_emision, f.estado, f.total;

-- =========================================================
-- FIN DEL ESQUEMA INICIAL
-- =========================================================

-- IMPORTANTE:
-- 1) Configurar RLS y políticas antes de permitir acceso desde clientes móviles/web.
-- 2) No guardar contraseñas en claro; password_hash debe generarlo Spring Security
--    usando BCrypt o Argon2. No usar la service_role key en Flutter.
-- 3) Las operaciones de emitir factura, agrupar albaranes y registrar pagos deben
--    ejecutarse en transacciones del backend.
-- 4) Antes de emitir una factura, copiar los datos fiscales del cliente y las líneas
--    de los albaranes a factura/factura_lineas y calcular totales con BigDecimal.
-- 5) Este esquema no implementa por sí solo todos los requisitos españoles de SIF,
--    VERI*FACTU, factura electrónica, rectificativas ni conservación legal.
