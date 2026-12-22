-- ==============================================================================
-- WebRunzo Database Security Migration: Fix Client Customer Linking RPC with RLS
-- Migration File: 20260924_fix_client_customer_linking_rls.sql
-- Description:
--   1. Resolve the conflict between public.link_authenticated_client_customer()
--      and the hardened protect_customer_fields() / protect_profile_fields()
--      triggers using a narrow transaction-local flag paired with independent
--      ownership, role, and tier checks inside both triggers.
--   2. Harden link_authenticated_client_customer() to:
--      - Require an authenticated user with a verified email (email_confirmed_at).
--      - Lock matching customer and profile rows FOR UPDATE to prevent races.
--      - Reject admin accounts, ambiguous matches, and any existing ownership
--        conflict on either public.customers.user_id or public.profiles.customer_id.
--      - Perform conditional transactional updates (never overwriting existing
--        ownership) and always reset the transaction-local flag, including on error.
--   3. Preserve all existing column protections, custom_content allowlists,
--      admin access, and service_role access without weakening RLS.
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. UPDATE protect_profile_fields() WITH NARROW SELF-LINK GUARD
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.protect_profile_fields()
RETURNS TRIGGER AS $$
DECLARE
  v_allow_profile_link BOOLEAN := FALSE;
BEGIN
  IF COALESCE(auth.role(), '') <> 'service_role' AND NOT public.is_admin() THEN
    v_allow_profile_link :=
      COALESCE(current_setting('webrunzo.allow_client_customer_link', true), '') = 'on'
      AND OLD.id = auth.uid()
      AND OLD.role = 'client'
      AND NEW.role = 'client'
      AND (OLD.customer_id IS NULL OR OLD.customer_id = NEW.customer_id)
      AND NEW.customer_id IS NOT NULL
      AND EXISTS (
        SELECT 1
          FROM public.customers c
         WHERE c.id = NEW.customer_id
           AND c.user_id = auth.uid()
           AND COALESCE(c.client_tier, 'normal') = NEW.client_tier
      );

    IF NEW.id IS DISTINCT FROM OLD.id THEN
      RAISE EXCEPTION 'Account identifier is immutable.';
    END IF;
    IF NEW.email IS DISTINCT FROM OLD.email THEN
      RAISE EXCEPTION 'Unauthorized modification: non-admin users cannot alter their profile email.';
    END IF;
    IF NEW.role IS DISTINCT FROM OLD.role THEN
      RAISE EXCEPTION 'Privilege escalation rejected: non-admin users cannot alter their account role.';
    END IF;
    IF NEW.customer_id IS DISTINCT FROM OLD.customer_id AND NOT v_allow_profile_link THEN
      RAISE EXCEPTION 'Unauthorized modification: non-admin users cannot alter their linked customer identifier.';
    END IF;
    IF NEW.client_tier IS DISTINCT FROM OLD.client_tier AND NOT v_allow_profile_link THEN
      RAISE EXCEPTION 'Unauthorized modification: non-admin users cannot alter their client tier.';
    END IF;
  END IF;

  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS trg_protect_profile_fields ON public.profiles;
CREATE TRIGGER trg_protect_profile_fields
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.protect_profile_fields();

-- ------------------------------------------------------------------------------
-- 2. UPDATE protect_customer_fields() WITH NARROW SELF-LINK GUARD
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.protect_customer_fields()
RETURNS TRIGGER AS $$
DECLARE
  v_allowed_cc_keys TEXT[] := ARRAY[
    'businessName',
    'tagline',
    'headline',
    'heroHeadline',
    'heroSubhead',
    'primaryColor',
    'secondaryColor',
    'logoText',
    'logoUrl',
    'contactEmail',
    'contactPhone',
    'address',
    'aboutText',
    'servicesList',
    'socialLinks',
    'onboarding'
  ];
  v_old_cc JSONB;
  v_new_cc JSONB;
  v_disallowed_keys TEXT[];
  v_allow_customer_link BOOLEAN := FALSE;
