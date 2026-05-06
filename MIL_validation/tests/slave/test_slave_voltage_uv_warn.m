function r = test_slave_voltage_uv_warn()
% REQ-SLV-VM-02  UV warn flag asserted within debounce window.
r = mil.new_result("slave","SLV-VM-002","Slave UV warn after debounce","REQ-SLV-VM-02");

mdl = 'bms_slave';
load_system(mdl);

bms = evalin('base','bms');
dt  = 0.1;
t   = (0:dt:5)';
N   = numel(t);

V12 = repmat(3.70, N, 12);
uv_step = t >= 1.0;
V12(uv_step, 3) = bms.V_UV_warn - 0.05;

T4  = 25 * ones(N, 4);
en  = zeros(N, 1);

ds  = mil.dataset_from('V_cells_12', t, V12, 'T_sensors_4', t, T4, 'enable_bal', t, en);
out = mil.sim_model(mdl, ds, t(end));

flag    = mil.signal(out, 'fault_flag').y;
exp_idx = find(uv_step, 1) + bms.N_debounce_warn + 2;
ok      = exp_idx <= N && flag(exp_idx) > 0;
r = mil.check(r, "uv_flag_after_debounce", ok, ...
    sprintf('flag(%d)=%g', exp_idx, flag(min(exp_idx,N))), flag(min(exp_idx,N)), 1);
end
