% DEMO5_RUNFROMCOARSESTART Stage 5: real CMA-ES searches from the coarse start pose.
%
% What this demo shows:
%   Stages 3 and 4 looked at the cost around the marker pose. The real test
%   is whether the optimizer, starting from the coarse start pose (about
%   10 mm and 10 deg away on m05), ends near the bone. This demo runs
%   CMA-ES from the start for every combination of reach width sigma_r and
%   incidence exponent n, with a few seeds each, and runs intensityLine the
%   same way as the baseline. Each result is compared with the marker pose.
%
%   The new cost is not registered in the framework yet, so the searches go
%   through runCMAESWithCost, which makes the same CMA-ES call as
%   runBonePoseOptimization with the dev cost's name. The framework sweeps
%   (more seeds, analysis with /analyze-hyperparamsweep) follow in the move
%   phase.
%
%   The marker pose is the reference here, not the truth: on m05 it has a
%   known depth offset of about 1-1.5 mm. "Distance to the marker pose" is
%   therefore reported, not "error".
%
% What you get:
%   - In the Command Window: one row per run with the best cost, the cost of
%     the marker pose, and the distance of the result to the marker pose
%     (RMS over the mesh vertices, bone-origin shift, rotation angle).
%   - One figure: the distance to the marker pose per combination and seed,
%     against the distance of the start, and how the best cost compares with
%     the cost of the marker pose.
%   - output/devs/intensityBoneLikelihood/stage5_<time>/: one CMA-ES folder
%     per run and results.mat with the table.
%
% Runtime: about 2-3 minutes per run on 6 workers; with the settings below
% (3 x 3 combinations + the baseline, 2 seeds) about 45 minutes.
% Before running: run makeIntensityBoneLikelihoodDevSetup.m once.

clear; clc; close all;

%% SETTINGS

% The combinations of the planned sweep, and the seeds of each.
reachSigmasMm   = [1.5 3 5];
weightExponents = [0 14 24];
seeds           = [1001 1002];

% The baseline: intensityLine with its smallest blur width, the only one
% that scored the start worse than the marker pose (demo 0).
intensityLineSigmaMm = 1.5;

% The search space and budget. Bounds and starting spread as in the
% config templates; population and budget as the framework defaults
% (population 12), with enough evaluations (50 generations) to converge.
optimizerSettings.translationBoundMm     = 10;
optimizerSettings.rotationBoundDeg       = 10;
optimizerSettings.translationSigmaMm     = 3;
optimizerSettings.rotationSigmaDeg       = 3;
optimizerSettings.populationSize         = 12;
optimizerSettings.maxFunctionEvaluations = 600;
optimizerSettings.parforWorkers          = 6;

%% LOAD THE DEV SETUP

% Paths are resolved from this file, so the demo runs from any folder.
implementationFolder = fileparts(mfilename('fullpath'));
projectRoot          = fileparts(fileparts(fileparts(fileparts(implementationFolder))));
addpath(genpath(fullfile(projectRoot, 'functions')));
addpath(fullfile(implementationFolder, 'functions'));

% The decided settings come from the dev functions, so they are read once
% those are on the path.
settings = defaultBoneLikelihoodSettings();

% The prepared m05 tibia data and the marker pose. Pose zero stays the
% coarse start pose, as in a real run.
setup = load(fullfile(projectRoot, 'output', 'devs', 'intensityBoneLikelihood', 'devSetup_T.mat'));
data  = setup.data;

% Every run gets its own folder below one folder for this demo run, so
% the CMA-ES logs of all runs stay together.
outputFolder = fullfile(projectRoot, 'output', 'devs', 'intensityBoneLikelihood', ...
    ['stage5_' char(datetime('now', 'Format', 'yyyyMMdd_HHmmss'))]);
mkdir(outputFolder);

%% DESCRIBE THE MARKER POSE AS THE REFERENCE

% The marker-pose mesh and bone frame are what each result is compared
% with, in the same way the framework compares with its ground truth.
markerMeshRef    = triangulation(data.boneMeshCT.ConnectivityList, ...
    applyRigidTransform(data.boneMeshCT.Points, setup.T_CT_ref_marker));
