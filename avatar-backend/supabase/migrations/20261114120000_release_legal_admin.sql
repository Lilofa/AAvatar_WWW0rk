-- =============================================
-- РЕЛИЗ 1.0.0: юридика, настройки, админка
--   * app_settings (support_contact без хардкода в клиенте)
--   * delete_my_account() — 152-ФЗ
--   * make_admin(phone) — выдача роли без затирания roles
-- =============================================

-- ---------------------------------------------
-- app_settings
-- ---------------------------------------------
CREATE TABLE IF NOT EXISTS public.app_settings (
  key         text PRIMARY KEY,
  value       text NOT NULL DEFAULT '',
  updated_at  timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.app_settings ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "app_settings_select_authenticated" ON public.app_settings;
CREATE POLICY "app_settings_select_authenticated"
ON public.app_settings FOR SELECT
TO authenticated
USING (true);

DROP POLICY IF EXISTS "app_settings_admin_write" ON public.app_settings;
CREATE POLICY "app_settings_admin_write"
ON public.app_settings FOR ALL
TO authenticated
USING (public.current_user_role() = 'admin')
WITH CHECK (public.current_user_role() = 'admin');

GRANT SELECT ON public.app_settings TO authenticated;
GRANT ALL ON public.app_settings TO service_role;

-- Плейсхолдер: заменить на реальный контакт поддержки в проде.
INSERT INTO public.app_settings (key, value)
VALUES ('support_contact', 'support@avatar-team.ru')
ON CONFLICT (key) DO NOTHING;

-- ---------------------------------------------
-- delete_my_account(): удаление аккаунта и ПДн
-- ---------------------------------------------
CREATE OR REPLACE FUNCTION public.delete_my_account()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_phone text;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'UNAUTHORIZED';
  END IF;

  SELECT phone INTO v_phone FROM public.profiles WHERE id = v_uid;

  -- Журнал не удаляем (аудит), но обезличиваем.
  UPDATE public.audit_log SET user_id = NULL WHERE user_id = v_uid;

  -- Заказы заказчика удаляются вместе с дочерними записями (CASCADE).
  DELETE FROM public.orders WHERE client_id = v_uid;

  -- Если пользователь был грузчиком — отвязываем от чужих заказов.
  UPDATE public.orders SET porter_id = NULL WHERE porter_id = v_uid;

  DELETE FROM public.order_responses WHERE porter_id = v_uid;
  DELETE FROM public.order_takers    WHERE porter_id = v_uid;
  DELETE FROM public.order_locations WHERE porter_id = v_uid;
  DELETE FROM public.messages        WHERE author_id  = v_uid;
  DELETE FROM public.reviews         WHERE author_id  = v_uid OR target_id = v_uid;
  DELETE FROM public.device_tokens   WHERE user_id    = v_uid;
  IF v_phone IS NOT NULL THEN
    DELETE FROM public.sms_codes WHERE phone = v_phone;
  END IF;

  -- profiles удалится каскадом (profiles.id → auth.users.id ON DELETE CASCADE).
  DELETE FROM auth.users WHERE id = v_uid;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_my_account() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.delete_my_account() TO authenticated;

-- ---------------------------------------------
-- make_admin(phone)
-- ---------------------------------------------
CREATE OR REPLACE FUNCTION public.make_admin(p_phone text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_target uuid;
BEGIN
  IF auth.uid() IS NULL OR public.current_user_role() <> 'admin' THEN
    RAISE EXCEPTION 'FORBIDDEN: only admin can grant admin';
  END IF;

  SELECT id INTO v_target
  FROM public.profiles
  WHERE regexp_replace(phone, '\D', '', 'g') =
        regexp_replace(p_phone, '\D', '', 'g')
  LIMIT 1;

  IF v_target IS NULL THEN
    RAISE EXCEPTION 'USER_NOT_FOUND';
  END IF;

  UPDATE public.profiles
  SET role  = 'admin',
      roles = ARRAY(
        SELECT DISTINCT r
        FROM unnest(COALESCE(roles, '{}'::text[]) || ARRAY['admin']) AS r
        WHERE r IS NOT NULL AND r <> ''
      )
  WHERE id = v_target;

  INSERT INTO public.audit_log (user_id, action, entity, entity_id, payload)
  VALUES (auth.uid(), 'admin_granted', 'profile', v_target,
          jsonb_build_object('phone', p_phone));
END;
$$;

REVOKE ALL ON FUNCTION public.make_admin(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.make_admin(text) TO authenticated;

-- ---------------------------------------------
-- admin_process_order_deadlines()
-- process_order_deadlines() — служебная (её зовёт cron), поэтому не должна
-- быть доступна любому авторизованному пользователю. Оставляем прямой вызов
-- только service_role, а для debug-панели — обёртку с проверкой admin.
-- ---------------------------------------------
REVOKE ALL ON FUNCTION public.process_order_deadlines() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.process_order_deadlines() FROM anon;
REVOKE ALL ON FUNCTION public.process_order_deadlines() FROM authenticated;
GRANT EXECUTE ON FUNCTION public.process_order_deadlines() TO service_role;

CREATE OR REPLACE FUNCTION public.admin_process_order_deadlines()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL OR public.current_user_role() <> 'admin' THEN
    RAISE EXCEPTION 'FORBIDDEN: only admin can process deadlines';
  END IF;

  PERFORM public.process_order_deadlines();

  INSERT INTO public.audit_log (user_id, action, entity, payload)
  VALUES (auth.uid(), 'admin_process_deadlines', 'system', '{}'::jsonb);
END;
$$;

REVOKE ALL ON FUNCTION public.admin_process_order_deadlines() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_process_order_deadlines() TO authenticated;

-- ---------------------------------------------
-- Владелец сервиса: номер Артёма +7 983 355-95-99
--   * существующий профиль сразу получает admin;
--   * новые профили с этим номером получают admin автоматически.
-- Телефон сравниваем по последним 10 цифрам (+7/8/скобки/дефисы не важны).
-- ---------------------------------------------
CREATE OR REPLACE FUNCTION public.ensure_owner_admin()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF right(regexp_replace(COALESCE(NEW.phone, ''), '\D', '', 'g'), 10)
       = '9833559599' THEN
    NEW.role := 'admin'::public.user_role;
    NEW.roles := ARRAY(
      SELECT DISTINCT r
      FROM unnest(COALESCE(NEW.roles, '{}'::text[]) || ARRAY['admin']) AS r
      WHERE r IS NOT NULL AND r <> ''
    );
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_ensure_owner_admin ON public.profiles;
CREATE TRIGGER trg_ensure_owner_admin
BEFORE INSERT OR UPDATE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.ensure_owner_admin();

UPDATE public.profiles
SET role = 'admin'::public.user_role,
    roles = ARRAY(
      SELECT DISTINCT r
      FROM unnest(COALESCE(roles, '{}'::text[]) || ARRAY['admin']) AS r
      WHERE r IS NOT NULL AND r <> ''
    )
WHERE right(regexp_replace(phone, '\D', '', 'g'), 10) = '9833559599';
