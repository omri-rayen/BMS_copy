function report = run_mil_validation(varargin)
% RUN_MIL_VALIDATION  Orchestrate the MIL validation suite.
%
%   report = run_mil_validation()                      % all suites
%   report = run_mil_validation('suites', {'slave'})   % subset
%   report = run_mil_validation('filter', 'EKF*')      % only matching test ids
%
% Discovers test functions under MIL_validation/tests/<suite>/test_*.m,
% executes them, and writes a JSON report to MIL_validation/reports/.
%
% Each test is a function:  result = test_xxx()  returning a struct from
% mil.new_result + mil.check.

p = inputParser;
p.addParameter('suites', {'slave','master','integration','fault_injection'});
p.addParameter('filter', '');
p.addParameter('verbose', true);
p.addParameter('outFile', '');
p.parse(varargin{:});
opts = p.Results;

%% Paths
scriptDir = fileparts(mfilename('fullpath'));
milRoot   = fileparts(scriptDir);
projRoot  = fileparts(milRoot);
testsRoot = fullfile(milRoot, 'tests');
repDir    = fullfile(milRoot, 'reports');
if ~isfolder(repDir), mkdir(repDir); end

addpath(scriptDir);
addpath(fullfile(milRoot,  'models'));
addpath(fullfile(milRoot,  'data'));
addpath(fullfile(projRoot, 'bms_model',   'models'));
addpath(fullfile(projRoot, 'plant_model', 'models'));
addpath(fullfile(projRoot, 'ai', 'fault_prediction', 'scripts', 'matlab'));

%% Init workspace once (loads bus objects, parameters, LUTs)
if ~evalin('base', 'exist(''bms'',''var'')') ...
        || ~evalin('base', 'exist(''OCV_data'',''var'')')
    evalin('base', sprintf('run(''%s'')', fullfile(scriptDir, 'init_MIL_model.m')));
end

%% Discover tests
results = mil.new_result("","","",""); results(1) = []; %#ok<NASGU>
results = repmat(mil.new_result("","","",""), 0, 1);

for s = 1:numel(opts.suites)
    suite = opts.suites{s};
    suiteDir = fullfile(testsRoot, suite);
    if ~isfolder(suiteDir)
        warning('Suite folder missing: %s', suiteDir);
        continue
    end
    addpath(suiteDir);
    files = dir(fullfile(suiteDir, 'test_*.m'));
    for f = 1:numel(files)
        [~, fn] = fileparts(files(f).name);
        if ~isempty(opts.filter) && isempty(regexp(fn, regexptranslate('wildcard', opts.filter), 'once'))
            continue
        end

        if opts.verbose
            fprintf('  [%s] %-40s ', suite, fn);
        end

        snap = mil.snapshot_ws();
        t0   = tic;
        try
            r = feval(fn);
        catch ME
            r = mil.new_result(string(suite), string(fn), string(fn), "");
            r.status = "error";
            r.error  = string(ME.message);
            fprintf(2, '\n    ERROR: %s\n%s\n', ME.message, getReport(ME, 'extended'));
        end
        r.duration_s = toc(t0);
        if isempty(r.suite) || r.suite == ""
            r.suite = string(suite);
        end
        mil.restore_ws(snap);

        if opts.verbose
            fprintf('%-7s  (%.2fs)\n', upper(r.status), r.duration_s);
        end
        results(end+1, 1) = r; %#ok<AGROW>
    end
end

%% Build report
report = struct();
report.run_id     = string(datetime('now','Format','yyyyMMdd_HHmmss'));
report.env        = mil.env_info();
report.summary    = mil.summarize(results);
report.results    = results;

% Per-suite breakdown
suites = unique(arrayfun(@(x) x.suite, results));
ps = struct('suite',{},'total',{},'pass',{},'fail',{},'error',{},'skipped',{});
for i = 1:numel(suites)
    mask = arrayfun(@(x) x.suite == suites(i), results);
    s = mil.summarize(results(mask));
    s.suite = suites(i);
    ps(end+1) = s; %#ok<AGROW>
end
report.per_suite = ps;

%% Write JSON
customOut = ~isempty(opts.outFile);
if ~customOut
    opts.outFile = fullfile(repDir, sprintf('mil_results_%s.json', report.run_id));
end
mil.export_json(report, opts.outFile);
if ~customOut
    mil.export_json(report, fullfile(repDir, 'mil_results_latest.json'));
end

%% Console summary
fprintf('\n=== MIL VALIDATION SUMMARY ===\n');
fprintf('Total: %d  |  pass: %d  fail: %d  error: %d  skipped: %d\n', ...
    report.summary.total, report.summary.pass, report.summary.fail, ...
    report.summary.error, report.summary.skipped);
for i = 1:numel(ps)
    fprintf('  %-18s  pass=%d/%d  fail=%d  err=%d\n', ...
        ps(i).suite, ps(i).pass, ps(i).total, ps(i).fail, ps(i).error);
end
fprintf('Report: %s\n', opts.outFile);
end
