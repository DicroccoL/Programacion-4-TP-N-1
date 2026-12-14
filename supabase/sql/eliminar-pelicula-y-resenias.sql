-- Baja lógica de películas y borrado de reseñas para administración.
-- Ejecutar este script una vez desde el SQL Editor del proyecto Supabase.
--
-- Una película "eliminada" queda con activa = false: deja de mostrarse en la
-- app, pero sus funciones, reseñas y ventas históricas se conservan.

-- ─── Película: columna de baja lógica ────────────────────────────────────────
ALTER TABLE public.peliculas
  ADD COLUMN IF NOT EXISTS activa boolean NOT NULL DEFAULT true;

-- ─── Película: baja lógica por RPC ───────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.eliminar_pelicula(p_pelicula_id text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM public.perfiles
    WHERE id = auth.uid()
      AND rol = 'admin'
  ) THEN
    RAISE EXCEPTION 'Solo un administrador puede eliminar películas.'
      USING ERRCODE = '42501';
  END IF;

  UPDATE public.peliculas
  SET activa = false
  WHERE id::text = p_pelicula_id
    AND activa = true;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'La película indicada ya no existe o ya fue eliminada.'
      USING ERRCODE = 'P0002';
  END IF;

  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.eliminar_pelicula(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.eliminar_pelicula(text) FROM anon;
GRANT EXECUTE ON FUNCTION public.eliminar_pelicula(text) TO authenticated;

-- ─── Reseña: borrado físico solo para administración ─────────────────────────
-- Las reseñas sí se borran de verdad: es moderación, no historial de compras.
CREATE OR REPLACE FUNCTION public.eliminar_resenia(p_resenia_id text)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM public.perfiles
    WHERE id = auth.uid()
      AND rol = 'admin'
  ) THEN
    RAISE EXCEPTION 'Solo un administrador puede eliminar reseñas.'
      USING ERRCODE = '42501';
  END IF;

  DELETE FROM public.resenias
  WHERE id::text = p_resenia_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'La reseña indicada ya no existe.'
      USING ERRCODE = 'P0002';
  END IF;

  RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.eliminar_resenia(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.eliminar_resenia(text) FROM anon;
GRANT EXECUTE ON FUNCTION public.eliminar_resenia(text) TO authenticated;
