-- ============================================================
-- РЕЛИЗ 1.0.0 — SECURITY HARDENING (15.11.2026)
--
-- Аудит перед публикацией нашёл:
--   1. RLS не был включён на 7 таблицах (sms_codes, messages,
--      order_* , device_tokens) — при grant ALL из init_schema
--      anon/authenticated могли читать и писать их напрямую.
--      Для sms_codes это означало вход под любым номером.
--   2. add_role() разрешал любому авторизованному выдать себе admin.
--   3. profiles.roles можно было поменять прямым UPDATE, а затем
--      switch_role('admin') — обход RLS.
--   4. verify-sms/handle_new_user доверяли role из запроса клиента.
--   5. Заказчик не мог читать/писать чат своего же заказа.
--   6. Прямые INSERT в order_takers/stages/locations позволяли
--      грузчику самому вступить в бригаду и обойти mark_stage.
--   7. submit_review считал рейтинг дважды (триггер + функция).
--   8. ensure_owner_admin давал admin по номеру телефона из кода.
--   9. profiles_gen_referral_code — триггерная функция, её нельзя
--      вызвать через RPC (рефералка падала).
--
-- Миграция идемпотентна: можно накатывать повторно.
-- ============================================================

-- ------------------------------------------------------------
-- 1. RLS на ВСЕХ таблицах public. Политики без этого не работают.
-- ------------------------------------------------------------
ALTER TABLE public.profiles        ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.orders          ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reviews         ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.audit_log       ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_responses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_takers    ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_stages    ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.messages        ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_locations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_tokens   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sms_codes       ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.app_settings    ENABLE ROW LEVEL SECURITY;

-- ------------------------------------------------------------
-- 2. Убираем широчайшие гранты из init_schema
--    (GRANT ALL ON ALL TABLES TO anon, authenticated).
--    Дальше выдаём только необходимое и только authenticated.
-- ------------------------------------------------------------
REVOKE ALL ON ALL TABLES    IN SCHEMA public FROM anon;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM anon;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM anon;

REVOKE ALL ON ALL TABLES    IN SCHEMA public FROM authenticated;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM authenticated;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM authenticated;

GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;

-- Таблицы: чтение/запись только там, где клиент реально работает
-- напрямую. Всё остальное — через SECURITY DEFINER RPC.
GRANT SELECT, INSERT, UPDATE ON public.profiles        TO authenticated;
GRANT SELECT, INSERT         ON public.orders          TO authenticated;
GRANT SELECT                 ON public.reviews         TO authenticated;
GRANT SELECT                 ON public.audit_log       TO authenticated;
GRANT SELECT                 ON public.order_responses TO authenticated;
GRANT SELECT                 ON public.order_takers    TO authenticated;
GRANT SELECT                 ON public.order_stages    TO authenticated;
GRANT SELECT, INSERT         ON public.messages        TO authenticated;
GRANT SELECT                 ON public.order_locations TO authenticated;
GRANT SELECT                 ON public.device_tokens   TO authenticated;
GRANT SELECT                 ON public.app_settings    TO authenticated;
-- sms_codes: ни anon, ни authenticated. Только service_role (edge-функции).

-- Будущие объекты public не должны автоматически открываться клиентам.
ALTER DEFAULT PRIVILEGES IN SCHEMA public
  REVOKE ALL ON TABLES FROM anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public
  REVOKE ALL ON SEQUENCES FROM anon, authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public
  REVOKE ALL ON FUNCTIONS FROM anon, authenticated;

-- ------------------------------------------------------------
-- 3. Хелперы
-- ------------------------------------------------------------

-- Заблокированный пользователь теряет роль → все role-based
-- политики и RPC перестают его пускать.
CREATE OR REPLACE FUNCTION public.current_user_role()
RETURNS public.user_role
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT CASE WHEN is_blocked THEN NULL ELSE role END
  FROM public.profiles
  WHERE id = auth.uid();
$$;