BEGIN
  IF COALESCE(auth.role(), '') <> 'service_role' AND NOT public.is_admin() THEN
    v_allow_customer_link :=
      COALESCE(current_setting('webrunzo.allow_client_customer_link', true), '') = 'on'
      AND (OLD.user_id IS NULL OR OLD.user_id = auth.uid())
      AND NEW.user_id = auth.uid();

    -- Existing identity, billing, tier, plan, and status protections
    IF NEW.id IS DISTINCT FROM OLD.id THEN
      RAISE EXCEPTION 'Customer ID is immutable.';
    END IF;
    IF NEW.user_id IS DISTINCT FROM OLD.user_id AND NOT v_allow_customer_link THEN
      RAISE EXCEPTION 'User link is immutable by client.';
    END IF;
    IF NEW.payment_status IS DISTINCT FROM OLD.payment_status THEN
      RAISE EXCEPTION 'Payment status cannot be modified by client.';
    END IF;
    IF NEW.account_status IS DISTINCT FROM OLD.account_status THEN
      RAISE EXCEPTION 'Account status cannot be modified by client.';
    END IF;
    IF NEW.plan_id IS DISTINCT FROM OLD.plan_id THEN
      RAISE EXCEPTION 'Plan selection cannot be modified directly by client.';
    END IF;
    IF NEW.plan_start_date IS DISTINCT FROM OLD.plan_start_date THEN
      RAISE EXCEPTION 'Plan start date cannot be modified by client.';
    END IF;
    IF NEW.plan_expiry_date IS DISTINCT FROM OLD.plan_expiry_date THEN
      RAISE EXCEPTION 'Plan expiry date cannot be modified by client.';
    END IF;
    IF NEW.client_tier IS DISTINCT FROM OLD.client_tier THEN
      RAISE EXCEPTION 'Client tier cannot be modified by client.';
    END IF;
    IF NEW.subscription_state IS DISTINCT FROM OLD.subscription_state THEN
      RAISE EXCEPTION 'Subscription state cannot be modified by client.';
    END IF;
    IF NEW.website_status IS DISTINCT FROM OLD.website_status THEN
      RAISE EXCEPTION 'Website status cannot be modified directly by client.';
    END IF;
    IF NEW.website_url IS DISTINCT FROM OLD.website_url THEN
      RAISE EXCEPTION 'Primary website URL cannot be modified by client.';
    END IF;

    -- Additional sensitive fields hardened from audit
    IF NEW.email IS DISTINCT FROM OLD.email THEN
      RAISE EXCEPTION 'Customer email cannot be modified directly by client.';
    END IF;
    IF NEW.sla_level IS DISTINCT FROM OLD.sla_level THEN
      RAISE EXCEPTION 'SLA level cannot be modified by client.';
    END IF;
    IF NEW.auto_renew IS DISTINCT FROM OLD.auto_renew THEN
      RAISE EXCEPTION 'Auto-renew setting cannot be modified directly by client.';
    END IF;
    IF NEW.grace_period_end_date IS DISTINCT FROM OLD.grace_period_end_date THEN
      RAISE EXCEPTION 'Grace period end date cannot be modified by client.';
    END IF;
    IF NEW.seo_score IS DISTINCT FROM OLD.seo_score THEN
      RAISE EXCEPTION 'SEO score cannot be modified by client.';
    END IF;
    IF NEW.speed_score IS DISTINCT FROM OLD.speed_score THEN
      RAISE EXCEPTION 'Speed score cannot be modified by client.';
    END IF;
    IF NEW.uptime_percent IS DISTINCT FROM OLD.uptime_percent THEN
      RAISE EXCEPTION 'Uptime percentage cannot be modified by client.';
    END IF;
    IF NEW.notes IS DISTINCT FROM OLD.notes THEN
      RAISE EXCEPTION 'Customer notes cannot be modified by client.';
    END IF;
    IF NEW.internal_notes IS DISTINCT FROM OLD.internal_notes THEN
      RAISE EXCEPTION 'Internal notes cannot be modified by client.';
    END IF;
    IF NEW.header_scripts IS DISTINCT FROM OLD.header_scripts THEN
      RAISE EXCEPTION 'Header scripts cannot be modified directly by client.';
    END IF;
    IF NEW.footer_scripts IS DISTINCT FROM OLD.footer_scripts THEN
      RAISE EXCEPTION 'Footer scripts cannot be modified directly by client.';
    END IF;
    IF NEW.deployment IS DISTINCT FROM OLD.deployment THEN
      RAISE EXCEPTION 'Deployment metadata cannot be modified directly by client.';
    END IF;
    IF NEW.dns_status IS DISTINCT FROM OLD.dns_status THEN
      RAISE EXCEPTION 'DNS status cannot be modified directly by client.';
    END IF;
    IF NEW.ssl_status IS DISTINCT FROM OLD.ssl_status THEN
      RAISE EXCEPTION 'SSL status cannot be modified directly by client.';
    END IF;
    IF NEW.maintenance_notice IS DISTINCT FROM OLD.maintenance_notice THEN
      RAISE EXCEPTION 'Maintenance notice cannot be modified by client.';
    END IF;
    IF NEW.activity_history IS DISTINCT FROM OLD.activity_history THEN
      RAISE EXCEPTION 'Activity history cannot be modified directly by client.';
    END IF;
    IF NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'Creation timestamp is immutable.';
    END IF;

    -- Restrict custom_content JSONB updates to legitimate client-editable keys
    IF NEW.custom_content IS DISTINCT FROM OLD.custom_content THEN
      v_old_cc := CASE
        WHEN OLD.custom_content IS NOT NULL AND jsonb_typeof(OLD.custom_content) = 'object'
          THEN OLD.custom_content
        ELSE '{}'::jsonb
      END;
      v_new_cc := COALESCE(NEW.custom_content, '{}'::jsonb);

      IF jsonb_typeof(v_new_cc) IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'Invalid custom_content format: must be a JSON object.';
      END IF;

      IF (v_new_cc ? 'authStatus')
         AND (v_new_cc -> 'authStatus') IS DISTINCT FROM (v_old_cc -> 'authStatus') THEN
        RAISE EXCEPTION 'Unauthorized custom_content modification: authStatus cannot be modified by client.';
      END IF;

      SELECT array_agg(k)
      INTO v_disallowed_keys
      FROM (
        SELECT k
        FROM (
          SELECT jsonb_object_keys(v_new_cc) AS k
          UNION
          SELECT jsonb_object_keys(v_old_cc) AS k
        ) all_keys
        WHERE k <> 'authStatus'
          AND k <> ALL (v_allowed_cc_keys)
          AND (v_new_cc -> k) IS DISTINCT FROM (v_old_cc -> k)
      ) changed_disallowed;

      IF v_disallowed_keys IS NOT NULL AND array_length(v_disallowed_keys, 1) > 0 THEN
        RAISE EXCEPTION 'Unauthorized custom_content modification: disallowed keys (%) cannot be modified by client.',
          array_to_string(v_disallowed_keys, ', ');
      END IF;

      IF (v_old_cc ? 'authStatus') AND NOT (v_new_cc ? 'authStatus') THEN
        NEW.custom_content := v_new_cc || jsonb_build_object('authStatus', v_old_cc -> 'authStatus');
      END IF;
    END IF;
  END IF;

  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS trg_protect_customer_fields ON public.customers;
