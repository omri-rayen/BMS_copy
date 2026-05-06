% validate_MIL_model.m - MIL validation against measurement trips
%
% Simulates MIL_model for each of 70 measurement trips, compares BMS outputs
% against measurements, and saves per-trip plots + a CSV summary.
%
% Usage:
%   >> run('MIL_validation/scripts/validate_MIL_model.m')
%
% Single-trip mode:
%   >> TRIP_ID = 'TripA01'; run('MIL_validation/scripts/validate_MIL_model.m')

%% Configuration
if ~exist('TRIP_ID', 'var'), TRIP_ID = ''; end
CAMPAIGN   = 'all';   % 'A', 'B', or 'all'
SAVE_PLOTS = true;
CLOSE_FIGS = true;
VERBOSE    = true;

%% Paths
valScriptDir = fileparts(mfilename('fullpath'));
milRoot      = fileparts(valScriptDir);
projRoot     = fileparts(milRoot);
plotDir      = fullfile(milRoot, 'plots');
milDataDir   = fullfile(milRoot, 'data');
if ~exist(plotDir, 'dir'),    mkdir(plotDir);    end
if ~exist(milDataDir, 'dir'), mkdir(milDataDir); end

addpath(milDataDir);
addpath(fullfile(milRoot, 'models'));
addpath(fullfile(projRoot, 'bms_model', 'models'));
addpath(fullfile(projRoot, 'plant_model', 'models'));

%% Load workspace
if ~exist('OCV_data', 'var') || ~exist('bms', 'var')
    run(fullfile(valScriptDir, 'init_MIL_model.m'));
end

%% Trip selection
tripNames = sort(fieldnames(trips_meas));
if ~isempty(TRIP_ID)
    if ~ismember(TRIP_ID, tripNames)
        error('validate_MIL_model:noTrip', 'Trip "%s" not found.', TRIP_ID);
    end
    tripNames = {TRIP_ID};
elseif ~strcmpi(CAMPAIGN, 'all')
    tripNames = tripNames(startsWith(tripNames, ['Trip' upper(CAMPAIGN)]));
end
fprintf('Running %d trips (campaign: %s)\n\n', numel(tripNames), CAMPAIGN);

%% Load model
mdl = 'MIL_model';
load_system(fullfile(milRoot, 'models', mdl));
set_param(mdl, 'SimulationMode', 'accelerator');
clear mex   % clear any stale MEX before first compile

%% Prepare results table
nTrips  = numel(tripNames);
results = table('Size', [nTrips, 25], ...
    'VariableTypes', repmat({'double'}, 1, 25), ...
    'VariableNames', { ...
        'duration_s','n_samples', ...
        'SoC_init_pct','T_init_C','T_amb_mean_C','T_cool_init_C','R0_fresh_Ohm', ...
        'rmse_V_mV','mae_V_mV','max_err_V_mV','bias_V_mV', ...
        'rmse_SoC_pct','SoC_end_meas','SoC_end_sim', ...
        'rmse_T_C','mae_T_C','max_err_T_C','bias_T_C', ...
        'SoH_final','bal_active_pct', ...
        'max_severity','shutdown_triggered','sim_time_s','sim_ok','n_faults'});
results.trip_id  = tripNames;
results.campaign = repmat({''}, nTrips, 1);

% Fixed temperature dispersion across all trips (same physical pack)
rng(42, 'twister');
dT_base = randn(12, 8);
dT_base = dT_base - mean(dT_base(:));

