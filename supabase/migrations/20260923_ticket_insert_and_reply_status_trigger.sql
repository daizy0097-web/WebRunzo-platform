-- ==============================================================================
-- WebRunzo Database Security Migration: Ticket Insert Defaults & Reply Transition
-- Migration File: 20260923_ticket_insert_and_reply_status_trigger.sql
-- Description:
--   1. Preserve automatic 'Waiting for Customer' -> 'In Review' transition when
--      a legitimate client inserts a reply into public.ticket_replies, using a
--      SECURITY DEFINER trigger and a narrow trigger-depth + transaction-local
--      guard inside public.protect_ticket_fields().
--   2. Enforce customer ownership and server-controlled initial ticket fields
--      (client_tier, plan_id, plan_name, query_type, priority, status,
--      lead_tracking_status, admin_notes, created_at, updated_at) on INSERT into
--      public.support_tickets for non-admin clients.
--   3. Tighten the client INSERT RLS policy on public.support_tickets.
--   4. Preserve full admin and service_role operations without weakening RLS.
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. UPDATE protect_ticket_fields() WITH NARROW REPLY-TRIGGER TRANSITION GUARD
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.protect_ticket_fields()
RETURNS TRIGGER AS $$
DECLARE
  v_allow_reply_transition BOOLEAN := FALSE;
BEGIN
  IF COALESCE(auth.role(), '') <> 'service_role' AND NOT public.is_admin() THEN
    v_allow_reply_transition :=
      pg_trigger_depth() > 1
      AND COALESCE(current_setting('webrunzo.allow_client_reply_status_transition', true), '') = 'on'
      AND OLD.status = 'Waiting for Customer'
      AND NEW.status = 'In Review';

    IF NEW.id IS DISTINCT FROM OLD.id THEN
      RAISE EXCEPTION 'Ticket identifier is immutable.';
    END IF;
    IF NEW.customer_id IS DISTINCT FROM OLD.customer_id THEN
      RAISE EXCEPTION 'Unauthorized ticket modification: customer_id cannot be altered by client.';
    END IF;
    IF NEW.status IS DISTINCT FROM OLD.status AND NOT v_allow_reply_transition THEN
      RAISE EXCEPTION 'Unauthorized ticket modification: status cannot be altered directly by client.';
    END IF;
    IF NEW.priority IS DISTINCT FROM OLD.priority THEN
      RAISE EXCEPTION 'Unauthorized ticket modification: priority cannot be altered directly by client.';
    END IF;
    IF NEW.client_tier IS DISTINCT FROM OLD.client_tier THEN
      RAISE EXCEPTION 'Unauthorized ticket modification: client_tier cannot be altered directly by client.';
    END IF;
    IF NEW.plan_id IS DISTINCT FROM OLD.plan_id THEN
      RAISE EXCEPTION 'Unauthorized ticket modification: plan_id cannot be altered directly by client.';
    END IF;
    IF NEW.plan_name IS DISTINCT FROM OLD.plan_name THEN
      RAISE EXCEPTION 'Unauthorized ticket modification: plan_name cannot be altered directly by client.';
    END IF;
    IF NEW.query_type IS DISTINCT FROM OLD.query_type THEN
      RAISE EXCEPTION 'Unauthorized ticket modification: query_type cannot be altered directly by client.';
    END IF;
    IF NEW.admin_notes IS DISTINCT FROM OLD.admin_notes THEN
      RAISE EXCEPTION 'Unauthorized ticket modification: admin_notes cannot be altered by client.';
    END IF;
    IF NEW.lead_tracking_status IS DISTINCT FROM OLD.lead_tracking_status THEN
      RAISE EXCEPTION 'Unauthorized ticket modification: lead_tracking_status cannot be altered by client.';
    END IF;
    IF NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'Ticket creation timestamp is immutable.';
    END IF;
  END IF;

  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS trg_protect_ticket_fields ON public.support_tickets;
CREATE TRIGGER trg_protect_ticket_fields
  BEFORE UPDATE ON public.support_tickets
  FOR EACH ROW EXECUTE FUNCTION public.protect_ticket_fields();

-- ------------------------------------------------------------------------------
-- 2. AUTOMATIC 'Waiting for Customer' -> 'In Review' ON LEGITIMATE CLIENT REPLY
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.handle_client_ticket_reply()
RETURNS TRIGGER AS $$
DECLARE
  v_auth_customer_id TEXT;
