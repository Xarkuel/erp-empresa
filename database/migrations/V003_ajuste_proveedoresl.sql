-- AJUSTE DEL MODELO: sustitucion de proveedor gestionada por la empresa
-- Aplicar DESPUES de:
--   1) erp_b2b_supabase_inicial.sql
--   2) erp_b2b_proveedores_habituales_migracion.sql
--
-- Resultado:
-- - Se conserva proveedor_habitual_id (proveedor habitual del cliente para ese producto).
-- - Se conserva proveedor_id (proveedor elegido para esta linea del pedido).
-- - La empresa registra directamente la sustitucion tras hablar con el cliente.
-- - No se requiere aprobacion digital ni campos especificos de aceptacion/motivo/empleado.

begin;

-- Eliminar el trigger y funcion anteriores que exigian aceptar digitalmente
-- el proveedor alternativo.
drop trigger if exists trg_validar_proveedor_pedido on public.pedido_lineas;
drop function if exists public.validar_proveedor_pedido();

-- Normalizar lineas que pudieran haber quedado en el estado anterior.
update public.pedido_lineas
   set estado_suministro = 'PENDIENTE_DISPONIBILIDAD'
 where estado_suministro = 'PENDIENTE_ACEPTACION_CLIENTE';

-- Eliminar la restriccion anterior y crear una mas sencilla.
alter table public.pedido_lineas
    drop constraint if exists ck_pedido_linea_estado_suministro;

alter table public.pedido_lineas
    add constraint ck_pedido_linea_estado_suministro
    check (estado_suministro in (
        'PENDIENTE_DISPONIBILIDAD',
        'CONFIRMADO',
        'NO_DISPONIBLE'
    ));

-- Quitar campos que ya no forman parte del flujo.
alter table public.pedido_lineas
    drop column if exists aceptacion_alternativa,
    drop column if exists motivo_cambio_proveedor,
    drop column if exists proveedor_asignado_por;

-- Un proveedor seleccionado por la empresa confirma el suministro de esa linea.
-- Si no hay proveedor seleccionado, la linea queda pendiente salvo que la empresa
-- la marque expresamente como no disponible.
create or replace function public.actualizar_estado_suministro_linea()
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

drop trigger if exists trg_actualizar_estado_suministro_linea on public.pedido_lineas;
create trigger trg_actualizar_estado_suministro_linea
before insert or update of proveedor_id, estado_suministro
on public.pedido_lineas
for each row execute function public.actualizar_estado_suministro_linea();

commit;

-- Flujo de uso desde Spring Boot:
-- 1) Al crear la linea, guardar proveedor_habitual_id desde
--    cliente_producto_proveedor. El cliente no elige ni modifica proveedores.
-- 2) Si el proveedor habitual esta disponible, la empresa copia ese ID a proveedor_id.
-- 3) Si no esta disponible, dejar proveedor_id = NULL y estado_suministro pendiente.
-- 4) Tras hablar por telefono con el cliente:
--      - si acepta la alternativa: asignar el proveedor alternativo a proveedor_id;
--      - si no acepta: mantener proveedor_id NULL y dejar pendiente o marcar NO_DISPONIBLE.
-- 5) La asignacion puntual NO modifica cliente_producto_proveedor.
--
-- Nota: el trigger automatiza el estado de suministro, pero los permisos para que
-- solo empleados seleccionen proveedor_id deben imponerse en Spring Security/RLS.
-- La llamada telefonica puede anotarse en observaciones_internas del pedido si se
-- desea conservar un registro operativo, sin añadir campos obligatorios a cada linea.