CREATE TRIGGER trg_protect_customer_fields
  BEFORE UPDATE ON public.customers
  FOR EACH ROW EXECUTE FUNCTION public.protect_customer_fields();

-- ------------------------------------------------------------------------------
-- 3. HARDEN & FIX link_authenticated_client_customer()
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.link_authenticated_client_customer()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid uuid;
  v_auth_user record;
  v_user_email text;
  v_existing_profile record;
  v_total_matching integer;
  v_claimable_count integer;
  v_target_customer record;
  v_client_tier text;
BEGIN
  -- 1. Require authenticated session
  v_uid := auth.uid();
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'UNAUTHENTICATED',
      'message', 'Authentication required to link a client customer record.'
    );
  END IF;

  -- 2. Resolve authoritative email and confirmation status from auth.users
  SELECT id, email, email_confirmed_at
    INTO v_auth_user
    FROM auth.users
   WHERE id = v_uid;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'UNAUTHENTICATED',
      'message', 'Authenticated user record could not be found.'
    );
  END IF;

  IF v_auth_user.email_confirmed_at IS NULL THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'EMAIL_NOT_VERIFIED',
      'message', 'Please verify your email address before linking your client account.'
    );
  END IF;

  v_user_email := LOWER(TRIM(COALESCE(v_auth_user.email, '')));
  IF v_user_email = '' THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'NO_EMAIL',
      'message', 'No valid email address found for the authenticated account.'
    );
  END IF;

  -- 3. Lock existing profile row (if present) and block admin accounts
  SELECT id, role, customer_id
    INTO v_existing_profile
    FROM public.profiles
   WHERE id = v_uid
   FOR UPDATE;

  IF FOUND AND v_existing_profile.role IS DISTINCT FROM 'client' THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'ROLE_NOT_ELIGIBLE',
      'message', 'Only client accounts can be linked to a customer record.'
    );
  END IF;

  -- 4. Lock all matching customer rows first to prevent concurrent ownership races
  --    (PostgreSQL disallows FOR UPDATE directly with aggregate functions).
  PERFORM 1
    FROM public.customers
   WHERE LOWER(TRIM(email)) = v_user_email
   FOR UPDATE;

  SELECT COUNT(*)
    INTO v_total_matching
    FROM public.customers
   WHERE LOWER(TRIM(email)) = v_user_email;

  SELECT COUNT(*)
    INTO v_claimable_count
    FROM public.customers
   WHERE LOWER(TRIM(email)) = v_user_email
     AND (user_id IS NULL OR user_id = v_uid);

  IF v_total_matching = 0 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'CUSTOMER_NOT_FOUND',
      'message', 'No matching customer record found for this email address.'
    );
  END IF;

  IF v_total_matching > 1 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'OWNERSHIP_CONFLICT',
      'message', 'This customer account is already linked to another login.'
    );
  END IF;

  IF v_claimable_count > 1 THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'AMBIGUOUS_CUSTOMER',
      'message', 'Multiple customer records match this email address. Please contact support for account reconciliation.'
    );
  END IF;

  SELECT id, user_id, client_tier, business_name, name
    INTO v_target_customer
    FROM public.customers
   WHERE LOWER(TRIM(email)) = v_user_email
     AND (user_id IS NULL OR user_id = v_uid)
   LIMIT 1;

  -- 5. Never overwrite an existing different customer linkage on caller profile
  IF v_existing_profile.id IS NOT NULL
     AND v_existing_profile.customer_id IS NOT NULL
     AND v_existing_profile.customer_id IS DISTINCT FROM v_target_customer.id THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'OWNERSHIP_CONFLICT',
      'message', 'This login is already linked to a different customer record.'
    );
  END IF;

  -- 6. Never link a customer record already referenced by another user profile
  IF EXISTS (
    SELECT 1
      FROM public.profiles
     WHERE customer_id = v_target_customer.id
       AND id <> v_uid
  ) THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'OWNERSHIP_CONFLICT',
      'message', 'This customer record is already linked to another user profile.'
    );
  END IF;

  v_client_tier := COALESCE(v_target_customer.client_tier, 'normal');

  -- 7. Transactionally link customer and profile under narrow flag (always reset)
  PERFORM set_config('webrunzo.allow_client_customer_link', 'on', true);
  BEGIN
    UPDATE public.customers
       SET user_id = v_uid
     WHERE id = v_target_customer.id
       AND (user_id IS NULL OR user_id = v_uid);

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Customer ownership conflict prevented account linking.';
    END IF;

    UPDATE public.profiles
       SET customer_id = v_target_customer.id,
           client_tier = v_client_tier,
           business_name = COALESCE(v_target_customer.business_name, public.profiles.business_name),
           full_name = COALESCE(public.profiles.full_name, v_target_customer.name)
     WHERE id = v_uid
       AND role = 'client'
       AND (customer_id IS NULL OR customer_id = v_target_customer.id);

    IF NOT FOUND THEN
      IF EXISTS (SELECT 1 FROM public.profiles WHERE id = v_uid) THEN
        RAISE EXCEPTION 'Profile ownership conflict prevented account linking.';
      END IF;

      INSERT INTO public.profiles (id, email, full_name, role, client_tier, customer_id, business_name)
      VALUES (
        v_uid,
        v_user_email,
        COALESCE(v_target_customer.name, 'Client'),
        'client',
        v_client_tier,
        v_target_customer.id,
        v_target_customer.business_name
      )
      ON CONFLICT (id) DO NOTHING;

      IF NOT EXISTS (
        SELECT 1
          FROM public.profiles
         WHERE id = v_uid
           AND role = 'client'
           AND customer_id = v_target_customer.id
      ) THEN
        RAISE EXCEPTION 'Profile conflict prevented account linking.';
      END IF;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    PERFORM set_config('webrunzo.allow_client_customer_link', 'off', true);
    RAISE;
  END;
  PERFORM set_config('webrunzo.allow_client_customer_link', 'off', true);

  RETURN jsonb_build_object(
    'success', true,
    'code', 'LINKED',
    'customer_id', v_target_customer.id,
    'client_tier', v_client_tier,
    'business_name', v_target_customer.business_name
  );
END;
$$;

-- Grant execution permissions strictly to authenticated users
REVOKE EXECUTE ON FUNCTION public.link_authenticated_client_customer() FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.link_authenticated_client_customer() FROM anon;
GRANT EXECUTE ON FUNCTION public.link_authenticated_client_customer() TO authenticated;
