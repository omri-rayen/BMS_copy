function build(mdl)
% Configure mdl (and every model it references) for top-model PIL on the
% STM32 Nucleo-H7A3ZI-Q, then trigger a build. Idempotent -- subsequent
% calls reuse cached PIL artifacts unless the model has changed.
%
%   pil.build('bms_master')
if nargin < 1
    error('pil:build:noModel', 'Usage: pil.build(modelname)');
end

scriptDir = fileparts(mfilename('fullpath'));      % .../+pil
pilRoot   = fileparts(fileparts(scriptDir));       % .../PIL_validation
iocFile   = fullfile(pilRoot, 'data', 'nucleo_h7a3zit_q.ioc');
comPort   = pil.detect_stlink_port();              % e.g. 'COM3'

board = 'STM32H7xx Based (Single-core)';

load_system(mdl);

% Wipe any stale shared utilities so we don't inherit SIL host settings.
slprj = fullfile(pwd, 'slprj');
if exist(slprj, 'dir'); rmdir(slprj, 's'); end
delete(fullfile(pwd, '*.slxc'));

refs = find_mdlrefs(mdl, 'AllLevels', true);
refs = [refs(:); {mdl}];

for i = 1:numel(refs)
    m = refs{i};
    load_system(m);
    set_param(m, 'SystemTargetFile',  'ert.tlc');
    set_param(m, 'TargetLang',        'C');
    set_param(m, 'GenerateReport',    'off');
    set_param(m, 'HardwareBoard',     board);
    % ARM toolchain has 64-bit long long; enable it so word-size checks pass.
    set_param(m, 'ProdLongLongMode',  'on');
    set_param(m, 'TargetLongLongMode','on');
    % Force "test = production" so the generated C does not pull in x86
    % SIMD intrinsics (emmintrin.h) for the host-side emulation header.
    set_param(m, 'ProdEqTarget',      'on');
    % Drop any code-replacement library inherited from the host SIL build.
    set_param(m, 'CodeReplacementLibrary', 'None');

    % Point the STM32 target at the bundled Nucleo H7A3 CubeMX project
    % and the ST-Link virtual COM port for the PIL serial transport.
    cs   = getActiveConfigSet(m);
    data = codertarget.data.getData(cs);
    data.STM32CubeMX.ProjectFile  = iocFile;
    data.STM32CubeMX.DeviceId     = 'STM32H7A3Z(G-I)TxQ';
    data.STM32CubeMX.Family       = 'STM32H7';
    data.Connection.Serialport    = comPort;
    data.PIL.Interface            = 'Serial';
    % Nucleo-H7A3ZI-Q runs at 280 MHz; store as numeric (not char) so the
    % PIL profiling-timer ctor receives a scalar tick rate.
    data.Clocking.cpuClockRateMHz = 280;
    codertarget.data.setData(cs, data);
end

fprintf('Building PIL target for %s on %s (port %s) ...\n', mdl, board, comPort);
simIn = Simulink.SimulationInput(mdl);
simIn = simIn.setModelParameter('SimulationMode', 'processor-in-the-loop');
simIn = simIn.setModelParameter('StopTime', '0');
sim(simIn);
fprintf('PIL build complete for %s.\n', mdl);
end