-- ------------------------------------------------------------
-- 4. handle_new_user: НЕ доверяем role/invited_by из метаданных
--    без проверки. Телефон берём из метаданных (verify-sms кладёт
--    его туда), а не из синтетического email.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_role    text := COALESCE(NULLIF(NEW.raw_user_meta_data->>'role', ''), 'client');
  v_phone   text := COALESCE(
                      NULLIF(NEW.raw_user_meta_data->>'phone', ''),
                      NULLIF(NEW.phone, ''),
                      NEW.email,
                      ''
                    );
  v_name    text := NULLIF(left(btrim(COALESCE(NEW.raw_user_meta_data->>'full_name', '')), 100), '');
  v_invited uuid;
BEGIN
  -- Пользователь может выбрать только client/porter.
  IF v_role NOT IN ('client', 'porter') THEN
    v_role := 'client';
  END IF;

  -- invited_by приходит из клиента: принимаем только существующий профиль.
  BEGIN
    v_invited := NULLIF(NEW.raw_user_meta_data->>'invited_by', '')::uuid;
  EXCEPTION WHEN others THEN
    v_invited := NULL;
  END;
  IF v_invited IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = v_invited) THEN
    v_invited := NULL;
  END IF;

  INSERT INTO public.profiles (id, phone, role, roles, full_name, invited_by)
  VALUES (NEW.id, v_phone, v_role::public.user_role, ARRAY[v_role], v_name, v_invited)
  ON CONFLICT (id) DO NOTHING;

  RETURN NEW;
END;
$$;

-- ------------------------------------------------------------
-- 5. Профиль: пользователь может менять только «безопасные» поля.
--    role/roles/рейтинг/баланс/блокировка — только через RPC
--    (switch_role/add_role/make_admin) или service_role.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_profile_updates()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- service_role / cron / внутренние операции без JWT.
  IF auth.uid() IS NULL THEN
    RETURN NEW;
  END IF;

  -- Флаг ставится только нашими SECURITY DEFINER RPC на время транзакции.
  IF current_setting('app.allow_profile_update', true) = 'on' THEN
    RETURN NEW;
  END IF;

  IF public.current_user_role() = 'admin' THEN
    RETURN NEW;
  END IF;

  IF NEW.role            IS DISTINCT FROM OLD.role
     OR NEW.roles          IS DISTINCT FROM OLD.roles
     OR NEW.active_role    IS DISTINCT FROM OLD.active_role
     OR NEW.is_blocked     IS DISTINCT FROM OLD.is_blocked
     OR NEW.balance        IS DISTINCT FROM OLD.balance
     OR NEW.rating         IS DISTINCT FROM OLD.rating
     OR NEW.reviews_count  IS DISTINCT FROM OLD.reviews_count
     OR NEW.completed_count IS DISTINCT FROM OLD.completed_count
     OR NEW.fail_count     IS DISTINCT FROM OLD.fail_count
     OR NEW.referral_code  IS DISTINCT FROM OLD.referral_code
     OR NEW.invited_by     IS DISTINCT FROM OLD.invited_by
     OR NEW.phone          IS DISTINCT FROM OLD.phone
     OR NEW.pool           IS DISTINCT FROM OLD.pool
  THEN
    RAISE EXCEPTION 'FORBIDDEN: profile field is read-only';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_profile_updates ON public.profiles;
CREATE TRIGGER trg_guard_profile_updates
BEFORE UPDATE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.guard_profile_updates();

-- Политики profiles: вместо «видно всем всё» — себе, админам,
-- участникам общих заказов и тем, кого я пригласил.
DROP POLICY IF EXISTS "profiles_select_authenticated" ON public.profiles;
DROP POLICY IF EXISTS "profiles_select_visible"      ON public.profiles;

CREATE POLICY "profiles_select_visible"
ON public.profiles FOR SELECT
TO authenticated
USING (
  id = auth.uid()
  OR public.current_user_role() IN ('dispatcher', 'admin')
  OR invited_by = auth.uid()
  OR EXISTS (
    SELECT 1
    FROM public.orders o
    WHERE o.client_id = auth.uid()
      AND (o.porter_id = profiles.id
           OR EXISTS (SELECT 1 FROM public.order_takers t
                      WHERE t.order_id = o.id AND t.porter_id = profiles.id))
  )
  OR EXISTS (
    SELECT 1
    FROM public.order_takers mine
    JOIN public.order_takers theirs ON theirs.order_id = mine.order_id
    WHERE mine.porter_id = auth.uid()
      AND theirs.porter_id = profiles.id
  )
);

