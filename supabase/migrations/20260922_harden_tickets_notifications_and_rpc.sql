-- ==============================================================================
-- WebRunzo Database Security Migration: Harden Tickets, Notifications & RPC
-- Migration File: 20260922_harden_tickets_notifications_and_rpc.sql
-- Description:
--   1. Harden public.protect_ticket_fields() to prevent non-admin clients from
--      modifying status, priority, client_tier, plan_id, plan_name, query_type,
--      admin_notes, lead_tracking_status, customer_id, id, or created_at.
--   2. Add public.protect_notification_fields() BEFORE UPDATE trigger on
--      public.client_notifications so non-admin clients can only update the
--      read-status column (read).
--   3. Revoke PUBLIC, anon, and authenticated EXECUTE access on
--      public.check_account_exists(text) to eliminate account enumeration while
--      preserving service_role access. Verified zero runtime callers remain in
--      src/ or server.ts.
--   4. Preserve full admin and service_role operations.
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. HARDEN SUPPORT TICKETS FIELD PROTECTION
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.protect_ticket_fields()
RETURNS TRIGGER AS $$
BEGIN
  IF COALESCE(auth.role(), '') <> 'service_role' AND NOT public.is_admin() THEN
    IF NEW.id IS DISTINCT FROM OLD.id THEN
      RAISE EXCEPTION 'Ticket identifier is immutable.';
    END IF;
    IF NEW.customer_id IS DISTINCT FROM OLD.customer_id THEN
      RAISE EXCEPTION 'Unauthorized ticket modification: customer_id cannot be altered by client.';
    END IF;
    IF NEW.status IS DISTINCT FROM OLD.status THEN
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
-- 2. RESTRICT CLIENT NOTIFICATIONS UPDATES TO READ STATUS ONLY
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.protect_notification_fields()
RETURNS TRIGGER AS $$
BEGIN
  IF COALESCE(auth.role(), '') <> 'service_role' AND NOT public.is_admin() THEN
    IF NEW.id IS DISTINCT FROM OLD.id THEN
      RAISE EXCEPTION 'Notification identifier is immutable.';
    END IF;
    IF NEW.customer_id IS DISTINCT FROM OLD.customer_id THEN
      RAISE EXCEPTION 'Unauthorized notification modification: customer_id cannot be altered by client.';
    END IF;
    IF NEW.title IS DISTINCT FROM OLD.title THEN
      RAISE EXCEPTION 'Unauthorized notification modification: title cannot be altered by client.';
    END IF;
    IF NEW.message IS DISTINCT FROM OLD.message THEN
      RAISE EXCEPTION 'Unauthorized notification modification: message cannot be altered by client.';
    END IF;
    IF NEW.date IS DISTINCT FROM OLD.date THEN
      RAISE EXCEPTION 'Unauthorized notification modification: date cannot be altered by client.';
    END IF;
    IF NEW.type IS DISTINCT FROM OLD.type THEN
      RAISE EXCEPTION 'Unauthorized notification modification: type cannot be altered by client.';
    END IF;
  END IF;

  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS trg_protect_notification_fields ON public.client_notifications;
CREATE TRIGGER trg_protect_notification_fields
  BEFORE UPDATE ON public.client_notifications
  FOR EACH ROW EXECUTE FUNCTION public.protect_notification_fields();

-- ------------------------------------------------------------------------------
-- 3. REVOKE PUBLIC ACCOUNT-ENUMERATION RPC ACCESS
-- ------------------------------------------------------------------------------
-- Dependency check: no remaining callers of check_account_exists in src/ or server.ts.
-- Explicitly revoke from PUBLIC (default PostgreSQL grant), anon, and authenticated.
DO $$
BEGIN
  IF to_regprocedure('public.check_account_exists(text)') IS NOT NULL THEN
    REVOKE EXECUTE ON FUNCTION public.check_account_exists(text) FROM PUBLIC, anon, authenticated;
    GRANT EXECUTE ON FUNCTION public.check_account_exists(text) TO service_role;
  END IF;
END;
$$;
