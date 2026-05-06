% validate_fault_prediction.m - MIL validation of the integrated LSTM predictor
%
% Replays the test-split trips through MIL_model with the live
% Fault_Predictor block, scores prob_3 / alarm_3 against look-ahead
% ground truth, and diffs the metrics against the PyTorch baseline.
%
% The Fault_Predictor block in fault_predictor.slx is the Deep Learning
% Toolbox Predict block driven by the dlnetwork in
% ai/fault_prediction/inference/fault_predictor.mat (built by
% import_fault_predictor.m from the ONNX export).
%
% Inputs (auto-resolved from the project layout):
%   ai/fault_prediction/data/preprocessed/split.json    - test trip ids
%   ai/fault_prediction/models/thresholds.json          - alarm thresholds
%   ai/fault_prediction/models/test_report.json         - PyTorch baseline
%
% Outputs:
%   MIL_validation/data/fault_prediction_results.csv
%   ai/fault_prediction/models/test_report_mil.json

%% Paths
scriptDir = fileparts(mfilename('fullpath'));
milRoot   = fileparts(scriptDir);
projRoot  = fileparts(milRoot);
fpRoot    = fullfile(projRoot, 'ai', 'fault_prediction');

addpath(fullfile(milRoot,  'models'));
addpath(fullfile(milRoot,  'scripts'));
addpath(fullfile(projRoot, 'plant_model', 'models'));
addpath(fullfile(projRoot, 'bms_model',   'models'));
addpath(fullfile(fpRoot,   'scripts', 'matlab'));

milDataDir = fullfile(milRoot, 'data');
if ~isfolder(milDataDir), mkdir(milDataDir); end

%% Load fault-prediction artefacts
splitFile = fullfile(fpRoot, 'data', 'preprocessed', 'split.json');
thrFile   = fullfile(fpRoot, 'models', 'thresholds.json');
pyReport  = fullfile(fpRoot, 'models', 'test_report.json');

assert(isfile(splitFile), 'Missing split.json (run preprocess.py first).');
assert(isfile(thrFile),   'Missing thresholds.json (run train.py first).');

S        = jsondecode(fileread(splitFile));
testTrip = string(S.trips.test);
fprintf('Test trips: %s\n', strjoin(testTrip, ', '));

T      = jsondecode(fileread(thrFile));
LABELS = {'OT','OV','UV'};
THR    = double(T.thresholds(:))';   % only used for reporting

%% Init MIL workspace
% Drop any cell variability left in the workspace so init_MIL_model always
% reloads from cell_variability.mat — the same seed-42 draw used when the
% training dataset was generated.
clear cell_Q_Ah cell_dSoC_pct cell_RO_scale
run(fullfile(milRoot, 'scripts', 'init_MIL_model.m'));

mdl = 'MIL_model';
load_system(fullfile(milRoot, 'models', mdl));
set_param(mdl, 'SimulationMode', 'accelerator');

scenarios = define_injection_scenarios();

%% Loop over (trip, scenario) for the test split
results  = {};   % per-run rows (struct array via {})
log_rows = {};
runIdx   = 0;

% Aggregate counters
agg.tp = zeros(1,3);  agg.fp = zeros(1,3);  agg.fn = zeros(1,3);
agg.leads = {[],[],[]};
agg.fa_events = zeros(1,3);
agg.n_nominal = 0;

