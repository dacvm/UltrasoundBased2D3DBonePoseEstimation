% DEMO3_REACH Stage 3: the reach step, and how far each reach width pulls the bone.
%
% What this demo shows:
%   The bone likelihood B (Stage 2) is sharp: high on the bone band, about
%   0 everywhere else. Read directly, a predicted line a few mm off the bone
%   reads 0 at every nearby pose, and the optimizer gets no hint which way
%   to move. The reach step blurs B with a 2D Gaussian of width sigma_r and
%   divides it by its own maximum, so the bone peak is back at 1:
%       B_hat = (G_sigma_r * B) / max(G_sigma_r * B).
%   sigma_r = 0 means no reach step (B_hat = B). A wider sigma_r pulls from
%   further away but blurs the valley. The coarse start pose on m05 lies
%   about 10 mm and 10 deg from the marker pose, so the question is which
%   sigma_r still guides the bone back from there.
%
% What you get:
%   - Figure 1: B_hat on one image for every sigma_r, with the predicted
%     line at the marker pose.
%   - Figure 2: B_hat along one depth profile through the bone for every
%     sigma_r, next to what intensityLine reads there (blurred / 255).
%   - Figure 3: cost slices +-10 mm and +-10 deg around the marker pose, one
%     curve per sigma_r. The dashed lines show where the coarse start pose
%     lies along each axis.
%   - Figure 4: the cost along the straight path from the marker pose to the
%     coarse start pose (all six axes at once). Going downhill from the
%     start (fraction 1) shows where the cost would lead a search.
%   - In the Command Window: per sigma_r, the cost at the marker pose and at
%     the start, their difference, and where the path is lowest.
%
% What it found on m05 (2026-12-04): sigma_r = 1.5 mm gives the deepest
% valleys and is the only width where the start scores clearly worse than
% the marker pose; at 5 mm the start scores better, as with intensityLine.
% For every width the path is lowest 40-70% of the way to the start, and
% the slices are lowest about 2-3 mm off in shift x and 1 mm in shift z:
% the shift along x and the turn about x are weakly constrained by the
% images, and the start error lies mostly along them.
%
% Runtime: about 3 minutes on 6 workers (4 x 147 cost evaluations).
% Before running: run makeIntensityBoneLikelihoodDevSetup.m once.

clear; clc; close all;

%% SETTINGS

% Reach widths to compare: off, and the three values of the planned sweep.
reachSigmasMm = [0 1.5 3 5];

% Slice ranges around the marker pose: out to the coarse start pose, in
% 1 mm / 1 deg steps.
translationRangeMm = 10;
rotationRangeDeg   = 10;
pointsPerSlice     = 21;

% Points on the path from the marker pose (fraction 0) to the start pose
% (fraction 1).
pointsOnPath = 21;

% The image and column for figures 1 and 2.
planeToShow = 11;

%% LOAD THE DEV SETUP

% Paths are resolved from this file, so the demo runs from any folder.
implementationFolder = fileparts(mfilename('fullpath'));
projectRoot          = fileparts(fileparts(fileparts(fileparts(implementationFolder))));
addpath(genpath(fullfile(projectRoot, 'functions')));
addpath(fullfile(implementationFolder, 'functions'));

% The decided settings come from the dev functions, so they are read once
% those are on the path. The cost settings live in config.cost.parameters,
% where a run would put them. This stage studies the reach alone, so the
% incidence weighting of Stage 4 stays off (n = 0: plain mean per plane).
settings = defaultBoneLikelihoodSettings();
settings.incidenceWeightExponent = 0;

% The prepared m05 tibia data and the marker pose, made once by the setup maker.
setup  = load(fullfile(projectRoot, 'output', 'devs', 'intensityBoneLikelihood', 'devSetup_T.mat'));
config = setup.config;
config.cost.model      = 'intensityBoneLikelihood';
config.cost.parameters = settings;