%% Main loop
for k = 1:nTrips
    tid  = tripNames{k};
    trip = trips_meas.(tid);

    % --- Trip data ---
    t_s    = double(trip.time_s(:)) - double(trip.time_s(1));
    I_A    = double(trip.I_A(:));
    V_meas = double(trip.V_pack_V(:));
    SoC_m  = double(trip.SoC_pct(:));
    T_cell = double(trip.T_cell_C(:));
    T_amb  = double(trip.T_amb_C(:));
    T_cool = double(trip.T_cool_C(:));
    camp   = trip.campaign;
    dur    = t_s(end);
    soc0   = SoC_m(1);
    T0     = T_cell(1);

    % --- Initial conditions ---
    T_cells_init_k = T0 + 1.0 * dT_base;

    if ~isnan(T_cool(1)) && T_cool(1) ~= 0
        T_cool_init_k = T_cool(1);
    elseif T0 < T_heat_on
        T_cool_init_k = T0 + 15;
    elseif T0 < T_heat_off
        T_cool_init_k = T0 + 10;
    else
        T_cool_init_k = T0;
    end

    SoC_init_k = soc0;
    ekf_k      = ekf_params;
    ekf_k.SoC0 = soc0 / 100;

    % RC initial state from first sample
    I0 = I_A(1);
    if isfield(trip, 'v_kmh') && double(trip.v_kmh(1)) > 0
        T0_c   = max(min(T0,   T_bp(end)),   T_bp(1));
        soc0_c = max(min(soc0, SoC_bp_ecm(end)), SoC_bp_ecm(1));
        V_RC1_init_k = interp2(T_bp, SoC_bp_ecm, R1_data, T0_c, soc0_c, 'linear') * I0;
        V_RC2_init_k = interp2(T_bp, SoC_bp_ecm, R2_data, T0_c, soc0_c, 'linear') * I0;
    else
        V_RC1_init_k = 0;
        V_RC2_init_k = 0;
    end

    % Balancing ICs - always zero; BMS arbitrator decides enable_bal_8 from step 0.
    I_bal_k  = zeros(12, 8);

    % R0_fresh for this trip's operating point
    T0_clamp   = max(min(T0,   T_bp(end)),   T_bp(1));
    soc0_clamp = max(min(soc0, SoC_bp_ecm(end)), SoC_bp_ecm(1));
    R0_fresh_trip = interp2(T_bp, SoC_bp_ecm, R0_data, T0_clamp, soc0_clamp, 'linear');
    bms_k = bms;
    bms_k.R0_fresh = R0_fresh_trip;

    % --- Inputs ---
    ds = Simulink.SimulationData.Dataset;
    ds = ds.addElement(timeseries(I_A,   t_s, 'Name', 'I_pack'), 'I_pack');
    ds = ds.addElement(timeseries(T_amb, t_s, 'Name', 'T_amb'),  'T_amb');

    % --- Simulate ---
    simIn = Simulink.SimulationInput(mdl);
    simIn = simIn.setModelParameter('StopTime', num2str(dur));
    simIn = simIn.setModelParameter('SaveTime',  'on');
    simIn = simIn.setModelParameter('SaveOutput','on');
    simIn = simIn.setModelParameter('SaveFormat','Dataset');
    simIn = simIn.setModelParameter('ReturnWorkspaceOutputs', 'on');
    simIn = simIn.setModelParameter('ReturnWorkspaceOutputsName', 'out');
    simIn = simIn.setExternalInput(ds);

    % Push per-trip variables to base workspace
    T_cells_init  = T_cells_init_k;
    T_cool_init   = T_cool_init_k;
    V_RC1_init    = V_RC1_init_k;
    V_RC2_init    = V_RC2_init_k;
    SoC_init      = SoC_init_k;
    ekf_params    = ekf_k;
    bms           = bms_k;
    I_bal_default = I_bal_k;

    if VERBOSE
        fprintf('[%2d/%d] %s | camp=%s | dur=%4.0fs | SoC0=%5.1f%% | T0=%5.1f°C\n', ...
            k, nTrips, tid, camp, dur, soc0, T0);
    end

    tic;
    try
        out = sim(simIn);
        sim_ok = true;
    catch ME
        warning('Trip %s FAILED: %s', tid, ME.message);
        results.sim_ok(k)   = 0;
        results.campaign{k} = camp;
        results.trip_id{k}  = tid;
        continue;
    end
    t_sim_elapsed = toc;

    % --- Extract outputs ---
    mo = out.yout.getElement(1).Values;

    t_sim       = mo.V_pack.Time;
    V_sim       = squeeze(double(mo.V_pack.Data));
    SoC_sim     = squeeze(double(mo.SoC_pack.Data)) * 100;
    T_avg_s     = squeeze(double(mo.T_pack.Data));
    shut_sim    = squeeze(double(mo.shutdown_cmd.Data));
    sev_sim     = squeeze(double(mo.fault_severity.Data));
    SoH_sim     = squeeze(double(mo.SoH_pack.Data));
    % Carry SoH forward: next trip's estimator picks this up via bms.SoH_init
    bms.SoH_init = SoH_sim(end);
    T_cool_sim  = squeeze(double(mo.T_coolant.Data));
    enable_data = squeeze(double(mo.enable_bal_8.Data));   % [N_time x 8]

    % Interpolate measurements to sim time grid
    V_meas_i   = interp1(t_s, V_meas, t_sim, 'linear', 'extrap');
    SoC_meas_i = interp1(t_s, SoC_m,  t_sim, 'linear', 'extrap');
    T_meas_i   = interp1(t_s, T_cell, t_sim, 'linear', 'extrap');
    T_amb_i    = interp1(t_s, T_amb,  t_sim, 'linear', 'extrap');

    % --- Error metrics ---
    errV    = V_sim - V_meas_i;
    rmseV   = sqrt(mean(errV.^2)) * 1e3;
    maeV    = mean(abs(errV)) * 1e3;
    maxErrV = max(abs(errV)) * 1e3;
    biasV   = mean(errV) * 1e3;

    errSoC  = SoC_sim - SoC_meas_i;
    rmseSoC = sqrt(mean(errSoC.^2));

    errT    = T_avg_s - T_meas_i;
    rmseT   = sqrt(mean(errT.^2));
    maeT    = mean(abs(errT));
    maxErrT = max(abs(errT));
    biasT   = mean(errT);

    bal_active_frac = mean(any(enable_data > 0.5, 2)) * 100;  % % of trip time any module was balancing

    % --- Store results ---
    results.duration_s(k)         = dur;
    results.n_samples(k)          = numel(t_s);
    results.SoC_init_pct(k)       = soc0;
    results.T_init_C(k)           = T0;
    results.T_amb_mean_C(k)       = mean(T_amb);
    results.T_cool_init_C(k)      = T_cool_init_k;
    results.R0_fresh_Ohm(k)       = R0_fresh_trip;
    results.rmse_V_mV(k)          = rmseV;
    results.mae_V_mV(k)           = maeV;
    results.max_err_V_mV(k)       = maxErrV;
    results.bias_V_mV(k)          = biasV;
    results.rmse_SoC_pct(k)       = rmseSoC;
    results.SoC_end_meas(k)       = SoC_m(end);
    results.SoC_end_sim(k)        = SoC_sim(end);
    results.rmse_T_C(k)           = rmseT;
    results.mae_T_C(k)            = maeT;
    results.max_err_T_C(k)        = maxErrT;
    results.bias_T_C(k)           = biasT;
    results.SoH_final(k)          = SoH_sim(end);
    results.bal_active_pct(k)     = bal_active_frac;
    results.max_severity(k)       = max(sev_sim);
    results.shutdown_triggered(k) = any(shut_sim > 0.5);
    results.sim_time_s(k)         = t_sim_elapsed;
    results.sim_ok(k)             = 1;
    results.n_faults(k)   = sum(diff(sev_sim > 0) > 0);
    results.campaign{k}   = camp;

    if VERBOSE
        fprintf('  V RMSE=%6.1f mV | SoC RMSE=%5.2f%% | T RMSE=%5.2f°C | sev_max=%.0f | t_sim=%.1fs\n', ...
            rmseV, rmseSoC, rmseT, max(sev_sim), t_sim_elapsed);
    end

    % --- Per-trip plot ---
    if SAVE_PLOTS
        is_bal_trip = strcmp(tid, 'TripB04');
        nRows = 2 + is_bal_trip;
        fig = figure('Position', [50 50 1500 nRows*300], 'Visible', 'off');

        % Pack voltage
        subplot(nRows, 2, 1);
        plot(t_sim, V_meas_i, 'k', t_sim, V_sim, 'r--', 'LineWidth', 0.8);
        ylabel('V_{pack} [V]');
        title(sprintf('Pack Voltage | RMSE = %.1f mV | Bias = %+.1f mV', rmseV, biasV));
        legend('Measured','BMS','Location','best'); grid on;

        % SoC
        subplot(nRows, 2, 2);
        plot(t_sim, SoC_meas_i, 'k', t_sim, SoC_sim, 'r--', 'LineWidth', 0.8);
        ylabel('SoC [%]');
        title(sprintf('State of Charge | RMSE = %.2f%%', rmseSoC));
        legend('Measured','EKF','Location','best'); grid on;

        % Temperature
        subplot(nRows, 2, 3);
        plot(t_sim, T_meas_i, 'k', 'LineWidth', 0.9); hold on;
        plot(t_sim, T_avg_s, 'r--', 'LineWidth', 0.9);
        plot(t_sim, T_amb_i, ':', 'Color', [0.5 0.5 0.5], 'LineWidth', 0.8);
        plot(t_sim, T_cool_sim, 'b--', 'LineWidth', 0.8);
        ylabel('Temperature [°C]'); xlabel('Time [s]');
        title(sprintf('Temperature | RMSE = %.2f °C | Bias = %+.2f °C', rmseT, biasT));
        legend('T_{pack} meas','T_{pack} sim','T_{amb}','T_{cool}','Location','best'); grid on;

        % Fault severity (FSM output)
        subplot(nRows, 2, 4);
        stairs(t_sim, sev_sim, 'k', 'LineWidth', 1.2);
        ylabel('Severity'); xlabel('Time [s]');
        ylim([-0.3 3.5]); yticks(0:3);
        yticklabels({'OK','Warn','Derate','Shut'});
        title(sprintf('BMS Fault Severity | max = %d', max(sev_sim)));
        grid on;

        % Balancing subplot (TripB04 only) - direct enable_bal_8 from DiagOutputBus
        if is_bal_trip
            subplot(nRows, 2, [5 6]);
            hold on;
            for m = 1:8
                stairs(t_sim, enable_data(:,m) + (m-1)*1.5, 'k', 'LineWidth', 0.9);
            end
            yticks(0:1.5:(7*1.5));
            yticklabels(arrayfun(@(m) sprintf('M%d', m), 1:8, 'UniformOutput', false));
            ylim([-0.3  8*1.5]);
            xlabel('Time [s]');
            n_bal_mods = sum(any(enable_data > 0.5, 1));
            title(sprintf('enable\_bal\_8  |  %d/8 modules  |  %.1f%% trip time', ...
                n_bal_mods, bal_active_frac));
            grid on;
        end

        sgtitle(sprintf('MIL: %s  (Camp %s | SoC_0=%.1f%% | T_0=%.1f°C)', ...
            tid, camp, soc0, T0), 'FontWeight', 'bold');
        saveas(fig, fullfile(plotDir, sprintf('val_mil_%s.png', tid)));
        if CLOSE_FIGS, close(fig); end
    end
