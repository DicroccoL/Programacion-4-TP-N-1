-- Candy Bar: ejecutar completo en SQL Editor después de cupones-configurables.sql.
-- Usa las tablas existentes; no carga productos ni precios ficticios.
begin;

alter table public.productos_candy add column if not exists activo boolean not null default true;
alter table public.combos add column if not exists activo boolean not null default true;
-- Las compras conservan lo ofrecido aunque administración cambie nombres o combos.
alter table public.orden_candy add column if not exists nombre_snapshot text;
alter table public.orden_candy add column if not exists contenido_snapshot text;
alter table public.orden_candy add column if not exists incluye_entrada_snapshot boolean not null default false;

-- El UUID de solicitud es una credencial aleatoria del intento, no un ID público de orden.
create table if not exists public.solicitudes_compra_candy (
  solicitud uuid primary key,
  usuario_id uuid references public.perfiles(id) on delete set null,
  orden_id uuid not null references public.ordenes(id) on delete cascade,
  firma text not null,
  comprobante jsonb not null,
  creada_en timestamptz not null default now()
);
alter table public.solicitudes_compra_candy enable row level security;
revoke all on public.solicitudes_compra_candy from anon, authenticated;

-- Solo expone el catálogo público. El modo administrativo exige rol comprobado en BD.
create or replace function public.obtener_catalogo_candy(p_admin boolean default false)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_resultado jsonb;
begin
  if p_admin and not exists(select 1 from public.perfiles where id=auth.uid() and rol='admin') then
    raise exception 'Solo administración puede consultar el catálogo completo';
  end if;
  select jsonb_build_object(
    'categorias', coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'nombre',c.nombre) order by c.nombre) from public.categorias_candy c),'[]'::jsonb),
    'productos', coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'categoriaId',p.categoria_id,'nombre',p.nombre,'precio',p.precio,'puntosNecesarios',p.puntos_necesarios,'activo',p.activo) order by p.nombre)
      from public.productos_candy p where p_admin or p.activo),'[]'::jsonb),
    'combos', coalesce((select jsonb_agg(jsonb_build_object(
      'id',c.id,'nombre',c.nombre,'precioFijo',c.precio_fijo,'incluyeEntrada',c.incluye_entrada,'destacado',c.destacado,'activo',c.activo,
      'productosIncluidos',coalesce((select jsonb_agg(jsonb_build_object('productoId',cp.producto_id,'cantidad',cp.cantidad,'producto',jsonb_build_object('id',p.id,'nombre',p.nombre,'precio',p.precio,'categoriaId',p.categoria_id,'activo',p.activo)) order by p.nombre)
        from public.combo_productos cp join public.productos_candy p on p.id=cp.producto_id where cp.combo_id=c.id),'[]'::jsonb)
      ) order by c.destacado desc,c.nombre) from public.combos c
      where p_admin or (c.activo and exists(select 1 from public.combo_productos where combo_id=c.id)
        and not exists(select 1 from public.combo_productos cp join public.productos_candy p on p.id=cp.producto_id where cp.combo_id=c.id and not p.activo))),'[]'::jsonb)
  ) into v_resultado;
  return v_resultado;
end; $$;

