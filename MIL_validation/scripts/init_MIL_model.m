%% Paths
scriptDir = fileparts(mfilename('fullpath'));
milRoot   = fileparts(scriptDir);
projRoot  = fileparts(milRoot);
plantData = fullfile(projRoot, 'plant_model', 'data');
milData   = fullfile(milRoot, 'data');

%% ECM lookup tables
load(fullfile(plantData, 'ecm_params.mat'));   % SoC_bp_ocv, SoC_bp_ecm, T_bp, OCV/R0/R1/C1/R2/C2_data

%% Pack configuration
N_series = 96;    % 12s x 8 modules
Q_nom_Ah = 60;    % cell capacity [Ah]
dt       = 0.1;   % time step [s]

%% Drive cycles
trips_meas = load(fullfile(plantData, 'drivecycles_meas.mat'));
if isfile(fullfile(plantData, 'drivecycles_sim.mat'))
    trips_sim = load(fullfile(plantData, 'drivecycles_sim.mat'));
end

%% Cell thermal parameters
tp      = readtable(fullfile(plantData, 'thermal_params.csv'));
m_cell  = tp.m_cell_kg;
cp_cell = tp.cp_cell_JkgK;
h_cool  = tp.h_cool_WK;
h_amb   = tp.h_amb_WK;

%% Coolant loop and HVAC
m_coolant     = 8;      % [kg]
cp_coolant    = 3500;   % [J/(kg·K)]  50/50 glycol-water
h_rad         = 40;     % [W/K] radiator
tau_heater    = 10;     % [s] thermal time constants
tau_chiller   = 10;
P_heater_max  = 7000;   % [W]
P_chiller_max = 5000;

%% Thermal management setpoints
T_heat_target = 18;   % [°C]  (referenced by Simulink Constant blocks)
T_cool_target = 25;
T_heat_on  = 8;   T_heat_off = T_heat_target;
T_cool_on  = 35;  T_cool_off = T_cool_target;

%% Cell-to-cell variation (randomised once per session; fixed across all trips)
% Cell variability is saved to disk so every session uses the same
% realization. If the file is missing (first run or deliberately deleted),
% a fresh draw is made with a fixed seed and then persisted.
cellVarFile = fullfile(milData, 'cell_variability.mat');
if ~exist('cell_Q_Ah', 'var') || isempty(cell_Q_Ah)
    if isfile(cellVarFile)
        tmp = load(cellVarFile, 'cell_Q_Ah', 'cell_dSoC_pct', 'cell_RO_scale');
        cell_Q_Ah     = tmp.cell_Q_Ah;
        cell_dSoC_pct = tmp.cell_dSoC_pct;
        cell_RO_scale = tmp.cell_RO_scale;
    else
        rng(42, 'twister');   % fixed seed → reproducible across machines
        cell_Q_Ah     = Q_nom_Ah * (1 + 0.03 * randn(12, 8));
        cell_dSoC_pct = 1.0 * randn(12, 8);
        cell_RO_scale = 1 + 0.05 * randn(12, 8);
        cell_Q_Ah     = max(min(cell_Q_Ah,     1.09*Q_nom_Ah), 0.91*Q_nom_Ah);
        cell_dSoC_pct = max(min(cell_dSoC_pct, 3.0), -3.0);
        cell_RO_scale = max(min(cell_RO_scale, 1.15), 0.85);
        % Systematic inter-module SoC bias (~4 % range across 8 modules)
        cell_dSoC_pct = cell_dSoC_pct + linspace(-2, 2, 8);
        cell_dSoC_pct = max(min(cell_dSoC_pct, 5.0), -5.0);
        save(cellVarFile, 'cell_Q_Ah', 'cell_dSoC_pct', 'cell_RO_scale');
        fprintf('cell_variability.mat created (seed 42) and saved to %s\n', cellVarFile);
    end
end

%% Default initial conditions (overridden per trip in validate_MIL_model.m)
fn = fieldnames(trips_meas);
T_init_scalar = double(trips_meas.(fn{1}).T_cell_C(1));
if ~exist('T_cells_init', 'var') || isempty(T_cells_init)
    T_cells_init = T_init_scalar * ones(12, 8);
end
if ~exist('T_cool_init',  'var') || isempty(T_cool_init),  T_cool_init  = T_init_scalar; end
if ~exist('V_RC1_init',   'var') || isempty(V_RC1_init),   V_RC1_init   = 0; end
if ~exist('V_RC2_init',   'var') || isempty(V_RC2_init),   V_RC2_init   = 0; end

T_stop = 3600;  % default stop time [s]