end

%% Save results CSV
writetable(results, fullfile(milDataDir, 'mil_validation_results.csv'));
fprintf('\nResults saved to mil_validation_results.csv\n');

%% Summary
valid = results.sim_ok == 1;
res   = results(valid, :);

fprintf('\n===  MIL VALIDATION SUMMARY  ===\n');
fprintf('Trips: %d / %d passed\n\n', sum(valid), nTrips);

[~, iv] = max(res.rmse_V_mV);
fprintf('V_pack RMSE [mV]:  median=%6.1f  mean=%6.1f  max=%6.1f (%s)\n', ...
    median(res.rmse_V_mV), mean(res.rmse_V_mV), res.rmse_V_mV(iv), res.trip_id{iv});
fprintf('  < 500 mV: %d/%d  |  < 1000 mV: %d/%d\n\n', ...
    sum(res.rmse_V_mV < 500), height(res), sum(res.rmse_V_mV < 1000), height(res));

[~, is] = max(res.rmse_SoC_pct);
fprintf('SoC RMSE [%%]:      median=%6.2f  mean=%6.2f  max=%6.2f (%s)\n\n', ...
    median(res.rmse_SoC_pct), mean(res.rmse_SoC_pct), res.rmse_SoC_pct(is), res.trip_id{is});

