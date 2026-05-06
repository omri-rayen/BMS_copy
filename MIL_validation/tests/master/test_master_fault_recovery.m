function r = test_master_fault_recovery()
% REQ-MST-FSM-02  FSM returns to OK from Warn once flags clear.
% Keeps the run shorter than the slave watchdog window so the post-fault
% silence is not flagged as a frozen-slave disconnect.
r = mil.new_result("master","MST-FSM-002","FSM recovers to OK after warn clears","REQ-MST-FSM-02");

mdl = 'bms_master';
load_system(mdl);

bms = evalin('base','bms');
dt  = 0.1;
% Stay safely under the watchdog timeout.
T   = (bms.N_watchdog_timeout - 10) * dt;
t   = (0:dt:T)';
N   = numel(t);

% Slave 2 reports a warn-level fault for ~2 s, then the flags clear.
ff = zeros(N, 8);
ff(t >= 1 & t < 3, 2) = 1;

ds  = mil.master_inputs(t, 'fault_flags_8', ff);
out = mil.sim_model(mdl, ds, T);
sev = mil.signal(out, 'fault_severity').y;

% Severity must rise to Warn during the fault window
i_warn = find(t >= 1 + bms.N_debounce_warn*dt + 0.5, 1);
ok1 = sev(i_warn) >= 1 && sev(i_warn) <= 2;   % must NOT have escalated to Shut
r = mil.check(r, "severity_reaches_warn_not_shut", ok1, ...
    sprintf('sev(t=%.1fs)=%g', t(i_warn), sev(i_warn)), sev(i_warn), '[1, 2]');

% After clearing + a short hold, severity should be back to OK.
ok2 = sev(end) == 0;
r = mil.check(r, "severity_returns_to_ok", ok2, ...
    sprintf('sev(end)=%g (cleared for %.1fs)', sev(end), T - 3), sev(end), 0);

r.metrics.max_severity = max(sev);
r.metrics.severity_end = sev(end);
end