-- Toda escritura administrativa utiliza la misma operación, incluyendo composición de combos.
create or replace function public.guardar_catalogo_candy(p_tipo text, p_datos jsonb)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_id uuid; v_nombre text; v_precio numeric; v_item jsonb; v_items jsonb;
begin
  if not exists(select 1 from public.perfiles where id=auth.uid() and rol='admin') then
    raise exception 'Solo administración puede modificar Candy Bar';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('catalogo-candy',0));
  if jsonb_typeof(p_datos) is distinct from 'object' then raise exception 'Datos de catálogo inválidos'; end if;
  v_nombre := btrim(coalesce(p_datos->>'nombre',''));
  if length(v_nombre)<1 or length(v_nombre)>120 then raise exception 'Ingresá un nombre de hasta 120 caracteres'; end if;
  v_id := coalesce(nullif(p_datos->>'id','')::uuid,gen_random_uuid());
  if p_tipo='CATEGORIA' then
    if length(v_nombre)>80 then raise exception 'La categoría admite hasta 80 caracteres'; end if;
    insert into public.categorias_candy(id,nombre) values(v_id,v_nombre)
      on conflict(id) do update set nombre=excluded.nombre;
  elsif p_tipo='PRODUCTO' then
    v_precio := (p_datos->>'precio')::numeric;
    if v_precio is null or v_precio::text in ('NaN','Infinity','-Infinity') or v_precio<0 or v_precio>10000000 or round(v_precio,2)<>v_precio then
      raise exception 'Ingresá un precio válido con hasta dos decimales';
    end if;
    if not exists(select 1 from public.categorias_candy where id=(p_datos->>'categoriaId')::uuid) then raise exception 'Elegí una categoría existente'; end if;
    insert into public.productos_candy(id,categoria_id,nombre,precio,activo)
      values(v_id,(p_datos->>'categoriaId')::uuid,v_nombre,v_precio,coalesce((p_datos->>'activo')::boolean,true))
      on conflict(id) do update set categoria_id=excluded.categoria_id,nombre=excluded.nombre,precio=excluded.precio,activo=excluded.activo;
  elsif p_tipo='COMBO' then
    v_precio := (p_datos->>'precioFijo')::numeric;
    if v_precio is null or v_precio::text in ('NaN','Infinity','-Infinity') or v_precio<0 or v_precio>10000000 or round(v_precio,2)<>v_precio then
      raise exception 'Ingresá un precio fijo válido con hasta dos decimales';
    end if;
    v_items := p_datos->'productosIncluidos';
    if jsonb_typeof(v_items) is distinct from 'array' then raise exception 'El combo necesita productos'; end if;
    if jsonb_array_length(v_items) not between 1 and 20 then raise exception 'El combo necesita entre 1 y 20 productos distintos'; end if;
    if exists(select 1 from jsonb_array_elements(v_items) i group by i->>'productoId' having count(*)>1) then raise exception 'Hay productos repetidos en el combo'; end if;
    for v_item in select value from jsonb_array_elements(v_items) loop
      if coalesce(v_item->>'cantidad','') !~ '^([1-9]|10)$' then raise exception 'Usá entre 1 y 10 unidades por producto'; end if;
      if not exists(select 1 from public.productos_candy where id=(v_item->>'productoId')::uuid and (activo or not coalesce((p_datos->>'activo')::boolean,true))) then
        raise exception 'El combo contiene un producto inexistente o inactivo';
      end if;
    end loop;
    insert into public.combos(id,nombre,precio_fijo,incluye_entrada,destacado,activo)
      values(v_id,v_nombre,v_precio,coalesce((p_datos->>'incluyeEntrada')::boolean,false),coalesce((p_datos->>'destacado')::boolean,false),coalesce((p_datos->>'activo')::boolean,true))
      on conflict(id) do update set nombre=excluded.nombre,precio_fijo=excluded.precio_fijo,incluye_entrada=excluded.incluye_entrada,destacado=excluded.destacado,activo=excluded.activo;
    delete from public.combo_productos where combo_id=v_id;
    insert into public.combo_productos(combo_id,producto_id,cantidad)
      select v_id,(i->>'productoId')::uuid,(i->>'cantidad')::smallint from jsonb_array_elements(v_items) i;
  else raise exception 'Tipo de catálogo inválido'; end if;
  insert into public.log_actividad(usuario_id,accion,detalle) values(auth.uid(),'GUARDAR_CANDY',p_tipo||'; '||v_id||'; '||v_nombre);
  return v_id;
end; $$;

-- Confirma Candy solo o Candy + entradas. No recibe precios del navegador.
-- La función de entradas existente sigue validando edad, reservas, cupones y puntos.
create or replace function public.comprar_con_candy(
  p_items jsonb, p_solicitud uuid, p_funcion_id uuid, p_butaca_ids uuid[],
  p_token uuid, p_fecha_nacimiento date, p_asiste_adulto boolean, p_codigo_cupon text
) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_item jsonb; v_id uuid; v_cantidad integer; v_precio numeric; v_nombre text;
  v_contenido text; v_incluye boolean; v_entradas_combo integer := 0;
  v_total_candy numeric := 0; v_lineas jsonb := '[]'::jsonb;
  v_orden uuid; v_base jsonb; v_subtotal numeric := 0; v_total numeric;
  v_candy_pagado numeric; v_primera boolean; v_nacimiento date; v_cupon public.cupones_descuento;
  v_codigo text := nullif(upper(btrim(p_codigo_cupon)),'');
  v_total_entradas numeric := 0; v_descuento numeric := 0; v_porcentaje numeric := 0;
  v_precio_base numeric; v_puntos_anteriores integer := 0; v_puntos integer := 0;
  v_firma text; v_previa public.solicitudes_compra_candy; v_comprobante jsonb;
