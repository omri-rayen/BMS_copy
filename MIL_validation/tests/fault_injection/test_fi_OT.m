function r = test_fi_OT()
% REQ-FI-OT-01  OT injection drives severity to at least the warn level.
% The exact escalation depends on trip duration; we gate at warn (>=1) and
% record max severity as a metric so regressions show up in the report.
r = mil.new_result("fault_injection","FI-OT-001","OT scenario escalates severity","REQ-FI-OT-01");

mdl = 'MIL_model';
load_system(mdl);

trips = evalin('base', 'trips_meas');
scens = define_injection_scenarios();

ot_scens = scens(strcmp({scens.fault}, 'OT'));
[~, i_worst] = min([ot_scens.h_cool_fac]);
scen = ot_scens(i_worst);

tid = ''; trip = [];
fn = fieldnames(trips);
for i = 1:numel(fn)
    tr = fp.make_trip(trips, fn{i});
    if scen.filter(tr)
        tid = fn{i}; trip = tr; break
    end
end
if isempty(trip)
    r = mil.check(r, "trip_found_for_scenario", false, "No trip matches OT scenario filter");
    return
end

fp.set_baseline(trip);
apply_injection(scen);

t = trip.time_s;
ds  = mil.dataset_from('I_pack', t, trip.I_A, 'T_amb', t, trip.T_amb_C);
out = mil.sim_model(mdl, ds, t(end));

sev = mil.signal(out, 'fault_severity').y;
ok  = max(sev) >= 1;
r = mil.check(r, "severity_reaches_warn_or_higher", ok, ...
    sprintf('max(sev) = %g on %s/%s', max(sev), tid, scen.id), max(sev), '>=1');

r.metrics.scenario     = string(scen.id);
r.metrics.trip_id      = string(tid);
r.metrics.max_severity = max(sev);
end
