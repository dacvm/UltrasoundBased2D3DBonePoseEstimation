% MAIN_BONEPOSEOPTIMIZATION_ONESWEEP Run and inspect one bone-pose optimization.
%
% What this script is for:
%   This is the entry point for a single, visible optimization run. It
%   estimates the 3D pose of a bone by moving its CT mesh until it fits the
%   tracked ultrasound images, starting from a coarse registration. It uses
%   exactly ONE combination of settings and ONE random seed, and it shows
%   figures before and after the optimization so you can see what happens.
%
%   Use it to try out a cost model or a setting, to debug, or to show the
%   method. To compare many settings unattended, use
%   main_bonePoseOptimization_hyperparamSweep.m instead.
%
% What you get after running it:
%   - Figures of the starting setup: the bone mesh at the coarse pose with
%     the ultrasound planes in 3D, and the mesh/plane intersections drawn
%     on the 2D ultrasound images (one tab per probe placement, 2x3 images).
%   - Command Window output: the bone, number of images, seed, initial
%     cost, the optimization result, and a table of surface RMSE,
%     translation error, rotation error and residual RMSE at the start,
%     best and ground-truth poses.
%   - Figures of the final result: the estimated bone pose together with
%     the ground-truth pose in 3D, and the final intersections on the images.
%   - A figure of the same four metrics for the best pose of every CMA-ES
%     generation, to see how the run reached its result.
%   - In the run folder (inside experiment.outputFolder from the JSON): the
%     CMA-ES log files, oneSweepResult.mat, and every figure as .fig and .png.
%   - Workspace variables to inspect further, mainly data, validationData,
%     initialCost, initialCostDetails, optimizationResult, poseMetricsTable
%     and progressMetrics.
%
% How to use it:
%   1. Run it from the project root (it uses relative paths).
%   2. Pick a config file in configFilePath below. Each one-sweep JSON file
%      fixes one cost model and one value for every setting.
%   3. Run the script, look at the initial figures, wait for CMA-ES, then
%      compare the final figures with the initial ones.

% Start from a clean state so variables or figures from an earlier session
% cannot be confused with the ones made by this run.
clear; clc; close all;

% Make all project functions callable. Everything this script uses lives
% somewhere under functions/, so we add that folder and all its subfolders
% to the MATLAB path once, here at the top.
addpath(genpath('functions'));

%% STEP 1: CREATE THE CONFIGURATION

% Read the JSON file that describes this run. It names the input data, the
% bone, the cost model and its settings, the seed, and the output folder.
% This is your personal copy (ignored by git), so trying new settings never
% changes tracked files. To switch cost model, copy another template over it,
% e.g. optconfig_oneSweep_intensityLine.json, optconfig_oneSweep_ICPLike.json,
% optconfig_oneSweep_intensityICP.json, optconfig_oneSweep_PIMLOP.json, or
% optconfig_oneSweep_intensityPIMLOP.json.
configFilePath = fullfile(pwd, 'config', 'oneSweep.local.json');
if ~isfile(configFilePath)
    error('main_bonePoseOptimization_oneSweep:LocalConfigNotFound', ...
        ['Local config not found: %s\n' ...
         'Copy a template to this name first, e.g. ' ...
         'config/optconfig_oneSweep_PIMLOP.json -> config/oneSweep.local.json'], ...
        configFilePath);
end

% createBonePoseOptimizationExperimentConfig reads the JSON file and checks
% every setting, so mistakes are reported now instead of in the middle of
% the optimization. A one-sweep file uses the same format as a full sweep,
% just with one value per setting and one seed. Reusing the same reader
% means a setting tested here behaves exactly the same in a later sweep.
% Its output, experimentSpec, is what the next two functions build on.
experimentSpec = createBonePoseOptimizationExperimentConfig(configFilePath);

% createBonePoseOptimizationExperimentPlan turns the spec into a table of
% all setting combinations and all runs (combination x seed), each with an
% ID. For a sweep that table is long; here it should have exactly one row.
% We still go through the plan so this script takes the very same path as
% the sweep runner, and so we get that one row in the shape the next
% function expects.
experimentPlan = createBonePoseOptimizationExperimentPlan(experimentSpec);

% This script is meant to show ONE run. If the JSON lists several values
% or seeds, it is really a sweep file, so we stop and say so instead of
% silently picking only the first combination.
if experimentPlan.numberOfCombinations ~= 1 || experimentPlan.numberOfSeeds ~= 1
    error('main_bonePoseOptimization_oneSweep:ExpectedOneRun', ...
          'The one-sweep configuration must define exactly one hyperparameter combination and one seed.');
end

% Take the only combination and the only run from the plan.
combinationRow = experimentPlan.combinations(1, :);
runRow         = experimentPlan.runs(1, :);