begin
  if p_solicitud is null then raise exception 'Falta el identificador de solicitud'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' then raise exception 'El pedido de Candy debe ser una lista'; end if;
  if jsonb_array_length(p_items) not between 1 and 20 then raise exception 'Elegí entre 1 y 20 artículos distintos'; end if;
  if exists(select 1 from jsonb_array_elements(p_items) i group by i->>'tipo',i->>'id' having count(*)>1) then raise exception 'Hay artículos repetidos en el pedido'; end if;

  -- Serializa reintentos idénticos; no vuelve a cobrar ni sumar puntos si se perdió la respuesta.
  perform pg_advisory_xact_lock(hashtextextended(p_solicitud::text,0));
  v_firma := md5(jsonb_build_object('items',p_items,'usuario',auth.uid(),'funcion',p_funcion_id,'butacas',p_butaca_ids,'token',p_token,'nacimiento',p_fecha_nacimiento,'adulto',p_asiste_adulto,'cupon',p_codigo_cupon)::text);
  select * into v_previa from public.solicitudes_compra_candy where solicitud=p_solicitud;
  if found then
    if v_previa.usuario_id is distinct from auth.uid() or v_previa.firma<>v_firma then raise exception 'La solicitud ya corresponde a otra compra'; end if;
    if not exists(select 1 from public.ordenes where id=v_previa.orden_id and estado='PAGADA') then raise exception 'La compra previa ya no está vigente'; end if;
    return v_previa.comprobante;
  end if;

  if auth.uid() is not null then
    perform 1 from public.perfiles where id=auth.uid() for update;
    if not found then raise exception 'No se encontró el perfil'; end if;
  end if;
  -- Impide que cambien precios/composición durante la compra por esta API.
  perform pg_advisory_xact_lock_shared(hashtextextended('catalogo-candy',0));
  for v_item in select value from jsonb_array_elements(p_items) loop
    v_id := (v_item->>'id')::uuid;
    if coalesce(v_item->>'cantidad','') !~ '^([1-9]|10)$' then raise exception 'Usá entre 1 y 10 unidades por artículo'; end if;
    v_cantidad := (v_item->>'cantidad')::integer;
    v_nombre := null; v_contenido := null; v_incluye := false;
    if v_item->>'tipo'='PRODUCTO' then
      select nombre,precio into v_nombre,v_precio from public.productos_candy where id=v_id and activo for share;
    elsif v_item->>'tipo'='COMBO' then
      select nombre,precio_fijo,incluye_entrada into v_nombre,v_precio,v_incluye from public.combos where id=v_id and activo for share;
      if not exists(select 1 from public.combo_productos where combo_id=v_id) or exists(
        select 1 from public.combo_productos cp join public.productos_candy p on p.id=cp.producto_id where cp.combo_id=v_id and not p.activo
      ) then raise exception 'Un combo ya no está disponible'; end if;
      select string_agg(cp.cantidad||' × '||p.nombre,' · ' order by p.nombre) into v_contenido
        from public.combo_productos cp join public.productos_candy p on p.id=cp.producto_id where cp.combo_id=v_id;
    else raise exception 'Tipo de artículo inválido'; end if;
    if v_nombre is null or v_precio is null or v_precio::text in ('NaN','Infinity','-Infinity') or v_precio<0 or v_precio>10000000 then raise exception 'Un artículo ya no está disponible o tiene un precio inválido'; end if;
    if v_incluye then v_entradas_combo := v_entradas_combo+v_cantidad; end if;
    v_total_candy := v_total_candy+v_precio*v_cantidad;
    v_lineas := v_lineas||jsonb_build_array(jsonb_build_object('tipo',v_item->>'tipo','id',v_id,'nombre',v_nombre,'cantidad',v_cantidad,'precioUnitario',v_precio,'total',v_precio*v_cantidad,'incluyeEntrada',v_incluye,'contenido',v_contenido));
  end loop;

  if p_funcion_id is not null then
    if coalesce(cardinality(p_butaca_ids),0) not between 1 and 8 or p_token is null then raise exception 'Seleccioná entre 1 y 8 butacas reservadas'; end if;
    if v_entradas_combo>cardinality(p_butaca_ids) then raise exception 'Necesitás una butaca por cada combo con entrada'; end if;
    select precio_base into v_precio_base from public.funciones where id=p_funcion_id for share;
    if v_precio_base is null then raise exception 'La función no está disponible'; end if;
    select to_jsonb(r) into v_base from public.comprar_orden_con_comprobante(p_funcion_id,p_butaca_ids,p_token,p_fecha_nacimiento,p_asiste_adulto,p_codigo_cupon) r;
    v_orden := (v_base->>'orden_id')::uuid;
    if v_orden is null then raise exception 'No se pudo crear la compra de entradas'; end if;
    v_porcentaje := coalesce((v_base->>'porcentaje_descuento')::numeric,0);
    select puntos_generados into v_puntos_anteriores from public.ordenes where id=v_orden;
    -- Los combos cubren primero entradas normales; VIP conserva solo su diferencia.
    -- Sus precios fijos se facturan en orden_candy y no se acumulan con cupones.
    with incluidas as (
      select e.id,b.tipo from public.entradas e join public.butacas b on b.id=e.butaca_id
      where e.orden_id=v_orden order by (b.tipo='VIP'),b.fila,b.numero limit v_entradas_combo
    ) update public.entradas e set precio_abonado=round(
      (case when i.tipo='VIP' then v_precio_base*0.5 else 0 end)*(1-v_porcentaje/100),2)
      from incluidas i where e.id=i.id;
    select coalesce(sum(precio_abonado),0) into v_total_entradas from public.entradas where orden_id=v_orden;
    v_subtotal := (v_base->>'subtotal')::numeric-v_precio_base*v_entradas_combo+v_total_candy;
  else
    if coalesce(cardinality(p_butaca_ids),0)<>0 or p_token is not null then raise exception 'La compra independiente no lleva butacas'; end if;
    if v_entradas_combo>0 then raise exception 'Elegí una función para comprar combos con entrada'; end if;
    -- En compras independientes también se verifica la primera compra y el cupón.
    if auth.uid() is not null then
      select not primera_compra_usada,fecha_nacimiento into v_primera,v_nacimiento from public.perfiles where id=auth.uid();
      if v_primera and not exists(select 1 from public.ordenes where usuario_id=auth.uid() and estado='PAGADA') then
        select porcentaje_primera_compra into v_porcentaje from public.configuracion_descuentos where id;
        v_porcentaje := coalesce(v_porcentaje,0);
        if v_porcentaje>0 then v_codigo := 'PRIMERA_COMPRA'; end if;
      end if;
    end if;
    if nullif(btrim(p_codigo_cupon),'') is not null then
      if auth.uid() is null then raise exception 'Iniciá sesión para usar cupones'; end if;
      select * into v_cupon from public.cupones_descuento where codigo=upper(btrim(p_codigo_cupon)) and activo for share;
      if not found then raise exception 'El cupón no existe o está inactivo'; end if;
      if v_cupon.solo_mayores_50 and (v_nacimiento is null or extract(year from age(current_date,v_nacimiento))<=50) then raise exception 'El cupón es exclusivo para mayores de 50 años'; end if;
      if v_cupon.porcentaje>v_porcentaje then v_porcentaje:=v_cupon.porcentaje; v_codigo:=v_cupon.codigo; end if;
    end if;
    v_subtotal := v_total_candy; v_total := v_total_candy;
    insert into public.ordenes(usuario_id,total,subtotal,estado,codigo_qr)
      values(auth.uid(),v_total,v_subtotal,'PAGADA',gen_random_uuid()::text) returning id into v_orden;
    v_base := jsonb_build_object('pelicula',null,'fecha_funcion',null,'sala',null,'formato',null,'idioma',null,'butacas','[]'::jsonb,'codigo_cupon',v_codigo);
    if auth.uid() is not null then update public.perfiles set primera_compra_usada=true where id=auth.uid(); end if;
  end if;

  insert into public.orden_candy(orden_id,producto_id,combo_id,cantidad,precio_abonado,nombre_snapshot,contenido_snapshot,incluye_entrada_snapshot)
    select v_orden,case when i->>'tipo'='PRODUCTO' then (i->>'id')::uuid end,
      case when i->>'tipo'='COMBO' then (i->>'id')::uuid end,(i->>'cantidad')::smallint,
      case when i->>'tipo'='PRODUCTO' then round((i->>'precioUnitario')::numeric*(1-v_porcentaje/100),2) else (i->>'precioUnitario')::numeric end,
      i->>'nombre',i->>'contenido',(i->>'incluyeEntrada')::boolean
      from jsonb_array_elements(v_lineas) i;
  select coalesce(sum(precio_abonado*cantidad),0) into v_candy_pagado from public.orden_candy where orden_id=v_orden;
  v_total := v_total_entradas+v_candy_pagado;
  v_descuento := greatest(0,v_subtotal-v_total);
  v_puntos := case when auth.uid() is null then 0 else floor(v_total)::integer end;
  update public.ordenes set total=v_total,subtotal=v_subtotal,descuento=v_descuento,puntos_generados=v_puntos,
    codigo_cupon=case when v_descuento>0 then v_base->>'codigo_cupon' end,
    porcentaje_descuento=case when v_descuento>0 then v_porcentaje else 0 end where id=v_orden;
  if auth.uid() is not null then
    update public.perfiles set puntos_fidelidad=coalesce(puntos_fidelidad,0)+v_puntos-v_puntos_anteriores where id=auth.uid();
  end if;
  select v_base||jsonb_build_object('orden_id',o.id,'codigo_qr',o.codigo_qr,'fecha_compra',o.fecha_compra,'estado',o.estado,
    'subtotal',o.subtotal,'descuento',o.descuento,'porcentaje_descuento',o.porcentaje_descuento,'codigo_cupon',o.codigo_cupon,
    'total',o.total,'total_candy',v_candy_pagado,'candy',v_lineas) into v_comprobante from public.ordenes o where o.id=v_orden;
  insert into public.solicitudes_compra_candy(solicitud,usuario_id,orden_id,firma,comprobante) values(p_solicitud,auth.uid(),v_orden,v_firma,v_comprobante);
  insert into public.log_actividad(usuario_id,accion,detalle) values(auth.uid(),'COMPRA_CANDY','Orden '||v_orden||'; Candy $'||v_total_candy);
  return v_comprobante;