for ti = 1:numel(testTrip)
    tid  = char(testTrip(ti));
    if ~isfield(trips_meas, tid)
        warning('Trip %s not in trips_meas, skipping.', tid);
        continue
    end
    trip = fp.make_trip(trips_meas, tid);
    fp.set_baseline(trip);

    for si = 1:numel(scenarios)
        scen = scenarios(si);
        if ~scen.filter(trip)
            continue
        end

        runIdx = runIdx + 1;
        fprintf('[%3d]  %-10s  %-8s  ', runIdx, trip.trip_id, scen.id);

        snap = fp.snapshot_ws();
        ok   = false;
        try
            apply_injection(scen);
            row = run_one(mdl, trip, scen, THR);
            ok  = row.sim_ok;
        catch ME
            warning('failed: %s\n%s', ME.message, getReport(ME,'extended'));
            row = blank_row(trip, scen);
        end
        fp.restore_ws(snap);

        if ~ok
            fprintf('FAILED\n');
            log_rows{end+1} = row; %#ok<SAGROW>
            continue
        end

        % Per-class accumulation
        for c = 1:3
            agg.tp(c) = agg.tp(c) + row.tp(c);
            agg.fp(c) = agg.fp(c) + row.fp(c);
            agg.fn(c) = agg.fn(c) + row.fn(c);
            agg.leads{c} = [agg.leads{c}; row.leads{c}];
        end

        if strcmp(scen.fault, 'nominal')
            agg.n_nominal = agg.n_nominal + 1;
            agg.fa_events = agg.fa_events + row.fa_events;
        end

        fprintf(['OK  N=%-5d  ' ...
                 'TP=[%d %d %d]  FP=[%d %d %d]  FN=[%d %d %d]\n'], ...
                row.N, row.tp, row.fp, row.fn);
        log_rows{end+1} = row; %#ok<SAGROW>
    end
end

%% Per-class metrics from aggregated counts
% Build a 1x3 metrics struct array (one per class). Passing LABELS as a
% cell to struct() already produces a 1x3 array; do NOT repmat (that
% would make it 1x9).
metrics = struct('label', LABELS, ...
                 'precision',     {0,0,0}, ...
                 'recall',        {0,0,0}, ...
                 'f1',            {0,0,0}, ...
                 'tp',            {0,0,0}, ...
                 'fp',            {0,0,0}, ...
                 'fn',            {0,0,0}, ...
                 'lead_median_s', {NaN,NaN,NaN}, ...
                 'lead_mean_s',   {NaN,NaN,NaN}, ...
                 'n_events',      {0,0,0});
for c = 1:3
    [pr, rc, f1] = prf(agg.tp(c), agg.fp(c), agg.fn(c));
    metrics(c).precision = pr;
    metrics(c).recall    = rc;
    metrics(c).f1        = f1;
    metrics(c).tp        = agg.tp(c);
    metrics(c).fp        = agg.fp(c);
    metrics(c).fn        = agg.fn(c);
    L = agg.leads{c};
    if ~isempty(L)
        metrics(c).lead_median_s = median(L);
        metrics(c).lead_mean_s   = mean(L);
        metrics(c).n_events      = numel(L);
    end
end

fprintf('\n=== MIL sample-level metrics (test split) ===\n');
fprintf('cls   prec    rec     f1      TP     FP     FN   evt  med_lead\n');
for c = 1:3
    L = metrics(c).lead_median_s;
    if isnan(L), Lstr = '   -  '; else, Lstr = sprintf('%+5.2fs', L); end
    fprintf('%-3s   %.3f   %.3f   %.3f   %5d  %5d  %5d  %3d  %s\n', ...
        LABELS{c}, metrics(c).precision, metrics(c).recall, metrics(c).f1, ...
        metrics(c).tp, metrics(c).fp, metrics(c).fn, ...
        metrics(c).n_events, Lstr);
end
fprintf('False-alarm events on %d nominal run(s):  OT=%d OV=%d UV=%d\n', ...
    agg.n_nominal, agg.fa_events);

%% Compare with the PyTorch baseline
delta = compare_with_python(metrics, pyReport);

%% Write outputs
write_csv(fullfile(milDataDir, 'fault_prediction_results.csv'), log_rows);

reportOut = fullfile(fpRoot, 'models', 'test_report_mil.json');
report = struct();
report.test_trips        = cellstr(testTrip);
report.thresholds        = cell2struct(num2cell(THR), LABELS, 2);
report.sample_level      = metrics;
report.false_alarms      = cell2struct(num2cell(agg.fa_events), LABELS, 2);
report.n_nominal_runs    = agg.n_nominal;
report.delta_vs_python   = delta;
fid = fopen(reportOut, 'w');
fwrite(fid, jsonencode(report, 'PrettyPrint', true));
fclose(fid);