% createBonePoseOptimizationRunConfig turns that plan row into a plain
% config for one run: one value per setting, plus the seed. Input
% preparation, the cost function, and the optimizer used below all read
% their settings from this config, so from here on we pass "config" around.
config         = createBonePoseOptimizationRunConfig(experimentSpec, combinationRow, runRow.seed);

% Tell CMA-ES where to write its log files. In a sweep every run gets its
% own folder; here we have one run, so the folder from the JSON is used.
config.optimizer.outputFolder = experimentSpec.experiment.outputFolder;

%% STEP 2: PREPARE THE INPUTS

% prepareBonePoseOptimizationInputs loads all input files for the chosen
% bone and gets them ready for the optimizer: the CT bone mesh, the
% ultrasound image planes in the tracker frame, optional bone-surface
% points, the coarse start pose, search structures such as the P-IMLOP
% PD-tree, and the number of visible bone pixels at the start pose. It also
% checks that all these files belong together.
% We need it because the cost function is evaluated thousands of times and
% must not reload or rebuild any of this; it simply reads it from "data".
% The ground truth goes into a separate struct, validationData, which the
% optimizer never sees. We only use it at the end to show the true pose.
[data, validationData] = prepareBonePoseOptimizationInputs(config);

% The optimizer does not search for the pose directly; it searches for a
% small 6D correction [vx vy vz wx wy wz] on top of the coarse start pose.
% A vector of zeros means "no correction", i.e. exactly the coarse pose,
% which is where we start.
initialPoseVector = zeros(6, 1);

%% STEP 3: INSPECT AND EVALUATE THE INITIAL POSE

% Before optimizing, look at the starting situation. If the start pose or
% the data is badly off, you will see it here and save the wait for CMA-ES.

% displayBonePoseOptimizationScene draws, in 3D, the bone mesh at the given
% pose together with the ultrasound image planes. Here it shows the coarse
% start pose, so you can check that the bone is roughly where the images
% are. It only draws; it does not change data or compute a cost.
displayBonePoseOptimizationScene(data, initialPoseVector, config, 'Initial Bone Pose Optimization Setup');

% displayBonePoseOptimizationIntersections cuts the bone mesh with every
% image plane at the given pose and draws the cut on each 2D ultrasound
% image. If the pose is right, the drawn cut should follow the bright bone
% edge in the image. It computes the cut itself from the start pose, not
% from the saved ground truth, so it shows what the optimizer starts with.
% The images are shown in one tab per probe placement (2x3 images each).
% The placement names come from validationData.snapshotSources; they only
% sort the images into tabs and carry no ground-truth pose information.
displayBonePoseOptimizationIntersections(data, initialPoseVector, config, ...
    'Initial Bone Pose Optimization Intersections', validationData.snapshotSources);

% bonePoseCostFunction scores how well the bone fits the images at a given
% pose (lower is better). It is the same function the optimizer calls for
% every candidate pose; it picks the cost model named in the config. We
% call it once here to get the starting cost, which tells us later how much
% the optimizer improved, and the optimizer also uses it as its reference.
% initialCostDetails holds the per-image breakdown, useful for debugging.
[initialCost, initialCostDetails] = bonePoseCostFunction(initialPoseVector, data, config);

% Print a short summary of what is about to be optimized, so you can check
% the bone, number of images, seed, and starting cost before the long run.
fprintf('Optimizing bone %s with %d ultrasound planes.\n', data.bone, numel(data.imagePlanesRef));
fprintf('One-sweep seed: %d\n', config.optimizer.seed);
fprintf('Initial cost: %.6f\n', initialCost);
fprintf('Loaded %d ground-truth intersections for later validation only.\n', numel(validationData.groundTruthIntersections));

%% STEP 4: RUN CMA-ES OPTIMIZATION

% runBonePoseOptimization runs the CMA-ES optimizer. Starting from the
% coarse pose, it tries many candidate corrections within the search bounds
% from the config, scores each with bonePoseCostFunction, and keeps the
% best one. It returns the best pose vector and cost, the matching
% transforms (e.g. the estimated bone pose in the tracker frame), and the
% raw CMA-ES output. This is the actual estimation step of the script.
optimizationResult = runBonePoseOptimization(initialPoseVector, data, config, initialCost);

% Print the result so the best cost and the stop reason are visible right
% away. The full struct stays in the workspace for closer inspection.
disp(optimizationResult);

% Shut down the parallel pool now that CMA-ES is done. Every worker holds
% its own copy of the data, so a large pool takes most of the RAM, and
% nothing below uses it. Freeing that memory before the metrics and the
% figures keeps the last steps from running out of memory (a 32-worker run
% was once killed while saving its figures).
delete(gcp('nocreate'));

%% STEP 5: MEASURE THE RESULT

