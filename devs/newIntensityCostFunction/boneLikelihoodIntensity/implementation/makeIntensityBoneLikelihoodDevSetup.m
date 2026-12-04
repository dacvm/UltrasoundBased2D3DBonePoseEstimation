% MAKEINTENSITYBONELIKELIHOODDEVSETUP Prepare the m05 data once for every intensityBoneLikelihood demo.
%
% What this script is for:
%   Every demo in this folder starts from the same prepared optimization
%   data: the "data" struct that the optimizer and the cost functions
%   receive. Preparing it takes a while (loading, checks, search trees), so
%   this script does it once and saves the result. The demos then load the
%   saved file instead of preparing the data themselves.
%
% How the data is prepared:
%   Exactly as an optimization run does, through
%   prepareBonePoseOptimizationInputs, with the tracked intensityLine
%   template config (m05 inputs from data/processed). The new cost model is
%   not registered in the framework yet, so the config of an existing
%   intensity-only model is used for preparation; the demos set their own
%   cost settings afterwards.
%   The bone-surface file is removed from the config before preparing, so
%   the data holds no segmentation output at all. The new cost must use the
%   image intensity only, and this makes that impossible to break by
%   accident.
%
% What it writes (git-ignored, under output/ as CLAUDE.md asks):
%   output/devs/intensityBoneLikelihood/devSetup_<bone>.mat with
%     data            - Prepared data without data.extra. The demos build
%                       the bone-likelihood maps themselves, because the
%                       maps depend on settings the demos vary.
%     config          - The run config used to prepare it.
%     T_CT_ref_marker - The marker-based bone pose (validationData
%                       .groundTruthBonePose.T_CT_ref). Used only as the
%                       centre of cost slices; it is never passed to a cost.
%     snapshotSources - Where each image came from (probe placement), in the
%                       same order as data.imagePlanesRef.
%
% When to run it:
%   Once before the first demo, and again after a change to
%   prepareBonePoseOptimizationInputs or to the template inputs.
%   Only the tibia ('T') works for now: the m05 femur has no coarse
%   registration, which preparation needs as the start pose.
%
% Run it from any folder; all paths are resolved from this script.

clear; clc;

%% SETTINGS

% The bone whose images are prepared. 'F' needs a coarse registration of
% the femur first.
boneCode = 'T';

%% FIND THE PROJECT, THE FRAMEWORK FUNCTIONS AND THE CONFIG

% This script lives in devs/newIntensityCostFunction/boneLikelihoodIntensity/
% implementation/, four folders below the project root. The framework
% functions are needed for preparation itself.
implementationFolder = fileparts(mfilename('fullpath'));
projectRoot          = fileparts(fileparts(fileparts(fileparts(implementationFolder))));
addpath(genpath(fullfile(projectRoot, 'functions')));

% The tracked template, not a personal .local.json copy, so everyone who
% makes the setup gets the same inputs.
configPath = fullfile(projectRoot, 'config', 'optconfig_oneSweep_intensityLine.json');

%% BUILD THE RUN CONFIG

% Go through the same three config steps as an optimization run: read and
% check the JSON, plan the runs, and make the config of the first run.
experimentSpec = createBonePoseOptimizationExperimentConfig(configPath);
experimentPlan = createBonePoseOptimizationExperimentPlan(experimentSpec);
config = createBonePoseOptimizationRunConfig( ...
    experimentSpec, experimentPlan.combinations(1, :), experimentPlan.runs.seed(1));

% Select the bone, and drop the bone-surface file so that preparation loads
% no segmentation output: an empty name makes it skip that file.
config.input.bone               = boneCode;
config.input.boneSurfaceMatFile = '';

%% PREPARE THE DATA EXACTLY AS AN OPTIMIZATION DOES

fprintf('Preparing bone %s (takes a minute) ...\n', boneCode);
[data, validationData] = prepareBonePoseOptimizationInputs(config);

% data.extra holds helpers of other cost models (P-IMLOP PD-tree, ICP
% KD-tree, the intensityLine blurred images). None of them is needed here,
% and the blurred images alone would add about 80 MB to the file.
data = rmfield(data, 'extra');

% The marker pose is kept as a reference point for slices and plots. It
% travels next to data, never inside it, so no cost can read it.
T_CT_ref_marker = validationData.groundTruthBonePose.T_CT_ref;
snapshotSources = validationData.snapshotSources;

%% SAVE THE DEV SETUP

% Generated files go to output/, which git ignores.
outputFolder = fullfile(projectRoot, 'output', 'devs', 'intensityBoneLikelihood');
if ~isfolder(outputFolder)
    mkdir(outputFolder);
end

setupFilePath = fullfile(outputFolder, sprintf('devSetup_%s.mat', boneCode));
save(setupFilePath, 'data', 'config', 'T_CT_ref_marker', 'snapshotSources');

% A short summary confirms what was prepared, including how far the coarse
% start pose is from the marker pose: the distance the cost has to pull
% the bone in a real run.
startOffset = TMatrixToStateVector(data.T_CT_ref_initial, T_CT_ref_marker, ...
    mean(applyRigidTransform(data.boneMeshCT.Points, T_CT_ref_marker), 1).');
fprintf('Saved %s\n', setupFilePath);
fprintf('  %d images, %d mesh vertices, bone %s.\n', ...
    numel(data.imagePlanesRef), size(data.boneMeshCT.Points, 1), data.boneName);
fprintf('  Coarse start pose vs marker pose: %.1f mm shift, %.1f deg turn.\n', ...
    norm(startOffset(1:3)), rad2deg(norm(startOffset(4:6))));
