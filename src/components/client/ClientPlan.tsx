import React from 'react';
import { useApp } from '../../context/AppContext';
import { formatINR } from '../../utils/formatters';
import { supabase } from '../../lib/supabase';
import { 
  CreditCard, 
  Check, 
  Sparkles, 
  ArrowRight, 
  Calendar, 
  ShieldCheck, 
  Zap, 
  Lock 
} from 'lucide-react';

declare global {
  interface Window {
    Razorpay?: any;
  }
}

export const ClientPlan: React.FC = () => {
  const { currentClientCustomer, isLoadingData, plans, settings, refreshData, showToast } = useApp();
  const [isProcessing, setIsProcessing] = React.useState(false);

  const customer = currentClientCustomer;

  if (isLoadingData && !customer) {
    return (
      <div className="bg-slate-950/80 p-10 rounded-3xl border border-slate-800 flex flex-col items-center justify-center text-slate-300">
        <div className="w-8 h-8 rounded-full border-2 border-indigo-500 border-t-transparent animate-spin mb-3" />
        <p className="text-sm font-semibold text-white">Loading your plan details…</p>
      </div>
    );
  }

  if (!customer) {
    return (
      <div className="bg-slate-950/80 p-10 rounded-3xl border border-slate-800 text-center space-y-2">
        <h2 className="text-base font-bold text-white">Plan details unavailable</h2>
        <p className="text-xs text-slate-400">
          We couldn&apos;t load your linked customer account. Please refresh the page or contact support.
        </p>
      </div>
    );
  }

  const currentPlan = plans.find((p) => p.id === customer.planId);

  const handleUpgradePlan = async (newPlanId: string) => {
    setIsProcessing(true);
    showToast('Initializing secure Razorpay payment order...', 'info');

    try {
      const { data: { session: sbSession } } = await supabase.auth.getSession();
      const token = sbSession?.access_token;

      // 1. Request Razorpay order from backend API (server-side pricing, key validation)
      const res = await fetch('/api/payments/create-order', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          ...(token ? { Authorization: `Bearer ${token}` } : {}),
        },
        body: JSON.stringify({
          planId: newPlanId,
          customerId: customer.id,
        }),
      });

      const data = await res.json();

      if (!res.ok || !data.success) {
        throw new Error(data.error || 'Failed to initialize payment order.');
      }

      // If Razorpay keys aren't configured on server, order is registered in DB as Pending
      if (!data.razorpayConfigured || data.code === 'RAZORPAY_NOT_CONFIGURED') {
        showToast(
          data.message || 'Order created in database. Payment gateway is unconfigured on this server.',
          'info'
        );
        setIsProcessing(false);
        return;
      }

      // Check if Razorpay script is loaded in browser
      if (typeof window.Razorpay === 'undefined') {
        showToast('Razorpay checkout SDK is loading. Please try again in a moment.', 'warning');
        setIsProcessing(false);
        return;
      }

      // 2. Open official Razorpay modal
      const options = {
        key: data.keyId,
        amount: data.amount,
        currency: data.currency || 'INR',
        name: 'WebRunzo Platform',
        description: `${data.planName} Annual Retainer`,
        order_id: data.orderId,
        prefill: {
          name: data.customer?.name || customer.name,
          email: data.customer?.email || customer.email,
          contact: data.customer?.phone || customer.phone,
        },
        theme: {
          color: '#4f46e5',
        },
        modal: {
          ondismiss: () => {
            setIsProcessing(false);
            showToast('Payment checkout window closed.', 'info');
          },
        },
        handler: async (response: {
          razorpay_payment_id: string;
          razorpay_order_id: string;
          razorpay_signature: string;
        }) => {
          showToast('Payment received! Verifying cryptographic signature on server...', 'info');

          try {
            // 3. Cryptographically verify signature on server before granting access
            const verifyRes = await fetch('/api/payments/verify-payment', {
              method: 'POST',
              headers: {
                'Content-Type': 'application/json',
                ...(token ? { Authorization: `Bearer ${token}` } : {}),
              },
              body: JSON.stringify({
                razorpay_order_id: response.razorpay_order_id,
                razorpay_payment_id: response.razorpay_payment_id,
                razorpay_signature: response.razorpay_signature,
                planId: newPlanId,
                customerId: customer.id,
              }),
            });

            const verifyData = await verifyRes.json();

            if (!verifyRes.ok || !verifyData.success || !verifyData.verified) {
              throw new Error(verifyData.error || 'Payment signature verification failed.');
            }

            // Sync authoritative subscription, billing, and tier state persisted by the backend
            await refreshData();
            const verifiedPlanName =
              plans.find((p) => p.id === verifyData.planId)?.name || data.planName;

            showToast(
              `Success! You have been upgraded to the ${verifiedPlanName}. Subscription active.`,
              'success'
            );
          } catch (vErr: any) {
            console.error('Error verifying payment on server:', vErr);
            showToast(vErr.message || 'Payment signature verification failed.', 'error');
          } finally {
            setIsProcessing(false);
          }
        },
      };

      const rzp = new window.Razorpay(options);
      rzp.on('payment.failed', (resp: any) => {
        setIsProcessing(false);
        console.error('Razorpay payment failed:', resp.error);
        showToast(
          `Payment failed: ${resp.error?.description || resp.error?.reason || 'Transaction declined'}`,
          'error'
        );
      });

      rzp.open();
    } catch (err: any) {
      showToast(err.message || 'Payment checkout unavailable. Razorpay integration is unconfigured.', 'error');
      setIsProcessing(false);
    }
  };

  return (
    <div className="space-y-8 animate-in fade-in duration-200">
      
      {/* Header */}
      <div className="bg-slate-950/80 p-6 rounded-3xl border border-slate-800 backdrop-blur">
        <h1 className="text-xl sm:text-2xl font-extrabold text-white tracking-tight">
          Plan & Retainer Management
        </h1>
        <p className="text-xs text-slate-400 mt-1">
          Review active features, turnaround SLAs, renewal dates, and package tiers.
        </p>
      </div>

      {/* Current Plan Overview Card */}
      <div className="bg-gradient-to-br from-indigo-950 via-slate-900 to-slate-950 p-6 sm:p-8 rounded-3xl border border-indigo-500/30 shadow-xl">
        <div className="flex flex-col md:flex-row md:items-center justify-between gap-6 pb-6 border-b border-indigo-500/20">
          <div>
            <span className="text-[10px] font-bold uppercase tracking-wider px-3 py-1 rounded-full bg-indigo-500/20 text-indigo-300 border border-indigo-500/30">
              Active Retainer Package
            </span>
            <h2 className="text-2xl font-extrabold text-white mt-2">
              {currentPlan?.name || 'Professional Plan'}
            </h2>
            <p className="text-xs text-slate-300 mt-1 max-w-lg">
              {currentPlan?.description}
            </p>
          </div>

          <div className="bg-slate-900/90 p-4 rounded-2xl border border-slate-800 text-right space-y-1">
            <div className="text-2xl font-extrabold text-white font-mono">
              {formatINR(currentPlan?.annualPrice, settings?.currencySymbol)}<span className="text-xs text-slate-400 font-sans">/year</span>
            </div>
            <div className="text-[11px] text-emerald-400 flex items-center justify-end gap-1 font-semibold">
              <ShieldCheck className="w-3.5 h-3.5" />
              <span>Paid & Guaranteed</span>
            </div>
          </div>
        </div>

        <div className="grid grid-cols-1 sm:grid-cols-3 gap-6 pt-6 text-xs">
          <div className="space-y-1">
            <div className="text-slate-400 font-semibold">Activation Date</div>
            <div className="font-mono text-white text-sm">{customer.planStartDate || '—'}</div>
          </div>
          <div className="space-y-1">
            <div className="text-slate-400 font-semibold">Next Renewal Expiry</div>
            <div className="font-mono text-amber-400 text-sm font-bold">{customer.planExpiryDate || '—'}</div>
          </div>
          <div className="space-y-1">
            <div className="text-slate-400 font-semibold">Turnaround SLA</div>
            <div className="text-emerald-400 text-sm font-bold">⚡ {currentPlan?.turnaroundDays ?? '—'} Business Days</div>
          </div>
        </div>
      </div>

      {/* Available Plans & Upgrades */}
      <div>
        <h3 className="text-lg font-bold text-white mb-4">All WebRunzo Packages</h3>
        
        <div className="grid grid-cols-1 md:grid-cols-3 gap-6">
          {plans.map((p) => {
            const isCurrent = p.id === customer.planId;

            return (
              <div
                key={p.id}
                className={`p-6 rounded-3xl border flex flex-col justify-between transition ${
                  isCurrent
                    ? 'bg-slate-950 border-emerald-500/60 ring-2 ring-emerald-500/20 shadow-xl'
                    : 'bg-slate-950/70 border-slate-800 hover:border-slate-700'
                }`}
              >
                <div>
                  <div className="flex items-center justify-between mb-2">
                    <h4 className="font-bold text-base text-white">{p.name}</h4>
                    {isCurrent && (
                      <span className="text-[10px] font-bold px-2 py-0.5 rounded bg-emerald-500/20 text-emerald-400">
                        Current Plan
                      </span>
                    )}
                  </div>

                  <div className="text-xl font-extrabold text-white font-mono mb-4">
                    {formatINR(p.annualPrice, settings?.currencySymbol)}<span className="text-xs text-slate-400 font-sans">/yr</span>
                  </div>

                  <div className="space-y-2 mb-6 text-xs text-slate-300">
                    {(p.features || []).map((feat, fIdx) => (
                      <div key={fIdx} className="flex items-start gap-2">
                        <Check className="w-3.5 h-3.5 text-emerald-400 shrink-0 mt-0.5" />
                        <span>{feat}</span>
                      </div>
                    ))}
                  </div>
                </div>

                <button
                  disabled={isCurrent}
                  onClick={() => handleUpgradePlan(p.id)}
                  className={`w-full py-2.5 rounded-xl text-xs font-bold transition flex items-center justify-center gap-2 ${
                    isCurrent
                      ? 'bg-slate-800 text-slate-500 cursor-not-allowed'
                      : 'bg-indigo-600 hover:bg-indigo-500 text-white cursor-pointer shadow-md'
                  }`}
                >
                  {isCurrent ? (
                    <span>Active Current Plan</span>
                  ) : (
                    <>
                      <span>Switch to {p.name}</span>
                      <ArrowRight className="w-3.5 h-3.5" />
                    </>
                  )}
                </button>
              </div>
            );
          })}
        </div>
      </div>

    </div>
  );
};