% Judge the result with the same four numbers for three poses:
%   - Start:       the coarse registration the optimizer started from.
%   - Best:        the best pose CMA-ES found.
%   - GroundTruth: the true pose. Its three errors are zero by definition;
%                  the row is there for its residual.
% Surface RMSE, translation and rotation error compare with the ground
% truth, so they are valid only if the ground truth is accurate. The
% residual compares with the measured ultrasound points and needs no ground
% truth. If the best pose has a clearly smaller residual than the ground
% truth, the cost prefers a pose that is not the ground truth, and the
% remaining error is not only the optimizer's fault.
groundTruthPoseVector = TMatrixToStateVector(validationData.groundTruthBonePose.T_CT_ref, ...
                                             data.T_CT_ref_initial, data.pivotPointRef);
startMetrics       = calculatePoseAccuracyMetrics(initialPoseVector, data, validationData);
bestMetrics        = calculatePoseAccuracyMetrics(optimizationResult.result.bestPoseVector, data, validationData);
groundTruthMetrics = calculatePoseAccuracyMetrics(groundTruthPoseVector, data, validationData);

poseMetricsTable = struct2table([startMetrics; bestMetrics; groundTruthMetrics], ...
                                'RowNames', {'Start', 'Best', 'GroundTruth'});
disp(poseMetricsTable);

%% STEP 6: DISPLAY THE FINAL ESTIMATE

% Draw the 3D scene again, now at the best pose found by CMA-ES. This time
% we also pass validationData, so the ground-truth bone is drawn next to the
% estimate and you can see directly how close the optimizer got.
displayBonePoseOptimizationScene(data, optimizationResult.result.bestPoseVector, config, ...
    'Final Bone Pose Optimization Result', validationData);

% Draw the cuts on the 2D images again at the best pose. Compare them with
% the initial intersection figure: a good result follows the bone edges in
% the images more closely than the starting pose did.
displayBonePoseOptimizationIntersections(data, optimizationResult.result.bestPoseVector, config, ...
    'Final Bone Pose Optimization Intersections', validationData.snapshotSources);

%% STEP 7: FOLLOW THE METRICS THROUGH THE OPTIMIZATION

% The table above only shows where the run ended. To see how it got there,
% measure the best pose of every CMA-ES generation (read from the CMA-ES log
% in the run folder) and plot the four metrics against the evaluations used.
% This shows, for example, whether the errors were still dropping when the
% budget ran out. The plot also shows the start pose and marks the reported
% best pose at the evaluation where CMA-ES found it (bestever.evals), taking
% both from poseMetricsTable so the plot and the table always agree.
progressMetrics = calculateOptimizationProgressMetrics(optimizationResult.run.runFolder, data, validationData);
plotOptimizationProgressMetrics(progressMetrics, poseMetricsTable, optimizationResult.cmaes.bestever.evals);

%% STEP 8: SAVE THE RESULT AND THE FIGURES

% Save everything needed to look at this run again later without running
% it again: the result, the run config, the ground truth, and both metric
% tables. "data" is not saved because it is large and can be rebuilt from
% config with prepareBonePoseOptimizationInputs. Everything goes into the
% run folder, next to the CMA-ES logs of the same run.
runFolder = optimizationResult.run.runFolder;
save(fullfile(runFolder, 'oneSweepResult.mat'), ...
     'optimizationResult', 'config', 'validationData', 'poseMetricsTable', 'progressMetrics');

% Save every open figure, both as .fig (can be opened and rotated again in
% MATLAB) and as .png (quick to look at).
for figureHandle = findobj('Type', 'figure').'
    saveFigureFiles(figureHandle, runFolder);
end
fprintf('Saved the result and the figures in %s\n', runFolder);


function saveFigureFiles(figureHandle, outputFolder)
%SAVEFIGUREFILES Save one figure as .fig and .png files named after the figure.
% A figure with tabs (the 2D intersection figure) is saved as one .png per
% tab, because a single picture can only show the tab that is on top.
%
% Inputs:
%   figureHandle - Figure to save.
%   outputFolder - Folder to write the files into.

fileBaseName = matlab.lang.makeValidName(figureHandle.Name);
savefig(figureHandle, fullfile(outputFolder, [fileBaseName '.fig']));

placementTabs = findobj(figureHandle, 'Type', 'uitab');
if isempty(placementTabs)
    exportgraphics(figureHandle, fullfile(outputFolder, [fileBaseName '.png']));
    return
end

% Bring each tab to the front before taking its picture, so it is drawn.
tabGroup = placementTabs(1).Parent;
for placementTab = tabGroup.Children.'
    tabGroup.SelectedTab = placementTab;
    drawnow;
    % The tab title is "<placement> (<shown> of <total>)"; the file only needs the placement.
    placementName = extractBefore(placementTab.Title, ' (');
    tabFileName   = [fileBaseName '_' placementName '.png'];
    exportgraphics(placementTab.Children(1), fullfile(outputFolder, tabFileName));
end
end
