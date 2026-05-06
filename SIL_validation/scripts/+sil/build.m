function build(mdl)
% Configure mdl (and all referenced models) for top-model SIL with the
% Embedded Coder ert.tlc target, then trigger a build by simulating one
% step. Idempotent -- subsequent calls reuse the cached SIL artifacts.
%
%   sil.build('bms_master')
if nargin < 1
    error('sil:build:noModel', 'Usage: sil.build(modelname)');
end
load_system(mdl);

% Wipe stale shared utilities and Simulink cache so we don't inherit
% PIL/ARM settings from a prior pil.build run.
slprj = fullfile(pwd, 'slprj');
if exist(slprj, 'dir'); rmdir(slprj, 's'); end
delete(fullfile(pwd, '*.slxc'));

% Apply ert.tlc + host prod hardware to the top model AND every model it
% references; the build refuses to mix system target files in one tree.
refs = find_mdlrefs(mdl, 'AllLevels', true);
refs = [refs(:); {mdl}];
for i = 1:numel(refs)
    m = refs{i};
    load_system(m);
    set_param(m, 'SystemTargetFile',  'ert.tlc');
    set_param(m, 'TargetLang',        'C');
    set_param(m, 'GenerateReport',    'off');
    set_param(m, 'HardwareBoard',     'None');
    set_param(m, 'ProdHWDeviceType',  'Intel->x86-64 (Windows64)');
    set_param(m, 'TargetHWDeviceType','Intel->x86-64 (Windows64)');
end

fprintf('Building SIL target for %s ...\n', mdl);
simIn = Simulink.SimulationInput(mdl);
simIn = simIn.setModelParameter('SimulationMode', 'software-in-the-loop');
simIn = simIn.setModelParameter('StopTime', '0');
sim(simIn);
fprintf('SIL build complete for %s.\n', mdl);
end