fprintf('\nSaved %s\n', fullfile('MIL_validation','data','fault_prediction_results.csv'));
fprintf('Saved %s\n', fullfile('ai','fault_prediction','models','test_report_mil.json'));


% ====================================================================
% Local functions
% ====================================================================
function row = run_one(mdl, trip, scen, THR)
% Simulate one (trip, scenario) and score the predictor outputs.

    LAG    = 5;            % derivative lag (samples)
    DT     = 0.1;
    THR_OT = 45.00;        % match init_MIL_model.m
    THR_OV =  4.15;
    THR_UV =  2.80;
    H_OT = 300; H_OV = 100; H_UV = 100;
    H_MAX = max([H_OT, H_OV, H_UV]);
    LOOKBACK = 200;        % event-search horizon for lead time (samples)

    row = blank_row(trip, scen);

    t    = trip.time_s;
    Tamb = trip.T_amb_C;
    if ~isnan(scen.T_init_C), Tamb(:) = scen.T_init_C; end

    ds = Simulink.SimulationData.Dataset;
    ds = ds.addElement(timeseries(trip.I_A, t, 'Name','I_pack'), 'I_pack');
    ds = ds.addElement(timeseries(Tamb,     t, 'Name','T_amb'),  'T_amb');

    simIn = Simulink.SimulationInput(mdl);
    simIn = simIn.setModelParameter('StopTime',   num2str(t(end)));
    simIn = simIn.setModelParameter('SaveOutput', 'on');
    simIn = simIn.setModelParameter('SaveFormat', 'Dataset');
    simIn = simIn.setExternalInput(ds);

    out = sim(simIn);
    mo  = out.yout.getElement(1).Values;

    Vmin  = squeeze(double(mo.V_cell_min.Data));
    Vmax  = squeeze(double(mo.V_cell_max.Data));
    SoC   = squeeze(double(mo.SoC_pack.Data)) * 100;
    Tmax  = squeeze(double(mo.T_cell_max.Data));
    Tcool = squeeze(double(mo.T_coolant.Data));
    Ipack = squeeze(double(mo.I_pack.Data));

    % prob_3 / alarm_3 are [3 x N] or [N x 3] depending on the bus layout
    prob3  = orient3(double(mo.prob_3.Data));
    alarm3 = orient3(double(mo.alarm_3.Data));   % [N x 3]

    N0 = numel(Vmin);
    if N0 <= H_MAX + LAG
        return
    end

    % Look-ahead ground truth (same logic as run_and_extract.m).
    N = N0 - H_MAX;
    Y = false(N, 3);
    if strcmp(scen.fault, 'OT'), Y(:,1) = lookahead(Tmax, N, H_OT, THR_OT, true);  end
    if strcmp(scen.fault, 'OV'), Y(:,2) = lookahead(Vmax, N, H_OV, THR_OV, true);  end
    if strcmp(scen.fault, 'UV'), Y(:,3) = lookahead(Vmin, N, H_UV, THR_UV, false); end

    % Align alarms (and probs) on [1..N]
    if size(alarm3,1) < N
        return
    end
    A = alarm3(1:N, :) > 0.5;
    Pn = prob3(1:N, :);

    % Per-class TP/FP/FN
    for c = 1:3
        yt = Y(:,c);  pt = A(:,c);
        row.tp(c) = sum(pt & yt);
        row.fp(c) = sum(pt & ~yt);
        row.fn(c) = sum(~pt & yt);
    end

    % Per-event lead times (samples -> seconds, MIL stride = DT)
    row.leads = {[],[],[]};
    for c = 1:3
        if ~any(Y(:,c)), continue, end
        padded = [false; Y(:,c); false];
        edges  = diff(int8(padded));
        starts = find(edges ==  1);
        ends   = find(edges == -1);
        for k = 1:numel(starts)
            s = starts(k); e = ends(k);
            lo = max(1, s - LOOKBACK);
            hits = find(A(lo:e-1, c), 1, 'first');
            if ~isempty(hits)
                row.leads{c}(end+1,1) = (s - (lo + hits - 1)) * DT;
            end
        end
    end

    % False-alarm event count on nominal runs (rising edges in A while Y=0)
    if strcmp(scen.fault, 'nominal')
        for c = 1:3
            edges = diff([false; A(:,c)]);
            row.fa_events(c) = sum(edges == 1);
        end
    end

    row.N      = N;
    row.sim_ok = true;
