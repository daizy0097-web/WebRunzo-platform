-- ==============================================================================
-- WebRunzo Database Security Migration: Harden Customer & Profile Field Protection
-- Migration File: 20260921_harden_customer_and_profile_field_protection.sql
-- Description:
--   1. Harden public.protect_profile_fields() to prevent non-admins from
--      modifying profiles.email in addition to role, customer_id, client_tier,
--      and id. Preserve admin and service_role operations.
--   2. Harden public.protect_customer_fields() to protect sensitive customer
--      columns identified in the security audit (email, sla_level, auto_renew,
--      grace_period_end_date, seo_score, speed_score, uptime_percent, notes,
--      internal_notes, header_scripts, footer_scripts, deployment, dns_status,
--      ssl_status, maintenance_notice, activity_history, created_at).
--   3. Restrict non-admin public.customers.custom_content updates to legitimate
--      client-editable keys verified against current frontend usage, while
--      preventing modification or deletion of custom_content.authStatus.
--   4. Preserve full admin and service_role (backend server) update capability.
-- ==============================================================================

-- ------------------------------------------------------------------------------
-- 1. HARDEN PROFILES FIELD PROTECTION (blocks profiles.email tampering)
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.protect_profile_fields()
RETURNS TRIGGER AS $$
BEGIN
  IF COALESCE(auth.role(), '') <> 'service_role' AND NOT public.is_admin() THEN
    IF NEW.id IS DISTINCT FROM OLD.id THEN
      RAISE EXCEPTION 'Account identifier is immutable.';
    END IF;
    IF NEW.email IS DISTINCT FROM OLD.email THEN
      RAISE EXCEPTION 'Unauthorized modification: non-admin users cannot alter their profile email.';
    END IF;
    IF NEW.role IS DISTINCT FROM OLD.role THEN
      RAISE EXCEPTION 'Privilege escalation rejected: non-admin users cannot alter their account role.';
    END IF;
    IF NEW.customer_id IS DISTINCT FROM OLD.customer_id THEN
      RAISE EXCEPTION 'Unauthorized modification: non-admin users cannot alter their linked customer identifier.';
    END IF;
    IF NEW.client_tier IS DISTINCT FROM OLD.client_tier THEN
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
-- 2. HARDEN CUSTOMERS FIELD & custom_content KEY PROTECTION
-- ------------------------------------------------------------------------------
-- Client-editable columns retained:
--   name, business_name, phone, template_id, custom_domain, custom_content
-- Client-editable custom_content keys (verified against ClientWebsiteContent,
-- ClientWebsite.tsx, ClientProfile.tsx, ClientOnboardingForm.tsx, and onboarding API):
--   businessName, tagline, headline, heroHeadline, heroSubhead, primaryColor,
--   secondaryColor, logoText, logoUrl, contactEmail, contactPhone, address,
--   aboutText, servicesList, socialLinks, onboarding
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
BEGIN
  IF COALESCE(auth.role(), '') <> 'service_role' AND NOT public.is_admin() THEN
    -- Existing identity, billing, tier, plan, and status protections
    IF NEW.id IS DISTINCT FROM OLD.id THEN
      RAISE EXCEPTION 'Customer ID is immutable.';
    END IF;
    IF NEW.user_id IS DISTINCT FROM OLD.user_id THEN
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

      -- Block explicit client modification of authStatus; preserve existing authStatus
      -- if a client editor submits a partial custom_content object without that key.
      IF (v_new_cc ? 'authStatus')
         AND (v_new_cc -> 'authStatus') IS DISTINCT FROM (v_old_cc -> 'authStatus') THEN
        RAISE EXCEPTION 'Unauthorized custom_content modification: authStatus cannot be modified by client.';
      END IF;

      -- Reject any addition, change, or deletion of non-editable keys (other than omitted authStatus)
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
