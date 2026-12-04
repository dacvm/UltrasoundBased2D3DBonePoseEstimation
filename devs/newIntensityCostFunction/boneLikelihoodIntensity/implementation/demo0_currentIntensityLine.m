% DEMO0_CURRENTINTENSITYLINE The baseline: how the current intensityLine cost behaves on m05.
%
% What this demo shows:
%   The new cost has to do better than the current intensity cost,
%   intensityLine, so this demo records that baseline on the same data and
%   the same slices that the later stages use. intensityLine blurs each
%   image with a 2D Gaussian (sigma 1.5-5 mm) and reads the blurred
%   brightness / 255 along the predicted bone line. Two weaknesses are
%   expected, and the new cost is designed against both:
%     1. The blur that gives the cost its reach also flattens the echo: the
%        bone peak of the blurred image is only a small part of 255.
%     2. So the cost changes very little when the bone moves: the valley
%        around the marker pose is shallow.
%
% What you get:
%   - Figure 1: a depth profile through the bone echo, raw and blurred,
%     divided by 255 as the cost does. The blurred peaks show how little of
%     the 0-1 range the cost uses.
%   - Figure 2: cost slices +-10 mm and +-10 deg around the marker pose,
%     one curve per blur width. The dashed lines show where the coarse start
%     pose lies along each axis (about 10 mm and 10 deg away in total).
%   - In the Command Window: the cost at the marker pose and at the coarse
%     start pose. Their difference is how much the cost "prefers" the
%     right pose over the start; the larger, the stronger the pull.
%
% Runtime: about 2 minutes on 6 workers (3 x 126 cost evaluations).
% Before running: run makeIntensityBoneLikelihoodDevSetup.m once.

clear; clc; close all;

%% SETTINGS

% Blur widths of the current cost, covering the range used in its sweeps.
smoothingSigmasMm = [1.5 3 5];

% Slice ranges around the marker pose. Ten millimetres and ten degrees
% reach out to the coarse start pose; 21 points give 1 mm / 1 deg steps.
translationRangeMm = 10;
rotationRangeDeg   = 10;
pointsPerSlice     = 21;

% The image and column for the depth profile: the column under the middle
% sample point of this plane's predicted line.
planeToShow = 11;

%% LOAD THE DEV SETUP

% Paths are resolved from this file, so the demo runs from any folder.
implementationFolder = fileparts(mfilename('fullpath'));
projectRoot          = fileparts(fileparts(fileparts(fileparts(implementationFolder))));
addpath(genpath(fullfile(projectRoot, 'functions')));
addpath(fullfile(implementationFolder, 'functions'));

setup  = load(fullfile(projectRoot, 'output', 'devs', 'intensityBoneLikelihood', 'devSetup_T.mat'));
config = setup.config;

% Pose zero becomes the marker pose, so the slices are centred on it. The
% coarse start pose, written as a pose vector around that centre, tells
% where the optimizer would actually start.
data = recentreDataOnPose(setup.data, setup.T_CT_ref_marker);
startPoseVector = TMatrixToStateVector(setup.data.T_CT_ref_initial, data.T_CT_ref_initial, data.pivotPointRef);
startOffsets    = [startPoseVector(1:3); rad2deg(startPoseVector(4:6))];

%% FIGURE 1: HOW MUCH OF THE ECHO SURVIVES THE BLUR

% Find the depth profile under the middle of the predicted bone line, at
% the marker pose, so it passes through the bone echo.
plane          = data.imagePlanesRef(planeToShow);
poseEvaluation = computeProbeFacingPixelsForPose(data.boneMeshCT, data.imagePlanesRef, data.T_CT_ref_initial, config);
sampleUV       = sampleProbeFacingSegments(poseEvaluation(planeToShow), config.cost.parameters.sampleSpacingMm);
middlePointUV  = sampleUV(round(end / 2), :);
pixelWidthMm   = plane.W / plane.nCols;
pixelHeightMm  = plane.H / plane.nRows;
profileColumn  = round(middlePointUV(1) / pixelWidthMm + 0.5);
depthAxisMm    = ((1:plane.nRows) - 0.5) * pixelHeightMm;

