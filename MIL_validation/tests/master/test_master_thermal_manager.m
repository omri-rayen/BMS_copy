function r = test_master_thermal_manager()
% REQ-MST-THM-01/02  Heater on cold, chiller on hot, both off in band.
r = mil.new_result("master","MST-THM-001","Thermal manager heater + chiller","REQ-MST-THM-01");

mdl = 'bms_master';
load_system(mdl);

dt = 0.1;
T  = 8;
t  = (0:dt:T)';
N  = numel(t);

% Cold case: T_sensors and coolant well below T_heat_on
ds_cold = mil.master_inputs(t, ...
    'T_sensors_32', 2*ones(N,32), ...
    'T_coolant',    2*ones(N,1));
out = mil.sim_model(mdl, ds_cold, T);
P_heat = mil.signal(out, 'P_heat_cmd').y;
ok = max(P_heat(end-10:end)) > 100;
r = mil.check(r, "heater_on_when_cold", ok, ...
    sprintf('max P_heat tail = %.0f W', max(P_heat(end-10:end))), max(P_heat(end-10:end)), '>100');

% Hot case: T well above T_cool_on
ds_hot = mil.master_inputs(t, ...
    'T_sensors_32', 40*ones(N,32), ...
    'T_coolant',    40*ones(N,1));
out2 = mil.sim_model(mdl, ds_hot, T);
P_chill = mil.signal(out2, 'P_chill_cmd').y;
ok2 = max(P_chill(end-10:end)) > 100;
r = mil.check(r, "chiller_on_when_hot", ok2, ...
    sprintf('max P_chill tail = %.0f W', max(P_chill(end-10:end))), max(P_chill(end-10:end)), '>100');

% Mid-band: both off
ds_mid = mil.master_inputs(t, 'T_sensors_32', 22*ones(N,32), 'T_coolant', 22*ones(N,1));
out3 = mil.sim_model(mdl, ds_mid, T);
ph = mil.signal(out3,'P_heat_cmd').y;  pc = mil.signal(out3,'P_chill_cmd').y;
ok3 = max(ph(end-10:end)) < 1 && max(pc(end-10:end)) < 1;
r = mil.check(r, "both_off_in_band", ok3, ...
    sprintf('P_heat=%.0fW P_chill=%.0fW', max(ph(end-10:end)), max(pc(end-10:end))), ...
    max([ph(end-10:end);pc(end-10:end)]), 0);
end
