-- MIGRACION: proveedor habitual por cliente y producto + proveedor alternativo por pedido
-- Aplicar sobre el esquema ERP inicial ya creado.
-- Recomendado: ejecutar primero en Supabase de pruebas.

begin;

-- 1) Catálogo de productos que puede suministrar cada proveedor.
create table if not exists public.proveedor_productos (
    id uuid primary key default gen_random_uuid(),
    producto_id uuid not null references public.productos(id) on delete restrict,
    proveedor_id uuid not null references public.proveedores(id) on delete restrict,
    referencia_proveedor varchar(80),
    descripcion_proveedor varchar(250),
    activo boolean not null default true,
    created_at timestamptz not null default now(),
    unique (producto_id, proveedor_id)
);

create index if not exists idx_proveedor_productos_proveedor
    on public.proveedor_productos(proveedor_id);

-- 2) Proveedor habitual configurado para cada combinación cliente-producto.
create table if not exists public.cliente_producto_proveedor (
    id uuid primary key default gen_random_uuid(),
    cliente_id uuid not null references public.clientes(id) on delete restrict,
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
        references public.proveedor_productos(producto_id, proveedor_id)
        on delete restrict
);

-- Una única asignación habitual activa por cliente y producto.
create unique index if not exists uq_cliente_producto_proveedor_activo
    on public.cliente_producto_proveedor(cliente_id, producto_id)
    where activo = true;

create index if not exists idx_cpp_cliente_producto
    on public.cliente_producto_proveedor(cliente_id, producto_id);

-- 3) Ampliar la línea de pedido:
-- proveedor_habitual_id = proveedor propuesto según la configuración del cliente.
-- proveedor_id = proveedor finalmente seleccionado por la empresa para esta línea.
alter table public.pedido_lineas
    add column if not exists proveedor_habitual_id uuid,
    add column if not exists estado_suministro varchar(30) not null default 'PENDIENTE_DISPONIBILIDAD',
    add column if not exists aceptacion_alternativa varchar(20) not null default 'NO_APLICA',
    add column if not exists motivo_cambio_proveedor text,
    add column if not exists proveedor_asignado_por uuid references public.usuarios(id) on delete set null,
    add column if not exists fecha_asignacion_proveedor timestamptz;

alter table public.pedido_lineas
    add constraint ck_pedido_linea_estado_suministro
    check (estado_suministro in (
        'PENDIENTE_DISPONIBILIDAD',
        'PENDIENTE_ACEPTACION_CLIENTE',
        'CONFIRMADO',
        'NO_DISPONIBLE'
    ));

alter table public.pedido_lineas
    add constraint ck_pedido_linea_aceptacion_alternativa
    check (aceptacion_alternativa in ('NO_APLICA', 'PENDIENTE', 'ACEPTADA', 'RECHAZADA'));

-- Garantiza que tanto el proveedor habitual como el finalmente seleccionado
-- están relacionados con ese producto en el catálogo de proveedores.
alter table public.pedido_lineas
    add constraint fk_pedido_linea_proveedor_producto
    foreign key (producto_id, proveedor_id)
    references public.proveedor_productos(producto_id, proveedor_id)
    on delete restrict;

alter table public.pedido_lineas
    add constraint fk_pedido_linea_proveedor_habitual_producto
    foreign key (producto_id, proveedor_habitual_id)
    references public.proveedor_productos(producto_id, proveedor_id)
    on delete restrict;

create index if not exists idx_pedido_lineas_proveedor_habitual
    on public.pedido_lineas(proveedor_habitual_id);

create index if not exists idx_pedido_lineas_estado_suministro
    on public.pedido_lineas(estado_suministro);