BEGIN
  IF NEW.sender IS DISTINCT FROM 'Client' THEN
    RETURN NEW;
  END IF;

  -- Defense-in-depth: confirm caller owns the parent ticket when not admin/service_role
  IF COALESCE(auth.role(), '') <> 'service_role' AND NOT public.is_admin() THEN
    v_auth_customer_id := public.get_auth_customer_id();
    IF v_auth_customer_id IS NULL OR NOT EXISTS (
      SELECT 1
        FROM public.support_tickets t
       WHERE t.id = NEW.ticket_id
         AND t.customer_id = v_auth_customer_id
    ) THEN
      RAISE EXCEPTION 'Unauthorized ticket reply: caller does not own the target ticket.';
    END IF;
  END IF;

  -- Narrow transaction-local flag enables only Waiting for Customer -> In Review
  -- inside protect_ticket_fields() when pg_trigger_depth() > 1.
  PERFORM set_config('webrunzo.allow_client_reply_status_transition', 'on', true);
  BEGIN
    UPDATE public.support_tickets
       SET status = 'In Review',
           updated_at = NOW()
     WHERE id = NEW.ticket_id
       AND status = 'Waiting for Customer';
  EXCEPTION WHEN OTHERS THEN
    PERFORM set_config('webrunzo.allow_client_reply_status_transition', 'off', true);
    RAISE;
  END;
  PERFORM set_config('webrunzo.allow_client_reply_status_transition', 'off', true);

  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS trg_handle_client_ticket_reply ON public.ticket_replies;
CREATE TRIGGER trg_handle_client_ticket_reply
  AFTER INSERT ON public.ticket_replies
  FOR EACH ROW EXECUTE FUNCTION public.handle_client_ticket_reply();

-- ------------------------------------------------------------------------------
-- 3. ENFORCE OWNERSHIP & SERVER-CONTROLLED INITIAL TICKET FIELDS ON INSERT
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.enforce_ticket_insert_defaults()
RETURNS TRIGGER AS $$
DECLARE
  v_auth_customer_id TEXT;
  v_customer_tier TEXT;
  v_customer_plan_id TEXT;
  v_plan_name TEXT;
BEGIN
  IF COALESCE(auth.role(), '') <> 'service_role' AND NOT public.is_admin() THEN
    v_auth_customer_id := public.get_auth_customer_id();
    IF v_auth_customer_id IS NULL THEN
      RAISE EXCEPTION 'Unauthorized ticket creation: no customer account linked to caller.';
    END IF;

    IF NEW.customer_id IS DISTINCT FROM v_auth_customer_id THEN
      RAISE EXCEPTION 'Unauthorized ticket creation: customer_id must match the authenticated client account.';
    END IF;

    SELECT c.client_tier, c.plan_id
      INTO v_customer_tier, v_customer_plan_id
      FROM public.customers c
     WHERE c.id = v_auth_customer_id;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Unauthorized ticket creation: linked customer record not found.';
    END IF;

    IF v_customer_plan_id IS NOT NULL THEN
      SELECT p.name
        INTO v_plan_name
        FROM public.plans p
       WHERE p.id = v_customer_plan_id;
    END IF;

    v_customer_tier := COALESCE(v_customer_tier, 'normal');

    -- Server-controlled initial metadata (never trust client-supplied role/tier/plan/status/priority)
    NEW.customer_id := v_auth_customer_id;
    NEW.client_tier := v_customer_tier;
    NEW.plan_id := v_customer_plan_id;
    NEW.plan_name := v_plan_name;
    NEW.query_type := CASE
      WHEN v_customer_tier = 'premium' AND NEW.query_type = 'Premium Assistance'
        THEN 'Premium Assistance'
      ELSE 'Free Query'
    END;
    NEW.priority := CASE
      WHEN NEW.query_type = 'Premium Assistance'
        THEN 'VIP Urgent (2h SLA)'
      ELSE 'Normal'
    END;
    NEW.status := 'New';
    NEW.lead_tracking_status := 'Assistance Request';
    NEW.admin_notes := NULL;
    NEW.created_at := NOW();
    NEW.updated_at := NOW();
  END IF;

  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS trg_enforce_ticket_insert_defaults ON public.support_tickets;
CREATE TRIGGER trg_enforce_ticket_insert_defaults
  BEFORE INSERT ON public.support_tickets
  FOR EACH ROW EXECUTE FUNCTION public.enforce_ticket_insert_defaults();

-- ------------------------------------------------------------------------------
-- 4. TIGHTEN CLIENT INSERT RLS POLICY ON public.support_tickets
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "Clients can create own tickets" ON public.support_tickets;
CREATE POLICY "Clients can create own tickets"
  ON public.support_tickets FOR INSERT
  TO authenticated
  WITH CHECK (
    public.get_auth_customer_id() IS NOT NULL
    AND customer_id = public.get_auth_customer_id()
    AND status = 'New'
    AND admin_notes IS NULL
  );