T_bone_ref_marker = setup.T_CT_ref_marker * data.T_bone_CT;
markerPoseVector  = TMatrixToStateVector(setup.T_CT_ref_marker, data.T_CT_ref_initial, data.pivotPointRef);

% A small helper turns any CT-to-ref pose into the three distances to the
% marker pose, so the start and every result are measured the same way.
distanceToMarker = @(T_CT_ref) [ ...
    calculateSurfaceRmseMm(markerMeshRef, triangulation(data.boneMeshCT.ConnectivityList, ...
        applyRigidTransform(data.boneMeshCT.Points, T_CT_ref))), ...
    calculateTranslationErrorMm(T_bone_ref_marker, T_CT_ref * data.T_bone_CT), ...
    calculateRotationErrorDeg(T_bone_ref_marker, T_CT_ref * data.T_bone_CT)];
startDistance = distanceToMarker(data.T_CT_ref_initial);

%% LIST THE RUNS

% One row per run: which cost, which settings, which seed. The baseline
% rows use NaN for the settings it does not have.
runList = table('Size', [0 4], 'VariableTypes', {'string', 'double', 'double', 'double'}, ...
    'VariableNames', {'model', 'reachSigmaMm', 'weightExponent', 'seed'});
for sigmaMm = reachSigmasMm
    for exponent = weightExponents
        for seed = seeds
            runList(end + 1, :) = {"intensityBoneLikelihood", sigmaMm, exponent, seed}; %#ok<SAGROW>
        end
    end
end
for seed = seeds
    runList(end + 1, :) = {"intensityLine", NaN, NaN, seed}; %#ok<SAGROW>
end

%% RUN EVERY SEARCH

nRuns   = height(runList);
results = runList;
results.bestCost          = nan(nRuns, 1);
results.costAtMarker      = nan(nRuns, 1);
results.surfaceRmseMm     = nan(nRuns, 1);
results.translationMm     = nan(nRuns, 1);
results.rotationDeg       = nan(nRuns, 1);
results.evaluations       = nan(nRuns, 1);
results.stopFlag          = strings(nRuns, 1);
results.bestPoseVector    = nan(nRuns, 6);

for runIndex = 1:nRuns
    currentRun = runList(runIndex, :);

    % Each run needs its cost's data and settings, built as a run with this
    % combination would build them. The maps depend only on sigma_r, so
    % runs that share it would build the same maps; building them again
    % keeps every run self-contained and costs seconds.
    config = setup.config;
    if currentRun.model == "intensityBoneLikelihood"
        costFunctionName = 'cost_intensityBoneLikelihood';
        config.cost.model      = 'intensityBoneLikelihood';
        config.cost.parameters = settings;
        config.cost.parameters.reachSigmaMm            = currentRun.reachSigmaMm;
        config.cost.parameters.incidenceWeightExponent = currentRun.weightExponent;
        runData  = addBoneLikelihoodMapsToData(data, config.cost.parameters);
        runLabel = sprintf('sigmaR%.1f_n%d_seed%d', currentRun.reachSigmaMm, currentRun.weightExponent, currentRun.seed);
    else
        costFunctionName = 'cost_intensityLine';
        config.cost.parameters.intensitySmoothingSigmaMm = intensityLineSigmaMm;
        runData  = data;
        runData.extra.intensityLine.smoothedImages = smoothUltrasoundImages(data.imagePlanesRef, intensityLineSigmaMm);
        runLabel = sprintf('intensityLine_sigma%.1f_seed%d', intensityLineSigmaMm, currentRun.seed);
    end
    fprintf('\n[%d/%d] %s\n', runIndex, nRuns, runLabel);

    % The search itself, from the coarse start pose, in its own folder.
    runSettings      = optimizerSettings;
    runSettings.seed = currentRun.seed;
    runFolder        = fullfile(outputFolder, runLabel);
    mkdir(runFolder);
    runResult = runCMAESWithCost(costFunctionName, runData, config, runSettings, runFolder);

    % The cost of the marker pose tells whether the cost itself prefers the
    % result over the marker pose (best cost lower) or the search stopped
    % short of it (best cost higher).
    costFunction = str2func(costFunctionName);
    results.bestCost(runIndex)          = runResult.bestCost;
    results.costAtMarker(runIndex)      = costFunction(markerPoseVector, runData, config);
    resultDistance                      = distanceToMarker(runResult.T_CT_ref_best);
    results.surfaceRmseMm(runIndex)     = resultDistance(1);
    results.translationMm(runIndex)     = resultDistance(2);
    results.rotationDeg(runIndex)       = resultDistance(3);
    results.evaluations(runIndex)       = runResult.functionEvaluations;
    results.stopFlag(runIndex)          = strjoin(string(runResult.stopFlag), ',');
    results.bestPoseVector(runIndex, :) = runResult.bestPoseVector.';
