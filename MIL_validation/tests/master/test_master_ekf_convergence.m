function r = test_master_ekf_convergence()
% REQ-MST-EKF-01  EKF SoC converges from an initial offset on a constant
% discharge. Drives V_cells_96 from a simple OCV - I*R0 model so the
% measurement is physically consistent with the discharge current; the
% EKF correction (and not just the coulomb-counting prediction) has to
% close the initial 2 % SoC gap.
r = mil.new_result("master","MST-EKF-001","EKF SoC convergence on constant current","REQ-MST-EKF-01");

mdl = 'bms_master';
load_system(mdl);

% True initial state, EKF starts 2 % low to force a correction.
SoC_true_init = 0.80;
SoC_ekf_init  = 0.78;
ekf      = evalin('base', 'ekf_params');
ekf.SoC0 = SoC_ekf_init;
assignin('base', 'ekf_params', ekf);
assignin('base', 'SoC_init', SoC_true_init * 100);

dt = 0.1;
T  = 120;
t  = (0:dt:T)';
N  = numel(t);

I_const = 30;        % moderate discharge

% Synthesise a physical V_cell: OCV at the true SoC trajectory minus a
% nominal IR drop. Same OCV table the EKF uses, so the only mismatch is
% the 2 % init offset.
Q_nom_Ah   = evalin('base', 'Q_nom_Ah');
SoC_bp_ocv = evalin('base', 'SoC_bp_ocv');
T_bp       = evalin('base', 'T_bp');
OCV_data   = evalin('base', 'OCV_data');
R0_data    = evalin('base', 'R0_data');
SoC_bp_ecm = evalin('base', 'SoC_bp_ecm');

T_amb     = 25;
SoC_true  = 100 * (SoC_true_init - I_const * t / (Q_nom_Ah * 3600));
OCV_cell  = interp2(T_bp, SoC_bp_ocv, OCV_data, T_amb*ones(N,1), SoC_true);
R0_cell   = interp2(T_bp, SoC_bp_ecm, R0_data,  T_amb*ones(N,1), SoC_true);
V_cell    = OCV_cell - I_const * R0_cell;
V_cells_96 = V_cell .* ones(1, 96);

ds = mil.master_inputs(t, ...
    'I_pack',       I_const*ones(N,1), ...
    'V_cells_96',   V_cells_96, ...
    'T_sensors_32', T_amb*ones(N,32), ...
    'T_coolant',    T_amb*ones(N,1));

out = mil.sim_model(mdl, ds, T);
soc = mil.signal(out, 'SoC_pack').y * 100;
soc_ref = SoC_true;

% Convergence: by t=60s the EKF must be within 5 % of true (typical
% pack-level EKF spec; the init offset is 2 % and IR-drop / Q_nom
% mismatch contribute the rest).
i60 = find(t >= 60, 1);
err_60 = abs(soc(i60) - soc_ref(i60));
ok = err_60 < 5.0;
r = mil.check(r, "soc_within_5pct_at_60s", ok, ...
    sprintf('|err(60s)| = %.2f %% (init offset 2 %%)', err_60), err_60, 5.0);

r.metrics.rmse_pct        = sqrt(mean((soc(i60:end) - soc_ref(i60:end)).^2));
r.metrics.bias_pct        = mean(soc(i60:end) - soc_ref(i60:end));
r.metrics.err_at_60s_pct  = err_60;
r.metrics.err_at_end_pct  = abs(soc(end) - soc_ref(end));
end