-- 4) Al crear una línea, propone el proveedor habitual configurado para ese cliente/producto.
-- No confirma la línea ni selecciona un proveedor alternativo automáticamente.
create or replace function public.proponer_proveedor_habitual()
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
      from public.pedidos
     where id = new.pedido_id;

    if new.proveedor_habitual_id is null then
        select cpp.proveedor_id
          into v_proveedor_habitual
          from public.cliente_producto_proveedor cpp
         where cpp.cliente_id = v_cliente_id
           and cpp.producto_id = new.producto_id
           and cpp.activo = true
           and cpp.fecha_inicio <= current_date
           and (cpp.fecha_fin is null or cpp.fecha_fin >= current_date)
         limit 1;

        new.proveedor_habitual_id := v_proveedor_habitual;
    end if;

    -- Si aún no hay proveedor elegido por la empresa, se deja sin asignar.
    -- El proveedor habitual queda guardado por separado como propuesta.
    if new.proveedor_id is null then
        new.estado_suministro := 'PENDIENTE_DISPONIBILIDAD';
    end if;

    return new;
end;
$$;

drop trigger if exists trg_proponer_proveedor_habitual on public.pedido_lineas;
create trigger trg_proponer_proveedor_habitual
before insert on public.pedido_lineas
for each row execute function public.proponer_proveedor_habitual();

-- 5) Validar la selección de proveedor y el uso de alternativas.
-- La selección de proveedor alternativo debe realizarla la empresa en el backend.
create or replace function public.validar_proveedor_pedido()
returns trigger
language plpgsql
as $$
begin
    if new.proveedor_id is not null and new.proveedor_habitual_id is not null
       and new.proveedor_id <> new.proveedor_habitual_id then

        if nullif(trim(new.motivo_cambio_proveedor), '') is null then
            raise exception 'Indica el motivo del cambio de proveedor';
        end if;

        if new.aceptacion_alternativa not in ('PENDIENTE', 'ACEPTADA', 'RECHAZADA') then
            raise exception 'Un proveedor alternativo requiere registrar la aceptación del cliente';
        end if;

        if new.aceptacion_alternativa = 'PENDIENTE' then
            new.estado_suministro := 'PENDIENTE_ACEPTACION_CLIENTE';
        elsif new.aceptacion_alternativa = 'RECHAZADA' then
            new.estado_suministro := 'PENDIENTE_DISPONIBILIDAD';
            new.proveedor_id := null;
        elsif new.aceptacion_alternativa = 'ACEPTADA' then
            new.estado_suministro := 'CONFIRMADO';
        end if;

    elsif new.proveedor_id is not null then
        new.aceptacion_alternativa := 'NO_APLICA';
        new.estado_suministro := 'CONFIRMADO';
    end if;

    return new;
end;
$$;

drop trigger if exists trg_validar_proveedor_pedido on public.pedido_lineas;
create trigger trg_validar_proveedor_pedido
before insert or update of proveedor_id, proveedor_habitual_id, aceptacion_alternativa,
    motivo_cambio_proveedor
on public.pedido_lineas
for each row execute function public.validar_proveedor_pedido();

commit;

-- Flujo recomendado en Spring Boot:
-- A) Al crear el pedido, el backend obtiene proveedor_habitual_id de
--    cliente_producto_proveedor. El cliente no envía ni modifica proveedor_id.
-- B) La empresa revisa disponibilidad del proveedor habitual.
-- C) Si no hay disponibilidad, puede dejar proveedor_id = NULL y la línea pendiente.
-- D) Si la empresa propone un proveedor alternativo, guarda proveedor_id,
--    motivo_cambio_proveedor y aceptacion_alternativa = 'PENDIENTE'.
-- E) Cuando el cliente acepta, el backend cambia aceptacion_alternativa a 'ACEPTADA'.
--    La línea queda CONFIRMADO. Si rechaza, se limpia el proveedor alternativo
--    y la línea vuelve a PENDIENTE_DISPONIBILIDAD para esperar al habitual u otra solución.
-- F) Un cambio de proveedor en una línea de pedido NO actualiza
--    cliente_producto_proveedor. El cambio habitual se hace en una pantalla
--    administrativa independiente y explícita.
--
-- Nota: el trigger de validación es una salvaguarda de datos, no sustituye
-- autenticación/autorización. La restricción de que solo empleados puedan
-- seleccionar proveedores alternativos debe imponerse también en Spring Security
-- y mediante RLS si se habilita acceso directo desde clientes.
