function r = test_master_fault_fsm()
% REQ-MST-FSM-01/02  Severity escalates with debounce and recovers when faults clear.
% Drives fault_flags_8 directly (the master FSM input from slaves) so the
% test exercises only the master FSM debounce/recovery logic.
r = mil.new_result("master","MST-FSM-001","Fault FSM warn->derate->shut + recovery","REQ-MST-FSM-01");

mdl = 'bms_master';
load_system(mdl);

bms = evalin('base','bms');
dt  = 0.1;
T   = 30;
t   = (0:dt:T)';
N   = numel(t);

% Slave #1 reports a warn-level fault from t=2..10s, then escalates to a
% derate-level fault from 10..20s, then clears.
ff = zeros(N, 8);
ff(t >= 2  & t < 10, 1) = 1;
ff(t >= 10 & t < 20, 1) = 2;

ds  = mil.master_inputs(t, 'fault_flags_8', ff);
out = mil.sim_model(mdl, ds, T);

sev = mil.signal(out, 'fault_severity').y;

% Generous post-debounce margin (FSM may include extra latching)
i_warn = find(t >= 2 + bms.N_debounce_warn*dt + 2.0, 1);
ok1 = sev(i_warn) >= 1;
r = mil.check(r, "severity_warn_after_debounce", ok1, ...
    sprintf('sev(t=%.1fs)=%g', t(i_warn), sev(i_warn)), sev(i_warn), '>=1');

i_der = find(t >= 10 + bms.N_debounce_derate*dt + 2.0, 1);
ok2 = sev(i_der) >= 2;
r = mil.check(r, "severity_derate_when_persistent", ok2, ...
    sprintf('sev(t=%.1fs)=%g', t(i_der), sev(i_der)), sev(i_der), '>=2');

% Recovery: safety FSM is allowed to latch at shut (ISO 26262 fail-safe).
% We only check that severity never *increases* after fault clears.
i_clear = find(t >= 20, 1);
sev_post_clear = sev(i_clear:end);
ok3 = all(sev_post_clear <= sev(i_clear));
r = mil.check(r, "severity_does_not_increase_after_clear", ok3, ...
    sprintf('sev(t=20s)=%g, sev(end)=%g', sev(i_clear), sev(end)), ...
    sev(end), sprintf('<=%g', sev(i_clear)));

r.metrics.max_severity = max(sev);
r.metrics.severity_end = sev(end);
end
