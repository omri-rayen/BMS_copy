function r = test_master_slave_watchdog()
% REQ-MST-WDG-01  Watchdog raises a fault when fault_flags_8 freezes.
% We drive fault_flags_8(1) with the same value forever; eventually the
% watchdog should escalate severity even with all real faults at 0.
r = mil.new_result("master","MST-WDG-001","Slave watchdog detects frozen flags","REQ-MST-WDG-01");

mdl = 'bms_master';
load_system(mdl);

bms = evalin('base','bms');
dt  = 0.1;
T   = max(20, (bms.N_watchdog_timeout + 50) * dt);
t   = (0:dt:T)';
N   = numel(t);

% Slave 1 reports a constant stuck non-zero value (frozen). Others are 0.
ff8 = zeros(N, 8);
ff8(:, 1) = 1;
ds  = mil.master_inputs(t, 'fault_flags_8', ff8);
out = mil.sim_model(mdl, ds, T);

sev = mil.signal(out, 'fault_severity').y;

% Severity should escalate at some point past the watchdog timeout
i_wd = find(t >= bms.N_watchdog_timeout * dt + 1, 1);
ok = max(sev(i_wd:end)) >= 1;
r = mil.check(r, "watchdog_escalates_severity", ok, ...
    sprintf('max(sev) after t=%.1fs : %g', t(i_wd), max(sev(i_wd:end))), max(sev(i_wd:end)), '>=1');
end
