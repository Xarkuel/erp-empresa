-- V1: ERP B2B. Ejecutar únicamente en base de desarrollo sin esquema erp.
-- PostgreSQL 13+; UUID nativo. Flyway ejecuta esta migración en transacción.
-- Facturación funcional preliminar, NO habilitada para emisión fiscal real.
-- Los albaranes incluso borradores/cancelados reservan cantidad en esta V1;
-- liberar reservas y gestionar cancelaciones requiere reglas adicionales.
-- El backend debe validar roles, estados, importes, emisión y cambios de documentos.
create schema erp;

create table erp.clientes (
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

create table erp.usuarios (
    id uuid primary key default gen_random_uuid(),
    cliente_id uuid unique references erp.clientes(id) on delete restrict,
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

create table erp.direcciones (
    id uuid primary key default gen_random_uuid(),
    cliente_id uuid not null references erp.clientes(id) on delete restrict,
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

create index idx_direcciones_cliente on erp.direcciones(cliente_id);

create table erp.proveedores (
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

create table erp.productos (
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

create table erp.proveedor_productos (
    id uuid primary key default gen_random_uuid(),
    producto_id uuid not null references erp.productos(id) on delete restrict,
    proveedor_id uuid not null references erp.proveedores(id) on delete restrict,
    referencia_proveedor varchar(80),
    descripcion_proveedor varchar(250),
    activo boolean not null default true,
    created_at timestamptz not null default now(),
    unique (producto_id, proveedor_id)
);

create index idx_proveedor_productos_proveedor
    on erp.proveedor_productos(proveedor_id);

-- 2) Proveedor habitual configurado para cada combinación cliente-producto.
create table erp.cliente_producto_proveedor (
    id uuid primary key default gen_random_uuid(),
    cliente_id uuid not null references erp.clientes(id) on delete restrict,
    producto_id uuid not null,
    proveedor_id uuid not null,
    fecha_inicio date not null default current_date,
    fecha_fin date,
    activo boolean not null default true,
    observaciones text,
    created_at timestamptz not null default now(),
    constraint ck_cpp_fechas check (fecha_fin is null or fecha_fin >= fecha_inicio),
    constraint fk_cpp_proveedor_producto
        foreign key (producto_id, proveedor_id)
        references erp.proveedor_productos(producto_id, proveedor_id)
        on delete restrict
);

-- Una única asignación habitual activa por cliente y producto.
create unique index uq_cliente_producto_proveedor_activo
    on erp.cliente_producto_proveedor(cliente_id, producto_id)
    where activo = true;

create index idx_cpp_cliente_producto
    on erp.cliente_producto_proveedor(cliente_id, producto_id);

create table erp.producto_imagenes (
 id uuid primary key default gen_random_uuid(),
 producto_id uuid not null references erp.productos(id) on delete restrict,
 storage_key text not null unique check (length(trim(storage_key)) > 0),
 texto_alternativo varchar(250), principal boolean not null default false,
 orden integer not null default 0 check (orden >= 0),
 created_at timestamptz not null default now()
);
create unique index uq_imagen_principal on erp.producto_imagenes(producto_id) where principal;
create index idx_imagen_orden on erp.producto_imagenes(producto_id, orden);

-- =========================================================
-- 2. TARIFAS Y PRECIOS
-- =========================================================

create table erp.tarifas (
    id uuid primary key default gen_random_uuid(),
    nombre varchar(100) not null unique,
    descripcion text,
    activa boolean not null default true,
    created_at timestamptz not null default now()
);

-- Se conserva el histórico de asignaciones. Como máximo una tarifa activa por cliente.
create table erp.cliente_tarifas (
    id uuid primary key default gen_random_uuid(),
    cliente_id uuid not null references erp.clientes(id) on delete restrict,
    tarifa_id uuid not null references erp.tarifas(id) on delete restrict,
    fecha_inicio date not null default current_date,
    fecha_fin date,
    activa boolean not null default true,
    created_at timestamptz not null default now(),
    constraint ck_cliente_tarifa_fechas check (fecha_fin is null or fecha_fin >= fecha_inicio)
);

create unique index uq_cliente_tarifa_activa
    on erp.cliente_tarifas(cliente_id) where activa = true;

create table erp.tarifa_productos (
    id uuid primary key default gen_random_uuid(),
    tarifa_id uuid not null references erp.tarifas(id) on delete cascade,
    producto_id uuid not null references erp.productos(id) on delete restrict,
    precio numeric(14,4) not null check (precio >= 0),
    created_at timestamptz not null default now(),
    unique (tarifa_id, producto_id)
);

create table erp.precios_especiales (
    id uuid primary key default gen_random_uuid(),
    cliente_id uuid not null references erp.clientes(id) on delete restrict,
    producto_id uuid not null references erp.productos(id) on delete restrict,
    precio numeric(14,4) not null check (precio >= 0),
    fecha_inicio date not null default current_date,
    fecha_fin date,
    activo boolean not null default true,
    observaciones text,
    created_at timestamptz not null default now(),
    constraint ck_precio_especial_fechas check (fecha_fin is null or fecha_fin >= fecha_inicio)
);

create index idx_precio_especial_cliente_producto
    on erp.precios_especiales(cliente_id, producto_id, activo);

-- Regla de aplicación recomendada: precio especial vigente > tarifa vigente > precio pendiente de asignación.
-- Evitar periodos solapados para el mismo cliente/producto desde el servicio Spring Boot.

-- =========================================================
-- 3. PEDIDOS
-- =========================================================

create table erp.pedidos (
    id uuid primary key default gen_random_uuid(),
    numero varchar(40) not null unique,
    cliente_id uuid not null references erp.clientes(id) on delete restrict,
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
    creado_por uuid references erp.usuarios(id) on delete set null,
    revisado_por uuid references erp.usuarios(id) on delete set null,
    fecha_revision timestamptz,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create index idx_pedidos_cliente_fecha
    on erp.pedidos(cliente_id, fecha_pedido desc);
create index idx_pedidos_estado on erp.pedidos(estado);

create table erp.pedido_lineas (
    id uuid primary key default gen_random_uuid(),
    pedido_id uuid not null references erp.pedidos(id) on delete restrict,
    numero_linea integer not null check (numero_linea > 0),
    producto_id uuid not null references erp.productos(id) on delete restrict,
    proveedor_id uuid references erp.proveedores(id) on delete restrict,
    proveedor_habitual_id uuid,
    estado_suministro varchar(30) not null default 'PENDIENTE_DISPONIBILIDAD'
        check (estado_suministro in ('PENDIENTE_DISPONIBILIDAD','CONFIRMADO','NO_DISPONIBLE')),
    foreign key (producto_id, proveedor_id) references erp.proveedor_productos(producto_id, proveedor_id),
    foreign key (producto_id, proveedor_habitual_id) references erp.proveedor_productos(producto_id, proveedor_id),
    check ((estado_suministro = 'CONFIRMADO') = (proveedor_id is not null)),
    check ((estado_suministro = 'CONFIRMADO') = (cantidad_confirmada > 0)),
    check (estado_suministro <> 'CONFIRMADO' or precio_unitario is not null),
    referencia_producto varchar(60),
    descripcion_producto varchar(250) not null,
    unidad_medida varchar(20) not null default 'ud',
    cantidad_solicitada numeric(14,3) not null check (cantidad_solicitada > 0),
    cantidad_confirmada numeric(14,3) not null default 0 check (cantidad_confirmada >= 0),
    precio_unitario numeric(14,4) check (precio_unitario >= 0),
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

create index idx_pedido_lineas_pedido on erp.pedido_lineas(pedido_id);
create index idx_pedido_lineas_producto on erp.pedido_lineas(producto_id);

-- El proveedor puede ser NULL mientras la línea está pendiente de revisión.
create or replace function erp.proponer_proveedor_habitual()
returns trigger
language plpgsql
as $$
declare
    v_cliente_id uuid;
    v_proveedor_habitual uuid;
begin
    if new.producto_id is null then
        return new;
    end if;

    select cliente_id into v_cliente_id
      from erp.pedidos
     where id = new.pedido_id;

        select cpp.proveedor_id
          into v_proveedor_habitual
          from erp.cliente_producto_proveedor cpp
         where cpp.cliente_id = v_cliente_id
           and cpp.producto_id = new.producto_id
           and cpp.activo = true
           and cpp.fecha_inicio <= current_date
           and (cpp.fecha_fin is null or cpp.fecha_fin >= current_date)
         limit 1;

    new.proveedor_habitual_id := v_proveedor_habitual;

    -- Si aún no hay proveedor elegido por la empresa, se deja sin asignar.
    -- El proveedor habitual queda guardado por separado como propuesta.
    if new.proveedor_id is null and new.estado_suministro <> 'NO_DISPONIBLE' then
        new.estado_suministro := 'PENDIENTE_DISPONIBILIDAD';
    end if;

    return new;
end;
$$;

drop trigger if exists trg_proponer_proveedor_habitual on erp.pedido_lineas;
create trigger trg_proponer_proveedor_habitual
before insert on erp.pedido_lineas
for each row execute function erp.proponer_proveedor_habitual();

create or replace function erp.actualizar_estado_suministro_linea()
returns trigger
language plpgsql
as $$
begin
    if new.proveedor_id is not null then
        new.estado_suministro := 'CONFIRMADO';
    elsif new.estado_suministro <> 'NO_DISPONIBLE' then
        new.estado_suministro := 'PENDIENTE_DISPONIBILIDAD';
    end if;

    return new;
end;
$$;

drop trigger if exists trg_actualizar_estado_suministro_linea on erp.pedido_lineas;
create trigger trg_actualizar_estado_suministro_linea
before insert or update of proveedor_id, estado_suministro
on erp.pedido_lineas
for each row execute function erp.actualizar_estado_suministro_linea();

create index idx_linea_proveedor on erp.pedido_lineas(proveedor_id);
create index idx_linea_suministro on erp.pedido_lineas(estado_suministro);


-- =========================================================
-- 4. ALBARANES Y ENTREGAS PARCIALES
-- =========================================================

create table erp.albaranes (
    id uuid primary key default gen_random_uuid(),
    numero varchar(40) not null unique,
    cliente_id uuid not null references erp.clientes(id) on delete restrict,
    fecha_albaran timestamptz not null default now(),
    estado varchar(20) not null default 'CONFIRMED'
        check (estado in ('DRAFT', 'CONFIRMED', 'CANCELLED')),
    direccion_entrega_texto text,
    observaciones text,
    creado_por uuid references erp.usuarios(id) on delete set null,
    created_at timestamptz not null default now()
);

create index idx_albaranes_cliente_fecha
    on erp.albaranes(cliente_id, fecha_albaran desc);

create table erp.albaran_lineas (
    id uuid primary key default gen_random_uuid(),
    albaran_id uuid not null references erp.albaranes(id) on delete restrict,
    pedido_linea_id uuid not null references erp.pedido_lineas(id) on delete restrict,
    numero_linea integer not null check (numero_linea > 0),
    descripcion_producto varchar(250) not null,
    unidad_medida varchar(20) not null,
    cantidad numeric(14,3) not null check (cantidad > 0),
    precio_unitario numeric(14,4) not null check (precio_unitario >= 0),
    tipo_iva numeric(5,2) not null check (tipo_iva between 0 and 100),
    descuento_porcentaje numeric(5,2) not null default 0 check (descuento_porcentaje between 0 and 100),
    unique (albaran_id, numero_linea)
);

create index idx_albaran_lineas_pedido_linea
    on erp.albaran_lineas(pedido_linea_id);

-- Impide que la suma de las entregas supere la cantidad confirmada del pedido.
create or replace function erp.validar_cantidad_entregada()
returns trigger
language plpgsql
as $$
declare
    v_confirmada numeric(14,3);
    v_entregada numeric(14,3);
begin
    select cantidad_confirmada
      into v_confirmada
      from erp.pedido_lineas
     where id = new.pedido_linea_id
     for update;

    if not found then
        raise exception 'No existe la línea de pedido indicada';
    end if;

    select coalesce(sum(cantidad), 0)
      into v_entregada
      from erp.albaran_lineas
     where pedido_linea_id = new.pedido_linea_id
       and id is distinct from new.id;

    if v_entregada + new.cantidad > v_confirmada then
        raise exception 'La cantidad entregada (%) supera la cantidad confirmada (%)',
            v_entregada + new.cantidad, v_confirmada;
    end if;

    return new;
end;
$$;

drop trigger if exists trg_validar_cantidad_entregada on erp.albaran_lineas;
create trigger trg_validar_cantidad_entregada
before insert or update of cantidad, pedido_linea_id
on erp.albaran_lineas
for each row execute function erp.validar_cantidad_entregada();

-- Comprueba que el cliente del albarán coincide con el cliente del pedido de origen.
create or replace function erp.validar_cliente_albaran_linea()
returns trigger
language plpgsql
as $$
declare
    v_cliente_pedido uuid;
    v_cliente_albaran uuid;
begin
    select p.cliente_id
      into v_cliente_pedido
      from erp.pedido_lineas pl
      join erp.pedidos p on p.id = pl.pedido_id
     where pl.id = new.pedido_linea_id;

    select cliente_id into v_cliente_albaran
      from erp.albaranes
     where id = new.albaran_id;

    if v_cliente_pedido is distinct from v_cliente_albaran then
        raise exception 'El cliente del albarán no coincide con el cliente del pedido';
    end if;

    return new;
end;
$$;

drop trigger if exists trg_validar_cliente_albaran_linea on erp.albaran_lineas;
create trigger trg_validar_cliente_albaran_linea
before insert or update of albaran_id, pedido_linea_id
on erp.albaran_lineas
for each row execute function erp.validar_cliente_albaran_linea();

-- =========================================================
-- 5. FACTURAS
-- =========================================================

create table erp.facturas (
    id uuid primary key default gen_random_uuid(),
    numero varchar(40) unique,
    serie varchar(10) not null default 'F',
    cliente_id uuid not null references erp.clientes(id) on delete restrict,
    fecha_emision date not null default current_date,
    estado varchar(20) not null default 'DRAFT'
        check (estado in ('DRAFT', 'ISSUED', 'PARTIALLY_PAID', 'PAID', 'VOID')),
    check (estado = 'DRAFT' or numero is not null),
    -- Fotografía de los datos fiscales en el momento de emitir.
    cliente_razon_social varchar(180) not null,
    cliente_cif_nif varchar(30),
    cliente_direccion text,
    base_imponible numeric(14,2) not null default 0 check (base_imponible >= 0),
    total_impuestos numeric(14,2) not null default 0 check (total_impuestos >= 0),
    total numeric(14,2) not null default 0 check (total >= 0),
    observaciones text,
    emitida_por uuid references erp.usuarios(id) on delete set null,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create index idx_facturas_cliente_fecha
    on erp.facturas(cliente_id, fecha_emision desc);
create index idx_facturas_estado on erp.facturas(estado);

-- Cada albarán completo se asigna a una única factura.
create table erp.factura_albaranes (
    id uuid primary key default gen_random_uuid(),
    factura_id uuid not null references erp.facturas(id) on delete restrict,
    albaran_id uuid not null unique references erp.albaranes(id) on delete restrict,
    unique (factura_id, albaran_id)
);

create index idx_factura_albaranes_factura
    on erp.factura_albaranes(factura_id);

-- Las líneas facturadas conservan el vínculo exacto con la línea del albarán.
create table erp.factura_lineas (
    id uuid primary key default gen_random_uuid(),
    factura_id uuid not null references erp.facturas(id) on delete restrict,
    albaran_linea_id uuid not null unique references erp.albaran_lineas(id) on delete restrict,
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

create index idx_factura_lineas_factura
    on erp.factura_lineas(factura_id);

-- Verifica que una línea facturada pertenece a un albarán incluido en esa misma factura.
create or replace function erp.validar_factura_linea_origen()
returns trigger
language plpgsql
as $$
declare
    v_albaran_id uuid;
begin
    select albaran_id into v_albaran_id
      from erp.albaran_lineas
     where id = new.albaran_linea_id;

    if not exists (
        select 1
          from erp.factura_albaranes fa
         where fa.factura_id = new.factura_id
           and fa.albaran_id = v_albaran_id
    ) then
        raise exception 'El albarán de origen no está asociado a esta factura';
    end if;

    return new;
end;
$$;

drop trigger if exists trg_validar_factura_linea_origen on erp.factura_lineas;
create trigger trg_validar_factura_linea_origen
before insert or update of factura_id, albaran_linea_id
on erp.factura_lineas
for each row execute function erp.validar_factura_linea_origen();

-- Comprueba que factura y albarán pertenecen al mismo cliente.
create or replace function erp.validar_cliente_factura_albaran()
returns trigger
language plpgsql
as $$
declare
    v_cliente_factura uuid;
    v_cliente_albaran uuid;
begin
    select cliente_id into v_cliente_factura
      from erp.facturas where id = new.factura_id;
    select cliente_id into v_cliente_albaran
      from erp.albaranes where id = new.albaran_id;

    if v_cliente_factura is distinct from v_cliente_albaran then
        raise exception 'La factura y el albarán deben pertenecer al mismo cliente';
    end if;

    return new;
end;
$$;

drop trigger if exists trg_validar_cliente_factura_albaran on erp.factura_albaranes;
create trigger trg_validar_cliente_factura_albaran
before insert or update of factura_id, albaran_id
on erp.factura_albaranes
for each row execute function erp.validar_cliente_factura_albaran();

-- =========================================================
-- 6. PAGOS
-- =========================================================

create table erp.pagos (
    id uuid primary key default gen_random_uuid(),
    factura_id uuid not null references erp.facturas(id) on delete restrict,
    fecha_pago timestamptz not null default now(),
    importe numeric(14,2) not null check (importe > 0),
    metodo_pago varchar(20) not null
        check (metodo_pago in ('TRANSFERENCIA', 'EFECTIVO', 'TARJETA', 'DOMICILIACION', 'OTRO')),
    referencia varchar(120),
    observaciones text,
    registrado_por uuid references erp.usuarios(id) on delete set null,
    created_at timestamptz not null default now()
);

create index idx_pagos_factura_fecha
    on erp.pagos(factura_id, fecha_pago);

-- =========================================================
-- 7. NUMERACIÓN CONCURRENTE DE DOCUMENTOS
-- =========================================================

create table erp.contadores_documentos (
    tipo varchar(20) not null check (tipo in ('PEDIDO', 'ALBARAN', 'FACTURA')),
    serie varchar(10) not null,
    anio integer not null,
    ultimo_numero bigint not null default 0 check (ultimo_numero >= 0),
    primary key (tipo, serie, anio)
);

-- Uso desde el backend: SELECT erp.siguiente_numero_documento('FACTURA', 'F', 2026);
create or replace function erp.siguiente_numero_documento(
    p_tipo varchar,
    p_serie varchar,
    p_anio integer
)
returns varchar
language plpgsql
as $$
declare
    v_numero bigint;
    v_prefijo text;
begin
    insert into erp.contadores_documentos(tipo, serie, anio, ultimo_numero)
    values (upper(p_tipo), p_serie, p_anio, 1)
    on conflict (tipo, serie, anio)
    do update set ultimo_numero = erp.contadores_documentos.ultimo_numero + 1
    returning ultimo_numero into v_numero;

    v_prefijo := case upper(p_tipo)
        when 'PEDIDO' then 'P-' || p_serie
        when 'ALBARAN' then 'A-' || p_serie
        when 'FACTURA' then p_serie
        else upper(p_tipo)
    end;

    return v_prefijo || '-' || p_anio::text || '-' || lpad(v_numero::text, greatest(6,length(v_numero::text)), '0');
end;
$$;

-- =========================================================
-- 8. updated_at AUTOMÁTICO
-- =========================================================

create or replace function erp.actualizar_updated_at()
returns trigger
language plpgsql
as $$
begin
    new.updated_at = now();
    return new;
end;
$$;

drop trigger if exists trg_clientes_updated_at on erp.clientes;
create trigger trg_clientes_updated_at before update on erp.clientes
for each row execute function erp.actualizar_updated_at();

drop trigger if exists trg_usuarios_updated_at on erp.usuarios;
create trigger trg_usuarios_updated_at before update on erp.usuarios
for each row execute function erp.actualizar_updated_at();

drop trigger if exists trg_proveedores_updated_at on erp.proveedores;
create trigger trg_proveedores_updated_at before update on erp.proveedores
for each row execute function erp.actualizar_updated_at();

drop trigger if exists trg_productos_updated_at on erp.productos;
create trigger trg_productos_updated_at before update on erp.productos
for each row execute function erp.actualizar_updated_at();

drop trigger if exists trg_pedidos_updated_at on erp.pedidos;
create trigger trg_pedidos_updated_at before update on erp.pedidos
for each row execute function erp.actualizar_updated_at();

drop trigger if exists trg_facturas_updated_at on erp.facturas;
create trigger trg_facturas_updated_at before update on erp.facturas
for each row execute function erp.actualizar_updated_at();

-- =========================================================
-- 9. VISTAS ÚTILES PARA EL PANEL
-- =========================================================

create or replace view erp.v_facturas_saldo as
select
    f.id,
    f.numero,
    f.cliente_id,
    f.fecha_emision,
    f.estado,
    f.total,
    coalesce(sum(p.importe), 0)::numeric(14,2) as total_pagado,
    greatest(f.total - coalesce(sum(p.importe), 0), 0)::numeric(14,2) as pendiente
from erp.facturas f
left join erp.pagos p on p.factura_id = f.id
group by f.id, f.numero, f.cliente_id, f.fecha_emision, f.estado, f.total;


-- Las claves de origen no se reasignan: crear una nueva línea/documento.
create function erp.proteger_origen() returns trigger language plpgsql as $$
begin
 if (to_jsonb(new) -> TG_ARGV[0]) is distinct from (to_jsonb(old) -> TG_ARGV[0]) then
   raise exception 'No se permite cambiar el origen: %', TG_ARGV[0];
 end if;
 return new;
end; $$;
create trigger trg_origen_cliente_id before update on erp.pedidos for each row execute function erp.proteger_origen('cliente_id');
create trigger trg_origen_pedido_id before update on erp.pedido_lineas for each row execute function erp.proteger_origen('pedido_id');
create trigger trg_origen_producto_id before update on erp.pedido_lineas for each row execute function erp.proteger_origen('producto_id');
create trigger trg_origen_proveedor_habitual_id before update on erp.pedido_lineas for each row execute function erp.proteger_origen('proveedor_habitual_id');
create trigger trg_origen_cliente_id before update on erp.albaranes for each row execute function erp.proteger_origen('cliente_id');
create trigger trg_origen_albaran_id before update on erp.albaran_lineas for each row execute function erp.proteger_origen('albaran_id');
create trigger trg_origen_pedido_linea_id before update on erp.albaran_lineas for each row execute function erp.proteger_origen('pedido_linea_id');
create trigger trg_origen_cliente_id before update on erp.facturas for each row execute function erp.proteger_origen('cliente_id');
create trigger trg_origen_factura_id before update on erp.factura_albaranes for each row execute function erp.proteger_origen('factura_id');
create trigger trg_origen_albaran_id before update on erp.factura_albaranes for each row execute function erp.proteger_origen('albaran_id');
create trigger trg_origen_factura_id before update on erp.factura_lineas for each row execute function erp.proteger_origen('factura_id');
create trigger trg_origen_albaran_linea_id before update on erp.factura_lineas for each row execute function erp.proteger_origen('albaran_linea_id');

create function erp.validar_reduccion_confirmada() returns trigger language plpgsql as $$
begin
 if new.cantidad_confirmada < (select coalesce(sum(cantidad),0) from erp.albaran_lineas where pedido_linea_id = old.id) then
  raise exception 'La cantidad confirmada no puede ser inferior a la ya asignada a albaranes';
 end if;
 return new;
end; $$;
create trigger trg_reduccion_confirmada before update of cantidad_confirmada on erp.pedido_lineas for each row execute function erp.validar_reduccion_confirmada();
create unique index uq_precio_especial_activo on erp.precios_especiales(cliente_id, producto_id) where activo;
create unique index uq_usuario_email_normalizado on erp.usuarios(lower(email));
-- Seguridad: esquema privado, sin acceso a roles de la Data API.
revoke all on schema erp from public;
revoke all on all tables in schema erp from public;
revoke all on all functions in schema erp from public;
alter default privileges in schema erp revoke execute on functions from public;
do $$
declare r text; t record;
begin
 for t in select tablename from pg_tables where schemaname = 'erp' loop
  execute format('alter table erp.%I enable row level security',t.tablename);
 end loop;
 foreach r in array array['anon','authenticated','service_role'] loop
  if exists(select 1 from pg_roles where rolname=r) then
   execute format('revoke all on schema erp from %I',r);
   execute format('revoke all on all tables in schema erp from %I',r);
   execute format('revoke all on all functions in schema erp from %I',r);
   execute format('alter default privileges in schema erp revoke all on tables from %I',r);
   execute format('alter default privileges in schema erp revoke all on functions from %I',r);
  end if;
 end loop;
end $$;
-- El rol de aplicación y sus políticas se aprovisionarán por separado, sin contraseña en Git.