% Pose zero becomes the marker pose, so the slices are centred on it. The
% coarse start pose, written as a pose vector around that centre, tells
% where the optimizer would actually start.
data = recentreDataOnPose(setup.data, setup.T_CT_ref_marker);
startPoseVector = TMatrixToStateVector(setup.data.T_CT_ref_initial, data.T_CT_ref_initial, data.pivotPointRef);
startOffsets    = [startPoseVector(1:3); rad2deg(startPoseVector(4:6))];

%% BUILD B_HAT FOR EVERY REACH WIDTH

% Each reach width is a hyperparameter value, so each gets its own
% prepared data, exactly as a sweep would prepare it once per combination.
% Only B_hat differs between them.
dataPerSigma = cell(1, numel(reachSigmasMm));
for sigmaIndex = 1:numel(reachSigmasMm)
    sigmaSettings              = settings;
    sigmaSettings.reachSigmaMm = reachSigmasMm(sigmaIndex);
    dataPerSigma{sigmaIndex}   = addBoneLikelihoodMapsToData(data, sigmaSettings);
end
curveLabels = arrayfun(@(sigmaMm) sprintf('sigma_r = %.1f mm', sigmaMm), reachSigmasMm, 'UniformOutput', false);

%% FIND THE PREDICTED LINE AND THE COLUMN TO SHOW

% The line at the marker pose shows where the bone should be, so the
% column through its middle crosses the bone echo.
poseEvaluation = computeProbeFacingPixelsForPose(data.boneMeshCT, data.imagePlanesRef, data.T_CT_ref_initial, config);
sampleUV       = sampleProbeFacingSegments(poseEvaluation(planeToShow), settings.sampleSpacingMm);

% Pixel centres in mm let the maps, the line and the profile share one scale.
plane         = data.imagePlanesRef(planeToShow);
pixelWidthMm  = plane.W / plane.nCols;
pixelHeightMm = plane.H / plane.nRows;
uAxisMm       = ((1:plane.nCols) - 0.5) * pixelWidthMm;
vAxisMm       = ((1:plane.nRows) - 0.5) * pixelHeightMm;
profileColumn = round(sampleUV(round(end / 2), 1) / pixelWidthMm + 0.5);

%% FIGURE 1: B_HAT ON ONE IMAGE FOR EVERY REACH WIDTH

