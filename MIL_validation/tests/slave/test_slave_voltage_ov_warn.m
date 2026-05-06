function r = test_slave_voltage_ov_warn()
% REQ-SLV-VM-01  OV warn flag asserted within debounce window.
r = mil.new_result("slave","SLV-VM-001","Slave OV warn after debounce","REQ-SLV-VM-01");

mdl = 'bms_slave';
load_system(mdl);

bms = evalin('base','bms');
dt  = 0.1;
t   = (0:dt:5)';
N   = numel(t);

% 11 healthy cells at 3.7 V, cell #6 ramps over OV warn at t=1s and stays.
V12 = repmat(3.70, N, 12);
ov_step = t >= 1.0;
V12(ov_step, 6) = bms.V_OV_warn + 0.05;   % 4.20 V

T4  = 25 * ones(N, 4);
en  = zeros(N, 1);

ds = mil.dataset_from('V_cells_12', t, V12, 'T_sensors_4', t, T4, 'enable_bal', t, en);
out = mil.sim_model(mdl, ds, t(end));

flag = mil.signal(out, 'fault_flag').y;

% Allow N_debounce_warn samples + small slack
exp_idx = find(ov_step, 1) + bms.N_debounce_warn + 2;
ok = exp_idx <= N && flag(exp_idx) > 0;
r = mil.check(r, "fault_flag_set_after_debounce", ok, ...
    sprintf('flag(%d)=%g after %d-sample debounce', exp_idx, flag(min(exp_idx,N)), bms.N_debounce_warn), ...
    flag(min(exp_idx,N)), 1);

% Pre-fault region must be clean
ok2 = all(flag(1:find(ov_step,1)-1) == 0);
r = mil.check(r, "no_false_flag_pre_fault", ok2, "fault_flag stays 0 before injection", [], 0);
end