[~, it] = max(res.rmse_T_C);
fprintf('T_pack RMSE [°C]:   median=%6.2f  mean=%6.2f  max=%6.2f (%s)\n\n', ...
    median(res.rmse_T_C), mean(res.rmse_T_C), res.rmse_T_C(it), res.trip_id{it});

fprintf('SoH:  mean=%.4f  range=[%.4f, %.4f]\n\n', ...
    mean(res.SoH_final), min(res.SoH_final), max(res.SoH_final));

B04 = find(strcmp(res.trip_id, 'TripB04'), 1);
if ~isempty(B04)
    fprintf('Balancing (TripB04): %.1f%% of trip time\n\n', res.bal_active_pct(B04));
end

fprintf('Faults: %d trips sev > 0  |  %d shutdowns\n\n', ...
    sum(res.max_severity > 0), sum(res.shutdown_triggered > 0));

% SoH trend plot
if SAVE_PLOTS
    fig_soh = figure('Position', [50 50 900 400], 'Visible', 'off');
    clr = zeros(height(res), 3);
    for i = 1:height(res)
        if strcmp(res.campaign{i}, 'A'), clr(i,:) = [0.2 0.5 0.8];
        else,                           clr(i,:) = [0.9 0.3 0.1]; end
    end
    scatter(1:height(res), res.SoH_final, 40, clr, 'filled'); hold on;
    plot(1:height(res), res.SoH_final, '-', 'Color', [0.6 0.6 0.6], 'LineWidth', 0.5);
    ylabel('SoH'); xlabel('Trip index');
    title('SoH per trip  (blue = campaign A, red = B)'); grid on;
    saveas(fig_soh, fullfile(plotDir, 'soh_trend.png'));
    if CLOSE_FIGS, close(fig_soh); end