end; $$;

-- Historial autenticado: solo devuelve comprobantes del usuario solicitante.
create or replace function public.obtener_mis_pedidos_candy()
returns setof jsonb language sql stable security definer set search_path = public, pg_temp as $$
  select s.comprobante||jsonb_build_object('estado',o.estado,'candy_retirado',o.qr_usado_candy)
  from public.solicitudes_compra_candy s join public.ordenes o on o.id=s.orden_id
  where o.usuario_id=auth.uid() order by o.fecha_compra desc limit 50;
$$;

-- Conserva el mismo QR y el uso único independiente por entradas / retiro de Candy.
-- El personal recibe el detalle del pedido al validar el retiro.
create or replace function public.validar_qr_orden(p_codigo text,p_tipo text)
returns text language plpgsql security definer set search_path = public, pg_temp as $$
declare v_orden public.ordenes; v_detalle text;
begin
  if not exists(select 1 from public.perfiles where id=auth.uid() and rol in ('empleado','admin')) then raise exception 'Solo empleados pueden validar códigos'; end if;
  select * into v_orden from public.ordenes where codigo_qr=p_codigo for update;
  if not found or v_orden.estado<>'PAGADA' then raise exception 'Código inválido o compra no pagada'; end if;
  if p_tipo='ENTRADAS' then
    if not exists(select 1 from public.entradas where orden_id=v_orden.id) then raise exception 'La orden no contiene entradas'; end if;
    if v_orden.qr_usado_entradas then raise exception 'El QR de entradas ya fue utilizado'; end if;
    update public.ordenes set qr_usado_entradas=true where id=v_orden.id;
  elsif p_tipo='CANDY' then
    if not exists(select 1 from public.orden_candy where orden_id=v_orden.id) then raise exception 'La orden no contiene productos de Candy Bar'; end if;
    if v_orden.qr_usado_candy then raise exception 'El QR de Candy Bar ya fue utilizado'; end if;
    select string_agg(oc.cantidad||' × '||coalesce(oc.nombre_snapshot,p.nombre,c.nombre)||
      case when oc.contenido_snapshot is not null then ' ('||oc.contenido_snapshot||')' else '' end,'; ' order by oc.id)
      into v_detalle from public.orden_candy oc left join public.productos_candy p on p.id=oc.producto_id left join public.combos c on c.id=oc.combo_id where oc.orden_id=v_orden.id;
    update public.ordenes set qr_usado_candy=true where id=v_orden.id;
  else raise exception 'Tipo de validación inválido'; end if;
  insert into public.log_actividad(usuario_id,accion,detalle) values(auth.uid(),'VALIDAR_QR',p_tipo||'; orden '||v_orden.id);
  return case when p_tipo='CANDY' then 'Candy Bar entregado: '||v_detalle else 'Código validado correctamente' end;