-- UPDATE — только своя строка, чувствительные поля закрывает триггер.
DROP POLICY IF EXISTS "profiles_update_own" ON public.profiles;
CREATE POLICY "profiles_update_own"
ON public.profiles FOR UPDATE
TO authenticated
USING (auth.uid() = id)
WITH CHECK (auth.uid() = id);

DROP POLICY IF EXISTS "profiles_insert_self" ON public.profiles;
CREATE POLICY "profiles_insert_self"
ON public.profiles FOR INSERT
TO authenticated
WITH CHECK (
  auth.uid() = id
  AND role IN ('client', 'porter')
  AND (roles IS NULL OR roles <@ ARRAY['client', 'porter']::text[])
);

-- Публичная карточка без телефона/баланса: нужна для имён в чате,
-- бригаде и отзывах. Читается через view, а не через таблицу.
DROP VIEW IF EXISTS public.profiles_public;
CREATE VIEW public.profiles_public AS
SELECT id, full_name, role, roles, pool, avatar_url, city,
       rating, reviews_count, completed_count, fail_count
FROM public.profiles;

REVOKE ALL ON public.profiles_public FROM anon;
GRANT SELECT ON public.profiles_public TO authenticated;

-- ------------------------------------------------------------
-- 6. Роли: add_role/switch_role остаются, но только client/porter.
--    admin/dispatcher выдаются исключительно через make_admin.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.add_role(p_role text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHORIZED';
  END IF;

  IF p_role NOT IN ('client', 'porter') THEN
    RAISE EXCEPTION 'FORBIDDEN: only client/porter can be self-assigned';
  END IF;

  PERFORM set_config('app.allow_profile_update', 'on', true);

  UPDATE public.profiles
  SET roles = ARRAY(
        SELECT DISTINCT r
        FROM unnest(COALESCE(roles, '{}'::text[]) || ARRAY[p_role]) AS r
        WHERE r IN ('client', 'porter')
      )
  WHERE id = auth.uid();
END;
$$;

CREATE OR REPLACE FUNCTION public.switch_role(p_role text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHORIZED';
  END IF;

  IF p_role NOT IN ('client', 'porter', 'dispatcher', 'admin') THEN
    RAISE EXCEPTION 'VALIDATION_FAILED: unknown role %', p_role;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = auth.uid()
      AND (p_role = ANY(roles) OR role::text = p_role)
  ) THEN
    RAISE EXCEPTION 'ROLE_NOT_ASSIGNED: role % is not assigned to user', p_role;
  END IF;

  PERFORM set_config('app.allow_profile_update', 'on', true);

  UPDATE public.profiles
  SET active_role = p_role,
      role        = p_role::public.user_role
  WHERE id = auth.uid();
END;
$$;

-- ------------------------------------------------------------
-- 7. make_admin: единственный путь выдачи admin (только из admin).
--    Убираем старый бэкдор по номеру телефона.
-- ------------------------------------------------------------
DROP TRIGGER IF EXISTS trg_ensure_owner_admin ON public.profiles;
DROP FUNCTION IF EXISTS public.ensure_owner_admin() CASCADE;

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
        regexp_replace(COALESCE(p_phone, ''), '\D', '', 'g')
  LIMIT 1;

  IF v_target IS NULL THEN
    RAISE EXCEPTION 'USER_NOT_FOUND';
  END IF;

  PERFORM set_config('app.allow_profile_update', 'on', true);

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

-- ------------------------------------------------------------
-- 8. Чат заказа: заказчик — полноценный участник.
-- ------------------------------------------------------------
DROP POLICY IF EXISTS "messages_select_participants" ON public.messages;
CREATE POLICY "messages_select_participants"
ON public.messages FOR SELECT
TO authenticated
USING (
  public.current_user_role() IN ('dispatcher', 'admin')
  OR EXISTS (SELECT 1 FROM public.orders o
             WHERE o.id = messages.order_id AND o.client_id = auth.uid())
  OR EXISTS (SELECT 1 FROM public.order_takers t
             WHERE t.order_id = messages.order_id AND t.porter_id = auth.uid())
);

DROP POLICY IF EXISTS "messages_insert_participants" ON public.messages;
CREATE POLICY "messages_insert_participants"
ON public.messages FOR INSERT
TO authenticated
WITH CHECK (
  auth.uid() = author_id
  AND (
    public.current_user_role() IN ('dispatcher', 'admin')
    OR EXISTS (SELECT 1 FROM public.orders o
               WHERE o.id = messages.order_id AND o.client_id = auth.uid())
    OR EXISTS (SELECT 1 FROM public.order_takers t
               WHERE t.order_id = messages.order_id AND t.porter_id = auth.uid())
  )
);

-- ------------------------------------------------------------
-- 9. Прямые записи в служебные таблицы закрываем полностью.
--    Они уже отозваны грантами выше; политики приводим в порядок,
--    чтобы они не «ожили» при случайном возврате грантов.
-- ------------------------------------------------------------
DROP POLICY IF EXISTS "takers_insert_system" ON public.order_takers;
CREATE POLICY "takers_insert_system"
ON public.order_takers FOR INSERT
TO authenticated
WITH CHECK (public.current_user_role() IN ('dispatcher', 'admin'));

DROP POLICY IF EXISTS "stages_insert_own" ON public.order_stages;
CREATE POLICY "stages_insert_own"
ON public.order_stages FOR INSERT
TO authenticated
WITH CHECK (
  porter_id = auth.uid()
  AND EXISTS (
    SELECT 1 FROM public.order_takers t
    JOIN public.orders o ON o.id = t.order_id
    WHERE t.order_id = order_stages.order_id
      AND t.porter_id = auth.uid()
      AND o.status IN ('accepted', 'in_progress')
  )
);

DROP POLICY IF EXISTS "locations_insert_own" ON public.order_locations;
CREATE POLICY "locations_insert_own"
ON public.order_locations FOR INSERT
TO authenticated
WITH CHECK (
  porter_id = auth.uid()
  AND EXISTS (SELECT 1 FROM public.order_takers t
              WHERE t.order_id = order_locations.order_id
                AND t.porter_id = auth.uid())
);

-- ------------------------------------------------------------
-- 10. Отмена заказа — атомарно и с проверками (вместо прямого
--     UPDATE + DELETE, который RLS всё равно бы не пропустил).
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.cancel_order(
  p_order_id uuid,
  p_reason   text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order public.orders;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHORIZED';
  END IF;

  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF v_order.id IS NULL THEN
    RAISE EXCEPTION 'ORDER_NOT_FOUND';
  END IF;

  IF v_order.client_id <> auth.uid() THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: only the client can cancel';
  END IF;

  IF v_order.status NOT IN ('created', 'accepted') THEN
    RAISE EXCEPTION 'VALIDATION_FAILED: cannot cancel order in status %', v_order.status;
  END IF;

  UPDATE public.orders
  SET status       = 'cancelled',
      cancelled_at = now(),
      comment      = COALESCE(NULLIF(btrim(p_reason), ''), comment)
  WHERE id = p_order_id;

  UPDATE public.order_responses
  SET status = 'declined'
  WHERE order_id = p_order_id AND status = 'pending';

  DELETE FROM public.order_takers WHERE order_id = p_order_id;

  INSERT INTO public.audit_log (user_id, action, entity, entity_id, payload)
  VALUES (auth.uid(), 'order_cancelled_by_client', 'order', p_order_id,
          jsonb_build_object('reason', p_reason));
END;
$$;

-- ------------------------------------------------------------
-- 11. Рефералка: нормальный RPC вместо триггерной функции.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.ensure_referral_code()
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid  uuid := auth.uid();
  v_code text;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'UNAUTHORIZED';
  END IF;

  SELECT referral_code INTO v_code FROM public.profiles WHERE id = v_uid;
  IF v_code IS NOT NULL AND v_code <> '' THEN
    RETURN v_code;
  END IF;

  PERFORM set_config('app.allow_profile_update', 'on', true);

  UPDATE public.profiles
  SET referral_code = upper(substring(md5(v_uid::text || clock_timestamp()::text) FROM 1 FOR 8))
  WHERE id = v_uid
  RETURNING referral_code INTO v_code;

  RETURN v_code;
END;
$$;

-- ------------------------------------------------------------
-- 12. Отзывы: не считаем рейтинг дважды.
--     Триггер reviews_recalc_rating — единственный источник истины.
-- ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.reviews_recalc_rating()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM set_config('app.allow_profile_update', 'on', true);

  UPDATE public.profiles p
  SET rating        = sub.avg_rating,
      reviews_count = sub.cnt
  FROM (
    SELECT round(avg(rating)::numeric, 2) AS avg_rating,
           count(*)                       AS cnt
    FROM public.reviews
    WHERE target_id = NEW.target_id
  ) sub
  WHERE p.id = NEW.target_id;

  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.submit_review(
  p_order_id  uuid,
  p_rating    int,
  p_text      text DEFAULT NULL,
  p_target_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order     public.orders;
  v_review_id uuid;
BEGIN
  IF p_rating NOT BETWEEN 1 AND 5 THEN
    RAISE EXCEPTION 'VALIDATION_FAILED: rating must be 1..5';
  END IF;

  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id;
  IF v_order.id IS NULL THEN
    RAISE EXCEPTION 'ORDER_NOT_FOUND';
  END IF;

  IF v_order.client_id <> auth.uid() THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: only client can review';
  END IF;

  IF v_order.status <> 'completed' THEN
    RAISE EXCEPTION 'VALIDATION_FAILED: order not completed';
  END IF;

  -- Отзыв можно оставить только участнику бригады этого заказа.
  IF p_target_id IS NOT NULL THEN
    IF p_target_id = auth.uid() THEN
      RAISE EXCEPTION 'VALIDATION_FAILED: cannot review yourself';
    END IF;
    IF NOT EXISTS (
      SELECT 1 FROM public.order_takers
      WHERE order_id = p_order_id AND porter_id = p_target_id
    ) THEN
      RAISE EXCEPTION 'VALIDATION_FAILED: target is not assigned to this order';
    END IF;
  END IF;

  INSERT INTO public.reviews (order_id, author_id, target_id, rating, text)
  VALUES (p_order_id, auth.uid(), p_target_id, p_rating, p_text)
  RETURNING id INTO v_review_id;

  -- Рейтинг пересчитывает trg_reviews_recalc (AFTER INSERT).
  RETURN v_review_id;
END;
$$;

-- ------------------------------------------------------------
-- 13. finish_order: рейтинг не должен переполнять numeric(3,2).
--     Оставляем начисление, но расширяем колонку; completed_count
--     теперь не перетирается отзывами.
-- ------------------------------------------------------------
ALTER TABLE public.profiles
  ALTER COLUMN rating TYPE numeric(10, 2);

CREATE OR REPLACE FUNCTION public.finish_order(
  p_order_id       uuid,
  p_went_well      boolean,
  p_result_comment text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order         public.orders;
  v_started       timestamptz;
  v_finished      timestamptz;
  v_minutes       int;
  v_hours         numeric;
  v_total         numeric;
  v_rating_delta  int;
  v_is_lead       boolean;
  v_user_id       uuid := auth.uid();
BEGIN
  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF v_order.id IS NULL THEN
    RAISE EXCEPTION 'ORDER_NOT_FOUND';
  END IF;

  SELECT is_lead INTO v_is_lead
  FROM public.order_takers
  WHERE order_id = p_order_id AND porter_id = v_user_id;

  IF NOT COALESCE(v_is_lead, false) THEN
    RAISE EXCEPTION 'PERMISSION_DENIED: only lead can finish order';
  END IF;

  IF v_order.status <> 'in_progress' THEN
    RAISE EXCEPTION 'STAGE_INVALID_ORDER: order is %', v_order.status;
  END IF;

  SELECT created_at INTO v_started
  FROM public.order_stages
  WHERE order_id = p_order_id AND porter_id = v_user_id AND stage = 'started';

  IF v_started IS NULL THEN
    RAISE EXCEPTION 'STAGE_NOT_YOUR_TURN: started stage missing';
  END IF;

  v_finished := now();
  v_minutes  := greatest(1, extract(epoch from (v_finished - v_started))::int / 60);
  v_hours    := ceil(v_minutes::numeric / 30) * 0.5;
  v_total    := v_hours * v_order.people_count;
  v_rating_delta := 2;

  PERFORM set_config('app.allow_profile_update', 'on', true);

  UPDATE public.orders
  SET status         = 'completed',
      completed_at   = v_finished,
      went_well      = p_went_well,
      result_comment = p_result_comment
  WHERE id = p_order_id;

  UPDATE public.profiles
  SET rating          = rating + v_rating_delta,
      completed_count = completed_count + 1
  WHERE id IN (
    SELECT porter_id FROM public.order_takers WHERE order_id = p_order_id
  );

  INSERT INTO public.audit_log (user_id, action, entity, entity_id, payload)
  VALUES (v_user_id, 'order_finished', 'order', p_order_id,
          jsonb_build_object('went_well', p_went_well, 'minutes', v_minutes));

  RETURN jsonb_build_object(
    'order_id',       p_order_id,
    'hours',          v_hours,
    'total_hours',    v_total,
    'minutes_worked', v_minutes,
    'rating_delta',   v_rating_delta,
    'money_delta',    NULL,
    'finished_at',    v_finished
  );
END;
$$;

-- ------------------------------------------------------------
-- 14. Порядок в orders: прямые UPDATE больше не нужны.
--     Все переходы — через RPC (accept/approve/cancel/finish/
--     force_close/find_replacement), они SECURITY DEFINER.
-- ------------------------------------------------------------
DROP POLICY IF EXISTS "orders_accept_porter"     ON public.orders;
DROP POLICY IF EXISTS "orders_update_own_porter" ON public.orders;
DROP POLICY IF EXISTS "orders_cancel_own_client" ON public.orders;

-- ------------------------------------------------------------
-- 15. Гранты на функции: только authenticated, только нужное.
-- ------------------------------------------------------------
DO $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT p.oid::regprocedure AS sig
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prokind = 'f'
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', r.sig);
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM anon', r.sig);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', r.sig);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', r.sig);
  END LOOP;
END $$;

-- Служебные функции не должны быть доступны из приложения.
REVOKE EXECUTE ON FUNCTION public.process_order_deadlines() FROM authenticated;
REVOKE EXECUTE ON FUNCTION public.auto_decline_stale_responses() FROM authenticated;
REVOKE EXECUTE ON FUNCTION public.cleanup_expired_sms_codes() FROM authenticated;
REVOKE EXECUTE ON FUNCTION public.hide_entrance_before_started() FROM authenticated;
REVOKE EXECUTE ON FUNCTION public.accept_order(uuid) FROM authenticated;

-- ------------------------------------------------------------
-- 16. Журнал отправок SMS — для rate-limit в edge-функции.
-- ------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.sms_send_log (
  id         bigserial PRIMARY KEY,
  phone      text NOT NULL,
  ip         text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_sms_send_log_phone
  ON public.sms_send_log(phone, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_sms_send_log_ip
  ON public.sms_send_log(ip, created_at DESC);

ALTER TABLE public.sms_send_log ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.sms_send_log FROM anon, authenticated;
GRANT ALL ON public.sms_send_log TO service_role;
GRANT ALL ON SEQUENCE public.sms_send_log_id_seq TO service_role;

-- ------------------------------------------------------------
-- 17. Сообщаем PostgREST, что схема изменилась.
-- ------------------------------------------------------------
NOTIFY pgrst, 'reload schema';
