% DEMO3_COSTFUNCTIONCALL Stage 3: call the new cost exactly as an optimization run would.
%
% What this demo shows:
%   The optimizer only ever calls cost(poseVector, data, config). This demo
%   builds the three inputs the way a run does, calls the new cost at the
%   two poses that matter, and puts the result next to intensityLine:
%     1. config: the settings are written as a JSON config would hold them
%        (fixedParameters and lists of hyperparameter candidates), checked
%        by validate_cost_intensityBoneLikelihood, and one combination is
%        put into config.cost.parameters, as createBonePoseOptimizationRunConfig
%        does;
%     2. data: the preparation step adds the maps B_hat
%        (addBoneLikelihoodMapsToData, later part of
%        prepareBonePoseOptimizationInputs);
%     3. poseVector: zero is the coarse start pose, where a run begins; the
%        marker pose is written as a pose vector around it.
%   The model is not registered in the framework yet, so the cost is called
%   directly instead of through bonePoseCostFunction; after the move phase
%   the dispatcher makes exactly this call.
%
% What you get:
%   - In the Command Window: the diagnostics the cost returns, both costs at
%     the start and the marker pose with their difference and the time per
%     evaluation, and the evidence of every plane.
%   - One figure: the evidence of every plane at the start and the marker
%     pose, for both costs.
%
% Before running: run makeIntensityBoneLikelihoodDevSetup.m once.

clear; clc; close all;

%% SETTINGS

% Blur width of the intensityLine baseline (the smallest value of its sweep,
% which gave it the largest start - marker difference in demo 0).
intensityLineSigmaMm = 1.5;

%% LOAD THE DEV SETUP

% Paths are resolved from this file, so the demo runs from any folder.
implementationFolder = fileparts(mfilename('fullpath'));
projectRoot          = fileparts(fileparts(fileparts(fileparts(implementationFolder))));
addpath(genpath(fullfile(projectRoot, 'functions')));
addpath(fullfile(implementationFolder, 'functions'));

% The prepared m05 tibia data and the marker pose, made once by the setup
% maker. Pose zero stays the coarse start pose, as in a real run.
setup = load(fullfile(projectRoot, 'output', 'devs', 'intensityBoneLikelihood', 'devSetup_T.mat'));

%% 1. BUILD THE CONFIG AS A RUN DOES

% The cost settings as a JSON config would hold them: fixed values, and a
% list of candidates for each hyperparameter (here the planned sweeps of
% the reach width and of the incidence exponent). The values come from the
% dev defaults. The first exponent, 0, keeps the plain mean of Stage 3;
% Stage 4 (demo 4) shows what the weighting adds.
defaults = defaultBoneLikelihoodSettings();
fixedParameters = struct( ...
    'sampleSpacingMm',     defaults.sampleSpacingMm, ...
    'boneEchoThicknessMm', defaults.boneEchoThicknessMm, ...
    'echoPeakPercentile',  defaults.echoPeakPercentile, ...
    'belowWindowMinMm',    defaults.belowWindowMinMm);
hyperparameters = struct( ...
    'belowGapMm',    defaults.belowGapMm, ...
    'belowWindowMm', defaults.belowWindowMm, ...
    'reachSigmaMm',  [1.5 3 5], ...
    'incidenceWeightExponent', [0 14 24]);

% The validator checks names and values before anything slow happens, and
% returns both groups in their documented order.
[fixedParameters, hyperparameters] = validate_cost_intensityBoneLikelihood(fixedParameters, hyperparameters);

% A run sees one flat struct: every fixed value, plus one value of each
% hyperparameter. This demo takes the first candidate of each, the first
% combination of the sweep.
costParameters = fixedParameters;
for parameterName = fieldnames(hyperparameters).'
    candidates = hyperparameters.(parameterName{1});
    costParameters.(parameterName{1}) = candidates(1);
end

config = setup.config;
config.cost.model      = 'intensityBoneLikelihood';
config.cost.parameters = costParameters;

%% 2. PREPARE THE DATA AS A RUN DOES

% The maps depend on the settings (g, L and sigma_r), so they are built
% once per combination, before the optimizer starts.
data = addBoneLikelihoodMapsToData(setup.data, config.cost.parameters);

%% 3. CALL THE COST AT THE START AND AT THE MARKER POSE

% Zero is the coarse start pose. The marker pose, written as a correction
% around the start, is where the bone really is (within about 1-1.5 mm).
startPoseVector  = zeros(6, 1);
markerPoseVector = TMatrixToStateVector(setup.T_CT_ref_marker, data.T_CT_ref_initial, data.pivotPointRef);

