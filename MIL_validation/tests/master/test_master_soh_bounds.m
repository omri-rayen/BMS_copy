function r = test_master_soh_bounds()
% REQ-MST-SOH-01  SoH stays in [0.5, 1.0] and is non-increasing per trip.
r = mil.new_result("master","MST-SOH-001","SoH bounded and monotonic","REQ-MST-SOH-01");

mdl = 'bms_master';
load_system(mdl);

dt = 0.1;
T  = 60;
t  = (0:dt:T)';
N  = numel(t);

% Mild discharge -- enough current for the SoH estimator to exercise its
% capacity tracking without triggering any protection.
I = 25 * ones(N, 1);

ds  = mil.master_inputs(t, 'I_pack', I);
out = mil.sim_model(mdl, ds, T);

soh = mil.signal(out, 'SoH_pack').y;

ok1 = all(soh >= 0.5 - 1e-6) && all(soh <= 1.0 + 1e-6);
r = mil.check(r, "soh_in_bounds", ok1, ...
    sprintf('range = [%.3f, %.3f]', min(soh), max(soh)), ...
    [min(soh), max(soh)], '[0.5, 1.0]');

% Non-increasing within numerical tolerance.
dsoh = diff(soh);
ok2 = all(dsoh <= 1e-4);
r = mil.check(r, "soh_non_increasing", ok2, ...
    sprintf('max(diff(soh)) = %.2e', max(dsoh)), max(dsoh), '<=1e-4');

r.metrics.SoH_start = soh(1);
r.metrics.SoH_end   = soh(end);
end
