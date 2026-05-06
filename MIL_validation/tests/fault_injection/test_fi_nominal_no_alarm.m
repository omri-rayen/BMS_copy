function r = test_fi_nominal_no_alarm()
% REQ-FI-NOM-01  Nominal scenario keeps severity at 0 and limits predictor
% false-positive alarm rate. The predictor false-alarm baseline is recorded
% as a metric; gate at <= 25 % of samples (regression baseline -- tighten
% as the model is improved).
r = mil.new_result("fault_injection","FI-NOM-001","Nominal scenario: severity 0 + low alarm rate","REQ-FI-NOM-01");

mdl = 'MIL_model';
load_system(mdl);

trips = evalin('base','trips_meas');
scens = define_injection_scenarios();
scen  = scens(strcmp({scens.fault}, 'nominal'));
scen  = scen(1);

tid = ''; trip = [];
fn = fieldnames(trips);
for i = 1:numel(fn)
    tr = fp.make_trip(trips, fn{i});
    if scen.filter(tr) && tr.duration_s > 600
        tid = fn{i}; trip = tr; break
    end
end
if isempty(trip)
    r = mil.check(r, "trip_found_for_nominal", false, "No nominal trip > 600s found"); return
end

fp.set_baseline(trip);
apply_injection(scen);

t = trip.time_s;
ds  = mil.dataset_from('I_pack', t, trip.I_A, 'T_amb', t, trip.T_amb_C);
out = mil.sim_model(mdl, ds, t(end));

A   = mil.signal(out, 'alarm_3').y;
sev = mil.signal(out, 'fault_severity').y;

% Hard gate: BMS FSM must never escalate on a nominal trip.
ok1 = max(sev) == 0;
r = mil.check(r, "no_severity_on_nominal", ok1, ...
    sprintf('max(sev) = %g', max(sev)), max(sev), 0);

% Soft gate: predictor false-positive rate stays below regression baseline.
% Treat any of the 3 alarm channels firing as a false alarm sample.
any_alarm = any(A > 0.5, 2);
fp_rate = nnz(any_alarm) / numel(any_alarm);
ok2 = fp_rate <= 0.25;
r = mil.check(r, "predictor_false_alarm_rate_under_25pct", ok2, ...
    sprintf('fp_rate = %.3f (%d / %d samples)', fp_rate, nnz(any_alarm), numel(any_alarm)), ...
    fp_rate, 0.25);

r.metrics.trip_id           = string(tid);
r.metrics.predictor_fp_rate = fp_rate;
r.metrics.alarm_count       = nnz(any_alarm);
end
