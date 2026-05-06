function r = test_slave_voltage_clear()
% REQ-SLV-VM-03  Voltage warn flag clears once all cells return inside band.
r = mil.new_result("slave","SLV-VM-003","Voltage warn flag clears after recovery","REQ-SLV-VM-03");

mdl = 'bms_slave';
load_system(mdl);

bms = evalin('base','bms');
dt  = 0.1;
t   = (0:dt:8)';
N   = numel(t);

% Cell #4 sits above OV warn from t=1..4s, then returns to nominal.
V12 = repmat(3.70, N, 12);
fault = t >= 1.0 & t < 4.0;
V12(fault, 4) = bms.V_OV_warn + 0.05;

T4  = 25 * ones(N, 4);
en  = zeros(N, 1);

ds  = mil.dataset_from('V_cells_12', t, V12, 'T_sensors_4', t, T4, 'enable_bal', t, en);
out = mil.sim_model(mdl, ds, t(end));

flag = mil.signal(out, 'fault_flag').y;

% While faulted (after debounce) the flag must be high.
i_during = find(t >= 1 + bms.N_debounce_warn*dt + 1.0, 1);
ok1 = flag(i_during) > 0;
r = mil.check(r, "flag_high_during_fault", ok1, ...
    sprintf('flag(t=%.1fs) = %g', t(i_during), flag(i_during)), flag(i_during), '>0');

% After cells return to band, give the slave a short window then expect 0.
i_after = find(t >= 4 + bms.N_debounce_warn*dt + 1.0, 1);
ok2 = flag(i_after) == 0;
r = mil.check(r, "flag_clears_after_recovery", ok2, ...
    sprintf('flag(t=%.1fs) = %g', t(i_after), flag(i_after)), flag(i_after), 0);
end
