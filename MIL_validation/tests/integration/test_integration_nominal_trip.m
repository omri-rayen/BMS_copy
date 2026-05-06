function r = test_integration_nominal_trip()
% REQ-INT-NOM-01/02  Closed-loop V_pack and SoC track measurement on a nominal trip.
r = mil.new_result("integration","INT-NOM-001","Closed-loop tracking on TripA02","REQ-INT-NOM-01");

mdl = 'MIL_model';
load_system(mdl);

trips = evalin('base', 'trips_meas');
tid   = 'TripA02';
if ~isfield(trips, tid)
    fn = fieldnames(trips); tid = fn{1};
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

V_sim   = mil.signal(out, 'V_pack').y;
SoC_sim = mil.signal(out, 'SoC_pack').y * 100;
t_sim   = mil.signal(out, 'V_pack').t;

V_meas   = interp1(t, double(trip.V_pack_V), t_sim, 'linear', 'extrap');
SoC_meas = interp1(t, double(trip.SoC_pct),  t_sim, 'linear', 'extrap');

rmse_V_mV  = sqrt(mean((V_sim - V_meas).^2)) * 1e3;
rmse_SoC   = sqrt(mean((SoC_sim - SoC_meas).^2));

ok1 = rmse_V_mV < 1000;
r = mil.check(r, "vpack_rmse_under_1000mV", ok1, ...
    sprintf('RMSE = %.0f mV on %s', rmse_V_mV, tid), rmse_V_mV, 1000);

ok2 = rmse_SoC < 5;
r = mil.check(r, "soc_rmse_under_5pct", ok2, ...
    sprintf('RMSE = %.2f %% on %s', rmse_SoC, tid), rmse_SoC, 5);

r.metrics.rmse_V_mV   = rmse_V_mV;
r.metrics.rmse_SoC_pct = rmse_SoC;
r.metrics.trip_id     = string(tid);
end
