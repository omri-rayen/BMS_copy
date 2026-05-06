function r = test_slave_balancing_basic()
% REQ-SLV-BAL-01/02  enable_bal gates I_bal_12 and targets the highest cell.
r = mil.new_result("slave","SLV-BAL-001","Slave balancing on/off behavior","REQ-SLV-BAL-01");

mdl = 'bms_slave';
load_system(mdl);

dt = 0.1;
t  = (0:dt:6)';
N  = numel(t);

% Cell #5 is 30 mV above the rest -> it's the candidate to bleed
V12 = repmat(3.70, N, 12);
V12(:, 5) = 3.73;
T4  = 25 * ones(N, 4);

% enable_bal switches on at t=2s, off at t=4s
en = zeros(N, 1);
en(t >= 2.0 & t < 4.0) = 1;

ds  = mil.dataset_from('V_cells_12', t, V12, 'T_sensors_4', t, T4, 'enable_bal', t, en);
out = mil.sim_model(mdl, ds, t(end));

I_bal = mil.signal(out, 'I_bal_12').y;     % [N x 12]

% While disabled (t<2s) all I_bal == 0
mask_off_pre  = t <  2.0;
mask_on       = t >= 2.5 & t < 3.9;
mask_off_post = t >= 4.5;

ok1 = all(abs(I_bal(mask_off_pre, :)) < 1e-6, 'all');
r = mil.check(r, "no_balancing_when_disabled_pre", ok1, "I_bal=0 before enable", max(abs(I_bal(mask_off_pre,:)),[],'all'), 0);

ok2 = any(I_bal(mask_on, 5) > 1e-3);
r = mil.check(r, "balances_highest_cell_when_enabled", ok2, "I_bal_12(5) > 0 when enabled", max(I_bal(mask_on,5)), '>0');

% Other cells should not be bled stronger than the target cell
[~, idx] = max(mean(abs(I_bal(mask_on,:)), 1));
ok3 = idx == 5;
r = mil.check(r, "highest_drain_on_target_cell", ok3, sprintf('argmax mean|I_bal| = cell #%d', idx), idx, 5);

ok4 = all(abs(I_bal(mask_off_post, :)) < 1e-6, 'all');
r = mil.check(r, "no_balancing_when_disabled_post", ok4, "I_bal=0 after disable", max(abs(I_bal(mask_off_post,:)),[],'all'), 0);
end
