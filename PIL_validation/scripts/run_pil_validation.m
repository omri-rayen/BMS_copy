function summary = run_pil_validation(varargin)
% Run the master test suite against the PIL-deployed bms_master on the
% STM32 Nucleo-H7A3ZI-Q. The MIL test files are reused unchanged: each
% test calls mil.sim_model, which honours the MIL_SIM_MODE base-workspace
% flag we set here.
%
% Only bms_master (with its embedded fault_predictor LSTM) is exercised
% in PIL -- the slave / integration / fault-injection suites stay in MIL
% and SIL.
%
%   run_pil_validation                       % full master suite
%   run_pil_validation('filter', 'EKF*')     % subset
%   run_pil_validation('skip_build', true)   % reuse cached PIL build
p = inputParser;
p.addParameter('filter',     '');
p.addParameter('verbose',    true);
p.addParameter('skip_build', false);
p.parse(varargin{:});
opt = p.Results;

scriptDir = fileparts(mfilename('fullpath'));
pilRoot   = fileparts(scriptDir);
projRoot  = fileparts(pilRoot);
milScripts = fullfile(projRoot, 'MIL_validation', 'scripts');

addpath(scriptDir);     % +pil
addpath(milScripts);    % +mil and run_mil_validation

% Initialise base workspace if needed (loads bus objects, parameters, ...)
if evalin('base', '~exist(''bms'',''var'')')
    initFile = fullfile(milScripts, 'init_MIL_model.m');
    evalin('base', sprintf('run(''%s'')', initFile));
end

% Build PIL target once
if ~opt.skip_build
    pil.build('bms_master');
end

% Switch sim_model into PIL mode for the test run
assignin('base', 'MIL_SIM_MODE', 'pil');
clean = onCleanup(@() evalin('base', 'clear MIL_SIM_MODE')); %#ok<NASGU>

run_id  = datestr(now, 'yyyymmdd_HHMMSS'); %#ok<DATST>
outFile = fullfile(pilRoot, 'reports', sprintf('pil_results_%s.json', run_id));

summary = run_mil_validation( ...
    'suites',  {'master'}, ...
    'filter',  opt.filter, ...
    'verbose', opt.verbose, ...
    'outFile', outFile);

% Convenience copy
latest = fullfile(fileparts(outFile), 'pil_results_latest.json');
copyfile(outFile, latest);
fprintf('PIL report: %s\n', outFile);
end
