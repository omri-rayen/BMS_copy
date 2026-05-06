function r = test_master_predictor_outputs()
% REQ-MST-PRD-01  Predictor probabilities and alarms have valid ranges.
r = mil.new_result("master","MST-PRD-001","Predictor probability/alarm ranges","REQ-MST-PRD-01");

mdl = 'bms_master';
load_system(mdl);

dt = 0.1;
T  = 30;
t  = (0:dt:T)';
N  = numel(t);

% Quiet nominal scenario
ds  = mil.master_inputs(t, 'I_pack', 5*sin(2*pi*0.05*t));
out = mil.sim_model(mdl, ds, T);

prob3  = mil.signal(out, 'prob_3').y;     % [N x 3]
alarm3 = mil.signal(out, 'alarm_3').y;    % [N x 3]

ok1 = all(prob3(:) >= -1e-6 & prob3(:) <= 1+1e-6);
r = mil.check(r, "prob_in_unit_interval", ok1, ...
    sprintf('range = [%.3f, %.3f]', min(prob3(:)), max(prob3(:))), ...
    [min(prob3(:)), max(prob3(:))], '[0,1]');

ok2 = all(ismember(alarm3(:), [0 1]));
r = mil.check(r, "alarm_is_binary", ok2, ...
    sprintf('unique = [%s]', num2str(unique(alarm3(:))')), [], '{0,1}');

% On a quiet trip the predictor false-alarm rate must stay below baseline.
fp_rate = nnz(alarm3) / numel(alarm3);
ok3 = fp_rate <= 0.25;
r = mil.check(r, "false_alarm_rate_under_25pct", ok3, ...
    sprintf('fp_rate = %.3f (%d / %d)', fp_rate, nnz(alarm3), numel(alarm3)), ...
    fp_rate, 0.25);
r.metrics.false_alarm_rate = fp_rate;
end
