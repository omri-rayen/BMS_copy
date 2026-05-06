function out = sim_model(mdl, ds, stop_time, extra)
% Thin wrapper around sim() that keeps every test concise.
%   ds         Simulink.SimulationData.Dataset (root inports)
%   stop_time  scalar [s]
%   extra      optional struct of model-parameter name/value pairs
%
% SIL/PIL: when base workspace variable MIL_SIM_MODE is 'sil' or 'pil',
% the SimulationMode is overridden so the same test files exercise the
% generated code instead of the normal-mode model. Build the target once
% via mil.build_sil(mdl).
if nargin < 4, extra = struct(); end
simIn = Simulink.SimulationInput(mdl);
simIn = simIn.setModelParameter('StopTime',  num2str(stop_time));
simIn = simIn.setModelParameter('SaveOutput','on');
simIn = simIn.setModelParameter('SaveFormat','Dataset');
simIn = simIn.setModelParameter('SaveTime',  'on');
mode = 'normal';
try, mode = lower(evalin('base','MIL_SIM_MODE')); catch, end
switch mode
    case {'sil','software-in-the-loop'}
        simIn = simIn.setModelParameter('SimulationMode','software-in-the-loop');
    case {'pil','processor-in-the-loop'}
        simIn = simIn.setModelParameter('SimulationMode','processor-in-the-loop');
    otherwise
        % normal MIL run -- nothing to override
end
if ~isempty(ds)
    simIn = simIn.setExternalInput(ds);
end
fn = fieldnames(extra);
for i = 1:numel(fn)
    simIn = simIn.setModelParameter(fn{i}, extra.(fn{i}));
end
out = sim(simIn);
end
