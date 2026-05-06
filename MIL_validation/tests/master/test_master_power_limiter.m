function r = test_master_power_limiter()
% REQ-MST-PWR-01/02  P_limit_* derate and zero-out under shutdown.
% Drives fault_flags_8 directly so the FSM deterministically transitions
% warn -> derate -> shut without depending on cell-voltage aggregation.
r = mil.new_result("master","MST-PWR-001","Power limiter derate + shutdown","REQ-MST-PWR-01");

mdl = 'bms_master';
load_system(mdl);

dt  = 0.1;
T   = 25;
t   = (0:dt:T)';
N   = numel(t);

% Stage faults: derate from t=1..10s, full shut from t=10s onward.
ff = zeros(N, 8);
ff(t >= 1  & t < 10, 1) = 2;   % derate
ff(t >= 10,          1) = 3;   % shut

ds  = mil.master_inputs(t, 'fault_flags_8', ff);
out = mil.sim_model(mdl, ds, T);

P_chg  = mil.signal(out, 'P_limit_chg').y;
P_dchg = mil.signal(out, 'P_limit_dchg').y;
shut   = mil.signal(out, 'shutdown_cmd').y;

P_nom = max(P_dchg(1), 1);

ok1 = all(P_chg >= -1e-6) && all(P_dchg >= -1e-6);
r = mil.check(r, "power_limits_non_negative", ok1, ...
    "P_limit_* >= 0 always", min([P_chg;P_dchg]), '>=0');

% Sample partway through derate region (allow long debounce)
i_der = find(t >= 8.0, 1);
ok2 = P_dchg(i_der) < 0.95 * P_nom;
r = mil.check(r, "p_dchg_derated_at_warn_or_derate", ok2, ...
    sprintf('P_dchg(t=%.1fs)=%.0fW vs nom=%.0fW', t(i_der), P_dchg(i_der), P_nom), ...
    P_dchg(i_der), sprintf('<%.0f', 0.95*P_nom));

% Once shutdown asserted, both limits must be ~0 within a few samples
i_shut = find(shut > 0.5, 1);
if isempty(i_shut)
    r = mil.check(r, "shutdown_asserted", false, "shutdown_cmd never went high");
else
    j = min(i_shut + 10, N);
    ok3 = abs(P_chg(j)) < 1e-3 && abs(P_dchg(j)) < 1e-3;
    r = mil.check(r, "limits_zero_under_shutdown", ok3, ...
        sprintf('P=(%.1f, %.1f) W after shutdown', P_chg(j), P_dchg(j)), ...
        max(abs([P_chg(j), P_dchg(j)])), 0);
end

r.metrics.P_nom_W       = P_nom;
r.metrics.P_dchg_min_W  = min(P_dchg);
end