end

for c = {'A','B'}
    mask = strcmp(res.campaign, c{1});
    if ~any(mask), continue; end
    rc = res(mask, :);
    fprintf('Campaign %s (%d trips):\n', c{1}, height(rc));
    fprintf('  V RMSE:   median=%.1f mV  mean=%.1f mV  bias=%+.1f mV\n', ...
        median(rc.rmse_V_mV), mean(rc.rmse_V_mV), mean(rc.bias_V_mV));
    fprintf('  SoC RMSE: median=%.2f%%  mean=%.2f%%\n', ...
        median(rc.rmse_SoC_pct), mean(rc.rmse_SoC_pct));
    fprintf('  T RMSE:   median=%.2f°C  mean=%.2f°C\n', ...
        median(rc.rmse_T_C), mean(rc.rmse_T_C));
    fprintf('  T_init: [%.1f, %.1f] °C  |  SoC_init: [%.1f, %.1f]%%\n\n', ...
        min(rc.T_init_C), max(rc.T_init_C), min(rc.SoC_init_pct), max(rc.SoC_init_pct));
end

fprintf('Sim speed: mean=%.1f s/trip  total=%.1f min\n', ...
    mean(res.sim_time_s), sum(res.sim_time_s)/60);
fprintf('=================================\n\n');

if exist('TRIP_ID', 'var'), clear TRIP_ID; end