% The second output holds the diagnostics; their names show what the cost
% returns for inspection and for the evaluation code.
[newCostAtStart,  newDetailsAtStart]  = cost_intensityBoneLikelihood(startPoseVector,  data, config);
[newCostAtMarker, newDetailsAtMarker] = cost_intensityBoneLikelihood(markerPoseVector, data, config);
fprintf('Cost model: %s, settings:\n', config.cost.model);
disp(config.cost.parameters);
fprintf('Diagnostics returned by the cost:\n');
diagnosticNames = fieldnames(newDetailsAtStart);
fprintf('  %s\n', diagnosticNames{:});

% The optimizer calls the cost thousands of times, so its speed matters.
% A few repeated calls give a stable time per evaluation.
tic;
for repeat = 1:5
    cost_intensityBoneLikelihood(startPoseVector, data, config);
end
newSecondsPerCall = toc / 5;

%% THE SAME FOR THE INTENSITYLINE BASELINE

% intensityLine needs its blurred images and its own settings; everything
% else (mesh, planes, start pose) is the same data.
lineConfig = setup.config;
lineConfig.cost.parameters.intensitySmoothingSigmaMm = intensityLineSigmaMm;
lineData   = setup.data;
lineData.extra.intensityLine.smoothedImages = smoothUltrasoundImages(lineData.imagePlanesRef, intensityLineSigmaMm);

[lineCostAtStart,  lineDetailsAtStart]  = cost_intensityLine(startPoseVector,  lineData, lineConfig);
[lineCostAtMarker, lineDetailsAtMarker] = cost_intensityLine(markerPoseVector, lineData, lineConfig);

tic;
for repeat = 1:5
    cost_intensityLine(startPoseVector, lineData, lineConfig);
end
lineSecondsPerCall = toc / 5;

%% PRINT BOTH COSTS SIDE BY SIDE

% start - marker is how much better the marker pose scores than the start:
% the improvement the optimizer can find on its way to the bone. The two
% costs share the 0-1 scale, so the numbers can be compared directly.
fprintf('\n%-34s %10s %10s %16s %12s\n', 'model', 'at start', 'at marker', 'start - marker', 's per call');
fprintf('%-34s %10.4f %10.4f %16.4f %12.2f\n', ...
    sprintf('intensityBoneLikelihood (sigma_r %.1f)', costParameters.reachSigmaMm), ...
    newCostAtStart, newCostAtMarker, newCostAtStart - newCostAtMarker, newSecondsPerCall);
fprintf('%-34s %10.4f %10.4f %16.4f %12.2f\n', ...
    sprintf('intensityLine (sigma %.1f)', intensityLineSigmaMm), ...
    lineCostAtStart, lineCostAtMarker, lineCostAtStart - lineCostAtMarker, lineSecondsPerCall);

% Per plane, the evidence shows which images drive the difference. A plane
% whose evidence is higher at the start than at the marker pose pulls the
% bone the wrong way.
fprintf('\n%-5s %-15s %22s %22s\n', 'plane', 'placement', 'new: start -> marker', 'line: start -> marker');
for planeIndex = 1:numel(data.imagePlanesRef)
    fprintf('%-5d %-15s %10.3f -> %7.3f %10.3f -> %7.3f\n', planeIndex, ...
        setup.snapshotSources(planeIndex).groupName, ...
        newDetailsAtStart.perPlaneEvidence(planeIndex),  newDetailsAtMarker.perPlaneEvidence(planeIndex), ...
        lineDetailsAtStart.perPlaneEvidence(planeIndex), lineDetailsAtMarker.perPlaneEvidence(planeIndex));
end

%% FIGURE: EVIDENCE PER PLANE

% One panel per cost, with the start and marker evidence of each plane as
% a pair of bars. The new cost uses most of the 0-1 range; intensityLine
% stays near the bottom of it.
figure('Name', 'Evidence per plane', 'Color', 'w');
evidenceLayout = tiledlayout(2, 1, 'TileSpacing', 'compact');
panelEvidence = {[newDetailsAtStart.perPlaneEvidence;  newDetailsAtMarker.perPlaneEvidence], ...
                 [lineDetailsAtStart.perPlaneEvidence; lineDetailsAtMarker.perPlaneEvidence]};
panelTitles   = {sprintf('intensityBoneLikelihood (sigma_r = %.1f mm): mean B_hat along the line', costParameters.reachSigmaMm), ...
                 sprintf('intensityLine (sigma = %.1f mm): mean blurred brightness / 255 along the line', intensityLineSigmaMm)};
for panelIndex = 1:2
    nexttile;
    bar(panelEvidence{panelIndex}.');
    grid on;
    ylim([0 1]);
    xticks(1:numel(data.imagePlanesRef));
    xticklabels(strcat(string(1:numel(data.imagePlanesRef)), {' '}, ...
        extractAfter(string({setup.snapshotSources.groupName}), 'tibia_')));
    ylabel('plane evidence');
    legend({'start pose', 'marker pose'}, 'Location', 'northeast');
    title(panelTitles{panelIndex}, 'Interpreter', 'none');
end
title(evidenceLayout, 'Stage 3: evidence per plane at the coarse start and at the marker pose');