end; $$;

-- Evita acreditar una compra cuyos productos o entradas ya fueron utilizados.
-- Conserva la regla anterior: cuenta propia, orden pagada y más de dos horas antes.
create or replace function public.cancelar_mi_orden(p_orden_id uuid)
returns numeric language plpgsql security definer set search_path = public, pg_temp as $$
declare v_orden public.ordenes; v_inicio timestamptz;
begin
  select * into v_orden from public.ordenes where id=p_orden_id and usuario_id=auth.uid() for update;
  if not found then raise exception 'No se encontró una orden propia'; end if;
  if v_orden.estado<>'PAGADA' then raise exception 'Solo se pueden cancelar órdenes pagadas'; end if;
  if v_orden.qr_usado_candy or v_orden.qr_usado_entradas then raise exception 'No se puede cancelar: ya se retiró Candy Bar o se utilizaron las entradas'; end if;
  select min(f.fecha_hora_inicio) into v_inicio from public.entradas e join public.funciones f on f.id=e.funcion_id where e.orden_id=p_orden_id;
  if v_inicio is null or v_inicio<=now()+interval '2 hours' then raise exception 'La cancelación debe realizarse al menos dos horas antes de la función'; end if;
  update public.ordenes set estado='CANCELADA' where id=p_orden_id;
  update public.perfiles set saldo_credito=saldo_credito+v_orden.total,puntos_fidelidad=greatest(0,puntos_fidelidad-v_orden.puntos_generados) where id=auth.uid();
  insert into public.log_actividad(usuario_id,accion,detalle) values(auth.uid(),'CANCELAR_ORDEN','Orden '||p_orden_id||'; crédito otorgado: '||v_orden.total);
  return v_orden.total;
end; $$;

revoke all on function public.obtener_catalogo_candy(boolean) from public;
revoke all on function public.guardar_catalogo_candy(text,jsonb) from public;
revoke all on function public.comprar_con_candy(jsonb,uuid,uuid,uuid[],uuid,date,boolean,text) from public;
revoke all on function public.cancelar_mi_orden(uuid) from public;
revoke all on function public.obtener_mis_pedidos_candy() from public;
revoke all on function public.validar_qr_orden(text,text) from public;
grant execute on function public.obtener_catalogo_candy(boolean) to anon,authenticated;
grant execute on function public.guardar_catalogo_candy(text,jsonb) to authenticated;
grant execute on function public.comprar_con_candy(jsonb,uuid,uuid,uuid[],uuid,date,boolean,text) to anon,authenticated;
grant execute on function public.cancelar_mi_orden(uuid) to authenticated;
grant execute on function public.obtener_mis_pedidos_candy() to authenticated;
grant execute on function public.validar_qr_orden(text,text) to authenticated;
notify pgrst,'reload schema';
commit;