end


function row = blank_row(trip, scen)
    row = struct( ...
        'trip_id',     trip.trip_id, ...
        'scen_id',     scen.id, ...
        'fault',       scen.fault, ...
        'sim_ok',      false, ...
        'N',           0, ...
        'tp',          [0 0 0], ...
        'fp',          [0 0 0], ...
        'fn',          [0 0 0], ...
        'fa_events',   [0 0 0], ...
        'leads',       {{[],[],[]}});
end


function out = orient3(D)
% Force a [N x 3] layout regardless of how the bus stored the signal.
    sz = size(D);
    if numel(sz) == 3
        D = squeeze(D);
        sz = size(D);
    end
    if sz(2) == 3
        out = D;
    elseif sz(1) == 3
        out = D.';
    else
        error('Unexpected prob_3/alarm_3 shape: [%s]', num2str(sz));
    end
end


function y = lookahead(sig, N, H, thr, is_upper)
    if is_upper, flag = sig >= thr; else, flag = sig <= thr; end
    cs = [0; cumsum(flag)];
    y  = (cs(1+H : N+H) - cs(1:N)) > 0;
end


function [pr, rc, f1] = prf(tp, fp, fn)
    pr = 0; rc = 0; f1 = 0;
    if tp + fp > 0, pr = tp / (tp + fp); end
    if tp + fn > 0, rc = tp / (tp + fn); end
    if pr + rc > 0, f1 = 2 * pr * rc / (pr + rc); end
end


function delta = compare_with_python(metrics, pyReport)
    delta = struct();
    if ~isfile(pyReport)
        warning('No PyTorch test_report.json to diff against.');
        return
    end
    R = jsondecode(fileread(pyReport));
    fprintf('\n=== Delta vs PyTorch test_report.json (MIL - Python) ===\n');
    fprintf('cls   d_prec   d_rec    d_f1\n');
    for c = 1:3
        py = R.sample_level(c);
        d = struct('precision', metrics(c).precision - py.prec, ...
                   'recall',    metrics(c).recall    - py.rec,  ...
                   'f1',        metrics(c).f1        - py.f1);
        delta.(metrics(c).label) = d;
        fprintf('%-3s   %+0.3f   %+0.3f   %+0.3f\n', ...
            metrics(c).label, d.precision, d.recall, d.f1);
    end
end


function write_csv(file, rows)
    fid = fopen(file, 'w');
    fprintf(fid, ['trip_id,scen_id,fault,sim_ok,N,' ...
                  'tp_OT,tp_OV,tp_UV,fp_OT,fp_OV,fp_UV,fn_OT,fn_OV,fn_UV,' ...
                  'fa_OT,fa_OV,fa_UV,n_evt_OT,n_evt_OV,n_evt_UV,' ...
                  'med_lead_OT,med_lead_OV,med_lead_UV\n']);
    for i = 1:numel(rows)
        r = rows{i};
        med = [nanmed(r.leads{1}), nanmed(r.leads{2}), nanmed(r.leads{3})];
        nev = [numel(r.leads{1}), numel(r.leads{2}), numel(r.leads{3})];
        fprintf(fid, ['%s,%s,%s,%d,%d,' ...
                      '%d,%d,%d,%d,%d,%d,%d,%d,%d,' ...
                      '%d,%d,%d,%d,%d,%d,' ...
                      '%.3f,%.3f,%.3f\n'], ...
            r.trip_id, r.scen_id, r.fault, r.sim_ok, r.N, ...
            r.tp, r.fp, r.fn, r.fa_events, nev, med);
    end
    fclose(fid);
end


function v = nanmed(x)
    if isempty(x), v = NaN; else, v = median(x); end
end



