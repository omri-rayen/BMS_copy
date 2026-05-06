function r = test_integration_thermal_band()
% REQ-INT-THM-01  Closed-loop T_pack stays inside the warning band.
r = mil.new_result("integration","INT-THM-001","T_pack stays inside [T_UT_warn, T_OT_warn]","REQ-INT-THM-01");

mdl = 'MIL_model';
load_system(mdl);

trips = evalin('base', 'trips_meas');
fn = fieldnames(trips);
% Pick a long, mid-temperature trip
tid = fn{1};
for i = 1:numel(fn)
    if double(trips.(fn{i}).time_s(end)) > 1000
        tid = fn{i}; break
    end
end
trip = trips.(tid);

t = double(trip.time_s) - double(trip.time_s(1));
fp.set_baseline(struct( ...
    'trip_id',     tid, ...
    'duration_s',  t(end), ...
    'time_s',      t, ...
    'I_A',         double(trip.I_A), ...
    'T_amb_C',     double(trip.T_amb_C), ...
    'SoC_init_pct',double(trip.SoC_pct(1)), ...
    'T_init_C',    double(trip.T_cell_C(1))));

ds  = mil.dataset_from('I_pack', t, double(trip.I_A), 'T_amb', t, double(trip.T_amb_C));
out = mil.sim_model(mdl, ds, t(end));

T_pack = mil.signal(out, 'T_pack').y;

bms = evalin('base','bms');
ok = all(T_pack >= bms.T_UT_warn - 0.5) && all(T_pack <= bms.T_OT_warn + 0.5);
r = mil.check(r, "tpack_within_warn_band", ok, ...
    sprintf('range = [%.1f, %.1f] °C, band = [%.0f, %.0f]', ...
        min(T_pack), max(T_pack), bms.T_UT_warn, bms.T_OT_warn), ...
    [min(T_pack), max(T_pack)], [bms.T_UT_warn, bms.T_OT_warn]);
r.metrics.T_min = min(T_pack);  r.metrics.T_max = max(T_pack);
r.metrics.trip_id = string(tid);
end