% The raw profile is drawn first, then the same column of each blurred
% image. All are divided by 255, exactly as the cost reads them.
figure('Name', 'Echo before and after the blur', 'Color', 'w');
plot(depthAxisMm, double(plane.image(profileColumn, :)) / 255, 'Color', [0.6 0.6 0.6]);
hold on;
profileLabels = {'raw image'};
for sigmaMm = smoothingSigmasMm
    blurredImage = smoothUltrasoundImages(plane, sigmaMm);
    plot(depthAxisMm, blurredImage{1}(profileColumn, :) / 255, 'LineWidth', 1.5);
    profileLabels{end + 1} = sprintf('blurred, sigma = %.1f mm (peak %.2f)', ...
        sigmaMm, max(blurredImage{1}(profileColumn, :)) / 255); %#ok<SAGROW>
end

% The predicted bone depth marks where the cost reads this column.
xline(middlePointUV(2), '--k', 'predicted bone line');
hold off;
grid on;
xlabel('depth v (mm)');
ylabel('brightness / 255 (what intensityLine reads)');
legend(profileLabels, 'Location', 'northeast');
title(sprintf('Plane %d, column %d: the blur keeps only a small part of the echo', planeToShow, profileColumn));

%% FIGURE 2: COST SLICES AROUND THE MARKER POSE

% One set of slices per blur width. Each width needs its own blurred
% images, which preparation would normally make once per hyperparameter
% combination; here the demo makes them itself.
slicesPerSigma   = cell(1, numel(smoothingSigmasMm));
curveLabels      = cell(1, numel(smoothingSigmasMm));
costAtMarkerPose = zeros(1, numel(smoothingSigmasMm));
costAtStartPose  = zeros(1, numel(smoothingSigmasMm));

for sigmaIndex = 1:numel(smoothingSigmasMm)
    sigmaMm = smoothingSigmasMm(sigmaIndex);
    fprintf('Slicing intensityLine with sigma = %.1f mm ...\n', sigmaMm);

    % Give the cost the blurred images and the matching setting, as a run
    % with this hyperparameter value would.
    sigmaData   = data;
    sigmaConfig = config;
    sigmaData.extra.intensityLine.smoothedImages          = smoothUltrasoundImages(data.imagePlanesRef, sigmaMm);
    sigmaConfig.cost.parameters.intensitySmoothingSigmaMm = sigmaMm;

    % The cost is called directly, exactly as the dispatcher would call it.
    costFunction = @(poseVector) cost_intensityLine(poseVector, sigmaData, sigmaConfig);
    slicesPerSigma{sigmaIndex} = computeCostSlices(costFunction, translationRangeMm, rotationRangeDeg, pointsPerSlice);

    % The two poses that matter most: where the bone really is, and where
    % a run would start.
    costAtMarkerPose(sigmaIndex) = costFunction(zeros(6, 1));
    costAtStartPose(sigmaIndex)  = costFunction(startPoseVector);
    curveLabels{sigmaIndex} = sprintf('sigma = %.1f mm', sigmaMm);
end

plotCostSlices(slicesPerSigma, curveLabels, ...
    'Stage 0 baseline: intensityLine around the marker pose (dashed: coarse start pose)', startOffsets);

%% PRINT THE BASELINE NUMBERS

% The difference start minus marker is the total improvement the cost
% offers between the start and the answer: the baseline that the new cost
% is compared against in Stage 3.
fprintf('\n%-18s %14s %14s %14s\n', 'intensityLine', 'cost at marker', 'cost at start', 'start - marker');
for sigmaIndex = 1:numel(smoothingSigmasMm)
    fprintf('%-18s %14.4f %14.4f %14.4f\n', curveLabels{sigmaIndex}, ...
        costAtMarkerPose(sigmaIndex), costAtStartPose(sigmaIndex), ...
        costAtStartPose(sigmaIndex) - costAtMarkerPose(sigmaIndex));
end