%% BMS fault thresholds
% Voltage [V/cell]
bms.V_OV_warn = 4.15;  bms.V_OV_derate = 4.20;  bms.V_OV_shut = 4.25;
bms.V_UV_warn = 2.80;  bms.V_UV_derate = 2.60;  bms.V_UV_shut = 2.50;

% Temperature [°C]
bms.T_OT_warn = 45;    bms.T_OT_derate = 55;    bms.T_OT_shut = 60;
bms.T_UT_warn = 0;     bms.T_UT_derate = -10;   bms.T_UT_shut = -20;

% Current [A]
bms.I_OC_chg_warn  = 150;  bms.I_OC_chg_derate  = 200;  bms.I_OC_chg_shut  = 300;
bms.I_OC_dchg_warn = 350;  bms.I_OC_dchg_derate = 420;  bms.I_OC_dchg_shut = 500;
bms.I_cont_chg  = 60;   % 1C continuous
bms.I_cont_dchg = 180;  % 3C continuous

% Debounce counts (at dt=0.1s)
bms.N_debounce_warn   = 10;  % 1.0 s
bms.N_debounce_derate = 30;  % 3.0 s
bms.N_debounce_shut   = 5;   % 0.5 s

% Hardware protection (no debounce)
bms.I_SC_thresh   = 800;   % [A] short-circuit
bms.V_OVP2_thresh = 4.50;  % [V/cell]

% Slave watchdog
bms.N_watchdog_timeout         = 100;  % 10 s
bms.N_slave_disconnect_warn    = 2;
bms.N_slave_disconnect_derate  = 4;
bms.N_slave_disconnect_shut    = 4;

% Balancing
bms.bal_dV_thresh        = 0.015;   % [V] per-cell voltage spread
bms.bal_dV_module_thresh = 0.020;   % [V] per-module voltage spread
bms.bal_I_nom            = 0.25;    % [A] passive bleed current

%% EKF tuning  (pack-level EKF, state = [SoC; V_RC1; V_RC2])
% R_V is in V^2 at pack level (96 cells) -- ~100 mV std accounts for ADC
% noise summed across cells. Q_SoC kept small so the filter trusts the
% voltage update rather than the current integration.
ekf_params.Q_SoC  = 1e-7;
ekf_params.Q_VRC1 = 1e-6;
ekf_params.Q_VRC2 = 1e-6;
ekf_params.R_V    = 1e-2;
ekf_params.P0_SoC = 0.01;
ekf_params.SoC0   = 0.80;
ekf_params.N_modules = 8;

%% SoH estimator parameters
bms.Q_nom_Ah     = Q_nom_Ah;
bms.dSoC_min_pct = 10;     % min SoC swing to trigger a capacity update [%]
bms.alpha_ema    = 0.05;   % EMA factor for R0 tracking
bms.R0_fresh     = 0.001;  % fresh-cell R0 at 25°C [Ω]  (overridden per trip)
bms.R0_window_s  = 300;
bms.SoH_init     = 1.0;    % starting SoH estimate (carried forward trip-to-trip by validate_MIL_model.m)

%% Simulation defaults
if ~exist('SoC_init',      'var'),                            SoC_init      = 80; end
if ~exist('I_bal_default', 'var') || isempty(I_bal_default),  I_bal_default = zeros(12, 8); end
ekf_params.SoC0 = SoC_init / 100;

%% Fault-predictor variant target (drives the variant subsystem inside
%  fault_predictor/Predict). Single MIL variant for now -- SIL/PIL re-use it.
FP_TARGET = "MIL";

%% Bus objects from data dictionary
dd      = Simulink.data.dictionary.open(fullfile(milData, 'buses.sldd'));
ddSec   = getSection(dd, 'Design Data');
entries = find(ddSec);
for i = 1:numel(entries)
    val = getValue(entries(i));
    if isa(val, 'Simulink.Bus')
        assignin('base', entries(i).Name, val);
    end
end

%% Fault-predictor alarm thresholds
thrFile = fullfile(projRoot, 'ai', 'fault_prediction', 'models', 'thresholds.json');
if isfile(thrFile)
    tmp = jsondecode(fileread(thrFile));
    fp_thresholds = single(tmp.thresholds(:));   % 3x1  (OT, OV, UV)
else
    warning('init_MIL_model:noThresholds', 'thresholds.json not found -- run train.py first.');
end

%% Model paths
addpath(fullfile(milRoot,  'models'));
addpath(fullfile(projRoot, 'plant_model', 'models'));
addpath(fullfile(projRoot, 'bms_model',   'models'));