end

% The table is kept with the run folders, together with what it was
% measured against.
save(fullfile(outputFolder, 'results.mat'), 'results', 'startDistance', 'optimizerSettings', 'settings');

%% PRINT THE RESULTS

% Distances of the start first, as the yardstick for every run.
fprintf('\nStart pose vs marker pose: surface RMS %.2f mm, shift %.2f mm, turn %.2f deg\n', startDistance);
fprintf('\n%-24s %-6s %6s %10s %10s %12s %10s %9s %6s  %s\n', 'model', 'sig_r', 'n', 'seed', ...
    'best cost', 'cost marker', 'surf RMS', 'shift', 'turn', 'stop');
for runIndex = 1:nRuns
    fprintf('%-24s %-6.1f %6d %10d %10.4f %12.4f %8.2f mm %6.2f mm %5.2f deg  %s\n', ...
        results.model(runIndex), results.reachSigmaMm(runIndex), results.weightExponent(runIndex), ...
        results.seed(runIndex), results.bestCost(runIndex), results.costAtMarker(runIndex), ...
        results.surfaceRmseMm(runIndex), results.translationMm(runIndex), results.rotationDeg(runIndex), ...
        results.stopFlag(runIndex));
end

%% FIGURE: WHERE THE SEARCHES END

% One label per combination; the seeds of a combination share a column.
combinationLabels = strings(nRuns, 1);
for runIndex = 1:nRuns
    if results.model(runIndex) == "intensityLine"
        combinationLabels(runIndex) = sprintf("line %.1f", intensityLineSigmaMm);
    else
        combinationLabels(runIndex) = sprintf("%.1f / %d", results.reachSigmaMm(runIndex), results.weightExponent(runIndex));
    end
end
[uniqueLabels, ~, labelIndex] = unique(combinationLabels, 'stable');

figure('Name', 'Stage 5: searches from the coarse start', 'Color', 'w');
resultLayout = tiledlayout(2, 1, 'TileSpacing', 'compact');

% Top: how far each result lies from the marker pose. Below the dashed
% start line means the search moved the bone toward the marker pose.
nexttile;
scatter(labelIndex, results.surfaceRmseMm, 40, 'filled');
yline(startDistance(1), '--k', 'start pose');
grid on;
xlim([0.5 numel(uniqueLabels) + 0.5]);
xticks(1:numel(uniqueLabels));
xticklabels(uniqueLabels);
ylabel('surface RMS to the marker pose (mm)');
title('Distance of the result to the marker pose (one dot per seed)');

% Bottom: best cost minus the cost of the marker pose. Below zero, the
% cost itself prefers the found pose over the marker pose, so a better
% search would not get closer; above zero, the search stopped short.
nexttile;
scatter(labelIndex, results.bestCost - results.costAtMarker, 40, 'filled');
yline(0, '-k');
grid on;
xlim([0.5 numel(uniqueLabels) + 0.5]);
xticks(1:numel(uniqueLabels));
xticklabels(uniqueLabels);
xlabel('sigma_r (mm) / n, or the intensityLine baseline', 'Interpreter', 'none');
ylabel('best cost - cost at marker pose');
title('Below 0: the cost prefers the found pose over the marker pose');
title(resultLayout, 'Stage 5: CMA-ES from the coarse start pose (m05 tibia)');
