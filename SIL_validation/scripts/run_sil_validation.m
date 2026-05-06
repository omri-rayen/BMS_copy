function summary = run_sil_validation(varargin)
% Run the slave + master test suites against the SIL-generated code.
%
% This re-uses the MIL test files unchanged: each test calls
% mil.sim_model, which honours the MIL_SIM_MODE base-workspace flag we
% set here. SIL targets are built once via sil.build (cached afterwards).
% Results are written to SIL_validation/reports/sil_results_<run_id>.json.
%
%   run_sil_validation                              % slave + master
%   run_sil_validation('suites', {'master'})        % subset
%   run_sil_validation('skip_build', true)          % reuse cached build
p = inputParser;
p.addParameter('suites',     {'slave','master'});
p.addParameter('filter',     '');
p.addParameter('verbose',    true);
p.addParameter('skip_build', false);
p.parse(varargin{:});
opt = p.Results;

scriptDir = fileparts(mfilename('fullpath'));
silRoot   = fileparts(scriptDir);
projRoot  = fileparts(silRoot);
milScripts = fullfile(projRoot, 'MIL_validation', 'scripts');

addpath(scriptDir);     % +sil
addpath(milScripts);    % +mil and run_mil_validation

% Initialise base workspace if needed (loads bus objects, parameters, ...)
if evalin('base', '~exist(''bms'',''var'')')
    initFile = fullfile(milScripts, 'init_MIL_model.m');
    evalin('base', sprintf('run(''%s'')', initFile));
end

% Build SIL targets once
if ~opt.skip_build
    for s = unique(opt.suites)
        switch s{1}
            case 'slave',  sil.build('bms_slave');
            case 'master', sil.build('bms_master');
        end
    end
end

% Switch sim_model into SIL mode for the test run
assignin('base', 'MIL_SIM_MODE', 'sil');
clean = onCleanup(@() evalin('base', 'clear MIL_SIM_MODE')); %#ok<NASGU>

run_id  = datestr(now, 'yyyymmdd_HHMMSS'); %#ok<DATST>
outFile = fullfile(silRoot, 'reports', sprintf('sil_results_%s.json', run_id));

summary = run_mil_validation( ...
    'suites',  opt.suites, ...
    'filter',  opt.filter, ...
    'verbose', opt.verbose, ...
    'outFile', outFile);

% Convenience copy
latest = fullfile(fileparts(outFile), 'sil_results_latest.json');
copyfile(outFile, latest);
fprintf('SIL report: %s\n', outFile);
end
