import React, { useState, useEffect } from 'react';
import { useApp } from '../../context/AppContext';
import {
  User,
  Building2,
  Mail,
  Phone,
  MapPin,
  Lock,
  Save,
  ShieldCheck,
  Bell,
  Check,
  AlertCircle,
  CheckCircle2,
  Loader2,
} from 'lucide-react';
import { supabase, isSupabaseConfigured } from '../../lib/supabase';

export const ClientProfile: React.FC = () => {
  const { currentClientCustomer, isLoadingData, updateCustomer, showToast } = useApp();
  const customer = currentClientCustomer;

  const [businessName, setBusinessName] = useState(customer?.businessName || '');
  const [name, setName] = useState(customer?.name || '');
  const [phone, setPhone] = useState(customer?.phone || '');
  const [address, setAddress] = useState(customer?.customContent?.address || '100 Innovation Blvd, Suite 400');

  const [currentPass, setCurrentPass] = useState('');
  const [newPass, setNewPass] = useState('');
  const [confirmPass, setConfirmPass] = useState('');
  const [isUpdatingPassword, setIsUpdatingPassword] = useState(false);
  const [isSavingProfile, setIsSavingProfile] = useState(false);
  const [passwordError, setPasswordError] = useState<string | null>(null);
  const [passwordSuccess, setPasswordSuccess] = useState<string | null>(null);

  useEffect(() => {
    if (!customer) return;
    setBusinessName(customer.businessName || '');
    setName(customer.name || '');
    setPhone(customer.phone || '');
    setAddress(customer.customContent?.address || '100 Innovation Blvd, Suite 400');
  }, [customer?.id, customer?.businessName, customer?.name, customer?.phone, customer?.customContent?.address]);

  if (isLoadingData && !customer) {
    return (
      <div className="bg-slate-950/80 p-10 rounded-3xl border border-slate-800 flex flex-col items-center justify-center text-slate-300">
        <div className="w-8 h-8 rounded-full border-2 border-indigo-500 border-t-transparent animate-spin mb-3" />
        <p className="text-sm font-semibold text-white">Loading your business profile…</p>
      </div>
    );
  }

  if (!customer) {
    return (
      <div className="bg-slate-950/80 p-10 rounded-3xl border border-slate-800 text-center space-y-2">
        <h2 className="text-base font-bold text-white">Profile unavailable</h2>
        <p className="text-xs text-slate-400">
          We couldn&apos;t load your linked customer account. Please refresh the page or contact support.
        </p>
      </div>
    );
  }

  const handleSaveProfile = async (e: React.FormEvent) => {
    e.preventDefault();
    setIsSavingProfile(true);
    try {
      const { authStatus: _protectedAuthStatus, ...existingContent } = customer.customContent || {};
      const result = await updateCustomer(customer.id, {
        businessName,
        name,
        phone,
        customContent: {
          ...existingContent,
          address,
        } as typeof customer.customContent,
      });
      if (!result.success) {
        return;
      }
      showToast('Client profile updated successfully!', 'success');
    } finally {
      setIsSavingProfile(false);
    }
  };

  const handleChangePassword = async (e: React.FormEvent) => {
    e.preventDefault();
    setPasswordError(null);
    setPasswordSuccess(null);

    if (!isSupabaseConfigured) {
      setPasswordError('Authentication service is not configured. Please try again later.');
      return;
    }

    if (!currentPass) {
      setPasswordError('Please enter your current password.');
      return;
    }

    if (!newPass || !confirmPass) {
      setPasswordError('Please enter and confirm your new password.');
      return;
    }

    if (newPass.length < 8) {
      setPasswordError('Your new password must be at least 8 characters long.');
      return;
    }

    if (newPass !== confirmPass) {
      setPasswordError('New password and confirmation do not match.');
      return;
    }

    if (newPass === currentPass) {
      setPasswordError('Your new password must be different from your current password.');
      return;
    }

    setIsUpdatingPassword(true);

    try {
      const { data: userData, error: userErr } = await supabase.auth.getUser();
      const authenticatedUser = userData?.user;
      if (userErr || !authenticatedUser?.email) {
        setPasswordError('Your active session could not be verified. Please sign in again.');
        return;
      }

      // Verify current password against the authenticated Supabase account before updating
      const { data: reauthData, error: reauthErr } = await supabase.auth.signInWithPassword({
        email: authenticatedUser.email,
        password: currentPass,
      });

      if (reauthErr) {
        const msg = (reauthErr.message || '').toLowerCase();
        if (reauthErr.status === 400 || msg.includes('invalid login credentials') || msg.includes('invalid email or password')) {
          setPasswordError('Your current password is incorrect.');
        } else if (msg.includes('rate limit') || msg.includes('too many requests')) {
          setPasswordError('Too many attempts. Please wait a moment and try again.');
        } else {
          setPasswordError(reauthErr.message || 'Unable to verify your current password. Please try again.');
        }
        return;
      }

      if (!reauthData?.user || reauthData.user.id !== authenticatedUser.id) {
        setPasswordError('Account verification failed. Please sign in again and retry.');
        return;
      }

      const { data: updateData, error: updateErr } = await supabase.auth.updateUser({
        password: newPass,
      });

      if (updateErr) {
        const msg = (updateErr.message || '').toLowerCase();
        if (msg.includes('reauth') || msg.includes('nonce') || msg.includes('re-auth')) {
          setPasswordError(
            'Additional reauthentication is required before changing your password. Please sign out and sign in again, or use the password reset link.'
          );
        } else if (msg.includes('same') || msg.includes('different from the old')) {
          setPasswordError('Your new password must be different from your current password.');
        } else {
          setPasswordError(updateErr.message || 'Failed to update password. Please try again.');
        }
        return;
      }

      if (!updateData?.user) {
        setPasswordError('Password update could not be confirmed. Please try again.');
        return;
      }

      setCurrentPass('');
      setNewPass('');
      setConfirmPass('');
      setPasswordSuccess('Your password has been updated successfully.');
      showToast('Your password has been updated successfully.', 'success');
    } catch {
      setPasswordError('An unexpected error occurred while updating your password. Please try again.');
    } finally {
      setIsUpdatingPassword(false);
    }
  };

  return (
    <div className="space-y-8 animate-in fade-in duration-200">
      
      {/* Header */}
      <div className="bg-slate-950/80 p-6 rounded-3xl border border-slate-800 backdrop-blur">
        <h1 className="text-xl sm:text-2xl font-extrabold text-white tracking-tight">
          Business Profile & Account Security
        </h1>
        <p className="text-xs text-slate-400 mt-1">
          Manage your organizational contact details, administrator logins, and notification channels.
        </p>
      </div>

      <div className="grid grid-cols-1 lg:grid-cols-12 gap-8">
        
        {/* Left: General Business Profile */}
        <div className="lg:col-span-7 space-y-6">
          <div className="bg-slate-950/90 p-6 rounded-3xl border border-slate-800 space-y-4">
            <h3 className="font-bold text-sm text-white flex items-center gap-2 border-b border-slate-800 pb-3">
              <Building2 className="w-4 h-4 text-indigo-400" />
              <span>Company Information</span>
            </h3>

            <form onSubmit={handleSaveProfile} className="space-y-4 text-xs">
              <div>
                <label className="block text-slate-300 font-semibold mb-1">Company / Organization Name</label>
                <input
                  type="text"
                  value={businessName}
                  onChange={(e) => setBusinessName(e.target.value)}
                  className="w-full p-2.5 rounded-xl border border-slate-800 bg-slate-900 text-white focus:outline-none focus:border-indigo-500"
                />
              </div>

              <div>
                <label className="block text-slate-300 font-semibold mb-1">Account Holder / Owner Full Name</label>
                <input
                  type="text"
                  value={name}
                  onChange={(e) => setName(e.target.value)}
                  className="w-full p-2.5 rounded-xl border border-slate-800 bg-slate-900 text-white focus:outline-none focus:border-indigo-500"
                />
              </div>

              <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                <div>
                  <label className="block text-slate-300 font-semibold mb-1">Registered Account Email</label>
                  <input
                    type="email"
                    value={customer.email}
                    readOnly
                    disabled
                    className="w-full p-2.5 rounded-xl border border-slate-800 bg-slate-900/60 text-slate-400 cursor-not-allowed focus:outline-none"
                  />
                  <p className="text-[10px] text-slate-500 mt-1">
                    Contact support to change your registered account email.
                  </p>
                </div>

                <div>
                  <label className="block text-slate-300 font-semibold mb-1">Mobile Phone / WhatsApp Number</label>
                  <input
                    type="text"
                    value={phone}
                    onChange={(e) => setPhone(e.target.value)}
                    className="w-full p-2.5 rounded-xl border border-slate-800 bg-slate-900 text-white focus:outline-none focus:border-indigo-500"
                  />
                </div>
              </div>

              <div>
                <label className="block text-slate-300 font-semibold mb-1">Official Physical Address</label>
                <input
                  type="text"
                  value={address}
                  onChange={(e) => setAddress(e.target.value)}
                  className="w-full p-2.5 rounded-xl border border-slate-800 bg-slate-900 text-white focus:outline-none focus:border-indigo-500"
                />
              </div>

              <div className="pt-2">
                <button
                  type="submit"
                  disabled={isSavingProfile}
                  className="bg-indigo-600 hover:bg-indigo-500 disabled:opacity-60 disabled:cursor-not-allowed text-white font-bold text-xs px-5 py-2.5 rounded-xl shadow transition flex items-center gap-2"
                >
                  {isSavingProfile ? <Loader2 className="w-4 h-4 animate-spin" /> : <Save className="w-4 h-4" />}
                  <span>{isSavingProfile ? 'Saving...' : 'Update Profile Information'}</span>
                </button>
              </div>
            </form>
          </div>
        </div>

        {/* Right: Security & Password */}
        <div className="lg:col-span-5 space-y-6">
          <div className="bg-slate-950/90 p-6 rounded-3xl border border-slate-800 space-y-4">
            <h3 className="font-bold text-sm text-white flex items-center gap-2 border-b border-slate-800 pb-3">
              <Lock className="w-4 h-4 text-emerald-400" />
              <span>Change Security Password</span>
            </h3>

            <form onSubmit={handleChangePassword} className="space-y-4 text-xs" noValidate>
              {passwordError && (
                <div className="p-3 rounded-xl border border-rose-500/30 bg-rose-500/10 text-rose-300 flex items-start gap-2">
                  <AlertCircle className="w-4 h-4 shrink-0 mt-0.5" />
                  <span>{passwordError}</span>
                </div>
              )}

              {passwordSuccess && (
                <div className="p-3 rounded-xl border border-emerald-500/30 bg-emerald-500/10 text-emerald-300 flex items-start gap-2">
                  <CheckCircle2 className="w-4 h-4 shrink-0 mt-0.5" />
                  <span>{passwordSuccess}</span>
                </div>
              )}

              <div>
                <label className="block text-slate-300 font-semibold mb-1">Current Password</label>
                <input
                  type="password"
                  autoComplete="current-password"
                  value={currentPass}
                  onChange={(e) => {
                    setCurrentPass(e.target.value);
                    if (passwordError) setPasswordError(null);
                    if (passwordSuccess) setPasswordSuccess(null);
                  }}
                  disabled={isUpdatingPassword}
                  placeholder="••••••••••••"
                  className="w-full p-2.5 rounded-xl border border-slate-800 bg-slate-900 text-white focus:outline-none focus:border-emerald-500 disabled:opacity-60"
                />
              </div>

              <div>
                <label className="block text-slate-300 font-semibold mb-1">New Password</label>
                <input
                  type="password"
                  autoComplete="new-password"
                  value={newPass}
                  onChange={(e) => {
                    setNewPass(e.target.value);
                    if (passwordError) setPasswordError(null);
                    if (passwordSuccess) setPasswordSuccess(null);
                  }}
                  disabled={isUpdatingPassword}
                  placeholder="Enter min 8 characters"
                  className="w-full p-2.5 rounded-xl border border-slate-800 bg-slate-900 text-white focus:outline-none focus:border-emerald-500 disabled:opacity-60"
                />
              </div>

              <div>
                <label className="block text-slate-300 font-semibold mb-1">Confirm New Password</label>
                <input
                  type="password"
                  autoComplete="new-password"
                  value={confirmPass}
                  onChange={(e) => {
                    setConfirmPass(e.target.value);
                    if (passwordError) setPasswordError(null);
                    if (passwordSuccess) setPasswordSuccess(null);
                  }}
                  disabled={isUpdatingPassword}
                  placeholder="Re-enter your new password"
                  className="w-full p-2.5 rounded-xl border border-slate-800 bg-slate-900 text-white focus:outline-none focus:border-emerald-500 disabled:opacity-60"
                />
              </div>

              <button
                type="submit"
                disabled={isUpdatingPassword}
                className="w-full bg-slate-800 hover:bg-slate-700 disabled:opacity-60 disabled:cursor-not-allowed text-white font-bold text-xs py-2.5 rounded-xl transition border border-slate-700 shadow flex items-center justify-center gap-2"
              >
                {isUpdatingPassword ? (
                  <>
                    <Loader2 className="w-4 h-4 animate-spin" />
                    <span>Updating Password...</span>
                  </>
                ) : (
                  <span>Update Password</span>
                )}
              </button>
            </form>
          </div>

          <div className="bg-slate-950/90 p-5 rounded-2xl border border-slate-800 space-y-2 text-xs">
            <div className="flex items-center gap-2 text-emerald-400 font-bold">
              <ShieldCheck className="w-4 h-4" />
              <span>Two-Factor Authentication (2FA)</span>
            </div>
            <p className="text-slate-400 text-[11px] leading-relaxed">
              Your WebRunzo portal is protected with end-to-end multi-tenant session isolation.
            </p>
          </div>
        </div>

      </div>

    </div>
  );
};