% The wider the blur, the further the bone evidence spreads into the
% surroundings, while the rescale keeps its peak at 1.
figure('Name', 'Reach: one image', 'Color', 'w');
imageLayout = tiledlayout(1, numel(reachSigmasMm), 'TileSpacing', 'compact');
for sigmaIndex = 1:numel(reachSigmasMm)
    nexttile;
    reachMap = dataPerSigma{sigmaIndex}.extra.intensityBoneLikelihood.maps{planeToShow};
    imagesc(uAxisMm, vAxisMm, reachMap.', [0 1]);
    colormap(gca, gray);
    axis image;
    hold on;
    plot(sampleUV(:, 1), sampleUV(:, 2), 'c.', 'MarkerSize', 2);
    hold off;
    xlabel('u (mm)');
    ylabel('depth v (mm)');
    title(curveLabels{sigmaIndex}, 'Interpreter', 'none');
end
title(imageLayout, sprintf('B_hat of plane %d, predicted bone line at the marker pose in cyan', planeToShow), ...
    'Interpreter', 'none');

%% FIGURE 2: ONE DEPTH PROFILE, AGAINST INTENSITYLINE

% The same column read by both costs. intensityLine (blurred / 255) peaks
% at a small fraction of 1; B_hat uses the whole 0-1 range at every
% reach width, so the cost has more room to change between poses.
figure('Name', 'Reach: one column', 'Color', 'w');
hold on;
for sigmaIndex = 1:numel(reachSigmasMm)
    reachMap = dataPerSigma{sigmaIndex}.extra.intensityBoneLikelihood.maps{planeToShow};
    plot(vAxisMm, reachMap(profileColumn, :), 'LineWidth', 1.5);
end
blurredImage = smoothUltrasoundImages(plane, 1.5);
plot(vAxisMm, blurredImage{1}(profileColumn, :) / 255, 'k--', 'LineWidth', 1.2);
xline(sampleUV(round(end / 2), 2), ':k', 'predicted bone line');
hold off;
grid on;
xlim(sampleUV(round(end / 2), 2) + [-12 12]);
xlabel('depth v (mm)');
ylabel('value read by the cost');
legend([curveLabels, {'intensityLine, sigma = 1.5 mm (blurred / 255)'}], 'Location', 'northeast', 'Interpreter', 'none');
title(sprintf('Plane %d, column %d: what each cost reads along depth', planeToShow, profileColumn));

%% SCORE THE SLICES AND THE PATH TO THE START POSE

% The path runs in a straight line in pose-vector space from the marker
% pose (fraction 0) to the coarse start pose (fraction 1).
pathFractions   = linspace(0, 1, pointsOnPath);
pathPoseVectors = startPoseVector * pathFractions;

% Both are scored for every reach width. The cost is called directly, as
% the optimizer would call it through the dispatcher.
slicesPerSigma = cell(1, numel(reachSigmasMm));
pathCostPerSigma = zeros(numel(reachSigmasMm), pointsOnPath);
for sigmaIndex = 1:numel(reachSigmasMm)
    fprintf('Scoring %s ...\n', curveLabels{sigmaIndex});
    sigmaConfig = config;
    sigmaConfig.cost.parameters.reachSigmaMm = reachSigmasMm(sigmaIndex);
    costFunction = @(poseVector) cost_intensityBoneLikelihood(poseVector, dataPerSigma{sigmaIndex}, sigmaConfig);

    slicesPerSigma{sigmaIndex}       = computeCostSlices(costFunction, translationRangeMm, rotationRangeDeg, pointsPerSlice);
    pathCostPerSigma(sigmaIndex, :) = evaluateCostAtPoses(costFunction, pathPoseVectors);
end

%% FIGURE 3: SLICES AROUND THE MARKER POSE

plotCostSlices(slicesPerSigma, curveLabels, ...
    'Stage 3: intensityBoneLikelihood around the marker pose (dashed: coarse start pose)', startOffsets);

%% FIGURE 4: THE PATH FROM THE MARKER POSE TO THE START POSE

% Every point of this path moves all six pose values at once, as a real
% start error does. Each curve is drawn as is (not relative), so the cost
% levels of the reach widths can be compared too.
figure('Name', 'Reach: path to the start pose', 'Color', 'w');
plot(pathFractions, pathCostPerSigma, '-o', 'MarkerSize', 3, 'LineWidth', 1.2);
grid on;
xlabel('fraction of the way from the marker pose (0) to the coarse start pose (1)');
ylabel('cost');
legend(curveLabels, 'Location', 'southeast', 'Interpreter', 'none');
title(sprintf('Cost along the straight path to the start pose (%.1f mm, %.1f deg away)', ...
    norm(startPoseVector(1:3)), rad2deg(norm(startPoseVector(4:6)))));

%% PRINT THE NUMBERS

% start - marker is how much better the marker pose scores than the start.
% The lowest point of the path shows where a search from the start would
% head along this line, and start - lowest how strongly it is pulled
% there. A lowest point away from fraction 0 means the cost prefers a pose
% between the start and the marker pose (on m05 the marker pose itself has
% a known depth offset of about 1-1.5 mm).
fprintf('\n%-18s %10s %10s %10s %16s %12s\n', 'reach', 'marker', 'start', 'start -', 'lowest on path', 'start -');
fprintf('%-18s %10s %10s %10s %16s %12s\n', '', 'cost', 'cost', 'marker', 'at fraction', 'lowest');
for sigmaIndex = 1:numel(reachSigmasMm)
    pathCost = pathCostPerSigma(sigmaIndex, :);
    [lowestCost, lowestIndex] = min(pathCost);
    fprintf('%-18s %10.4f %10.4f %10.4f %16.2f %12.4f\n', curveLabels{sigmaIndex}, ...
        pathCost(1), pathCost(end), pathCost(end) - pathCost(1), pathFractions(lowestIndex), pathCost(end) - lowestCost);
end
