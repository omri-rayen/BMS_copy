function r = test_slave_temperature_ut()
% REQ-SLV-TM-02  UT fault flag asserted after debounce.
r = mil.new_result("slave","SLV-TM-002","Slave UT warn after debounce","REQ-SLV-TM-02");

mdl = 'bms_slave';
load_system(mdl);

bms = evalin('base','bms');
dt  = 0.1;
t   = (0:dt:6)';
N   = numel(t);

V12 = repmat(3.70, N, 12);
T4  = repmat(25, N, 4);
cold = t >= 1.0;
T4(cold, 1) = bms.T_UT_warn - 5;
en  = zeros(N, 1);

ds  = mil.dataset_from('V_cells_12', t, V12, 'T_sensors_4', t, T4, 'enable_bal', t, en);
out = mil.sim_model(mdl, ds, t(end));

flag = mil.signal(out, 'fault_flag').y;
idx  = find(cold, 1) + bms.N_debounce_warn + 2;
ok   = idx <= N && flag(idx) > 0;
r = mil.check(r, "ut_flag_after_debounce", ok, ...
    sprintf('flag(%d)=%g', idx, flag(min(idx,N))), flag(min(idx,N)), 1);
end
