function r = test_fi_OV_lead_time()
% REQ-FI-OV-01  Predictor alarm precedes BMS shutdown for OV scenarios.
r = mil.new_result("fault_injection","FI-OV-001","OV predictor lead-time vs shutdown","REQ-FI-OV-01");

mdl = 'MIL_model';
load_system(mdl);

trips = evalin('base', 'trips_meas');
scens = define_injection_scenarios();
ov_scens = scens(strcmp({scens.fault}, 'OV'));

% Pick the most aggressive OV (lowest Q_nom_Ah)
[~, i_worst] = min([ov_scens.Q_nom_Ah]);
scen = ov_scens(i_worst);

tid = ''; trip = [];
fn = fieldnames(trips);
for i = 1:numel(fn)
    tr = fp.make_trip(trips, fn{i});
    if scen.filter(tr), tid = fn{i}; trip = tr; break, end
end
if isempty(trip)
    r = mil.check(r, "trip_found_for_scenario", false, "No trip matches OV filter"); return
end

fp.set_baseline(trip);
apply_injection(scen);

t = trip.time_s;
ds  = mil.dataset_from('I_pack', t, trip.I_A, 'T_amb', t, trip.T_amb_C);
out = mil.sim_model(mdl, ds, t(end));

t_sim = mil.signal(out, 'alarm_3').t;
A     = mil.signal(out, 'alarm_3').y;     % [N x 3]
shut  = mil.signal(out, 'shutdown_cmd').y;

i_alarm = find(A(:,2) > 0.5, 1);
i_shut  = find(shut > 0.5, 1);

if isempty(i_shut)
    % No shutdown means the BMS didn't escalate; we still pass if predictor fired
    ok = ~isempty(i_alarm);
    detail = sprintf('alarm at t=%s, no shutdown', tern(isempty(i_alarm),'never',sprintf('%.1fs',t_sim(i_alarm))));
    lead = NaN;
else
    if isempty(i_alarm)
        ok = false;  lead = -inf;
        detail = sprintf('shutdown at t=%.1fs but predictor never fired', t_sim(i_shut));
    else
        lead = t_sim(i_shut) - t_sim(i_alarm);
        ok   = lead > 0;
        detail = sprintf('lead = %.1fs (alarm @ %.1fs, shutdown @ %.1fs)', lead, t_sim(i_alarm), t_sim(i_shut));
    end
end

r = mil.check(r, "predictor_leads_shutdown", ok, detail, lead, '>0');
r.metrics.scenario = string(scen.id);
r.metrics.trip_id  = string(tid);
r.metrics.lead_time_s = lead;
end

function s = tern(c,a,b), if c, s = a; else, s = b; end, end
