% DEMO4_INCIDENCEWEIGHTING Stage 4: weight each sample point by how squarely the beam hits the bone there.
%
% What this demo shows:
%   A bone surface tilted away from the beam sends its echo away from the
%   probe, so it looks dim even at the correct pose. On m05 the echo stays
%   saturated up to about 15 degrees of tilt and is half gone at 17-19
%   degrees. A plain mean along the predicted line mixes these dim, tilted
%   parts with the bright, square-on parts, which blurs the evidence. The
%   cost therefore weights each sample point by w = c^n, where c is the
%   cosine of its tilt (1 = square on):
%       evidence_i = sum(w .* B_hat) / sum(w)       (per plane)
%   n = 0 is the plain mean of Stage 3; n = 14 (default) gives a point
%   tilted 20 degrees about 40% of the weight of a square-on point, and
%   n = 24 about 22%.
%
% What you get:
%   - Figure 1: left, B_hat read along the predicted line of one image at
%     the marker pose, with the weights for n = 14 and 24; right, B_hat at
%     every sample point of every image against its tilt, with the weight
%     curves: the weight falls where the echo fades.
%   - Figure 2: cost slices +-10 mm and +-10 deg around the marker pose for
%     n = 0, 14 and 24 (sigma_r = 1.5 mm). The dashed lines show the coarse
%     start pose.
%   - In the Command Window: per n, the cost at the marker pose and at the
%     start, where the path between them is lowest, and how many sample
%     points still count (effective share, median and worst plane).
%
% What it found on m05 (2026-12-04, sigma_r = 1.5 mm): weighting more
% than doubles how much worse the coarse start scores than the marker pose
% (0.066 at n = 0, 0.164 at n = 14, 0.214 at n = 24), and moves the lowest
% point of the path between them from 60% to 15% of the way (about 1.5 mm
% from the marker pose). The turn about x, nearly flat without weighting,
% gets a clear valley. In the worst plane 75% (n = 14) and 57% (n = 24) of
% the points still count.
%
% Runtime: about 3 minutes on 6 workers (3 x 147 cost evaluations).
% Before running: run makeIntensityBoneLikelihoodDevSetup.m once.

clear; clc; close all;

%% SETTINGS

% Exponents to compare: off (plain mean, Stage 3) and the planned sweep.
weightExponents = [0 14 24];

% Slice ranges around the marker pose, as in demo 3.
translationRangeMm = 10;
rotationRangeDeg   = 10;
pointsPerSlice     = 21;
pointsOnPath       = 21;

% The image for the left panel of figure 1.
planeToShow = 11;

% One colour per nonzero exponent, shared by both panels of figure 1 so a
% weight curve can be followed from one panel to the other.
weightColours = [0.93 0.69 0.13; 0.49 0.18 0.56];

%% LOAD THE DEV SETUP

% Paths are resolved from this file, so the demo runs from any folder.
implementationFolder = fileparts(mfilename('fullpath'));
projectRoot          = fileparts(fileparts(fileparts(fileparts(implementationFolder))));
addpath(genpath(fullfile(projectRoot, 'functions')));
addpath(fullfile(implementationFolder, 'functions'));

% The decided settings come from the dev functions, so they are read once
% those are on the path. The cost settings live in config.cost.parameters,
% where a run would put them.
settings = defaultBoneLikelihoodSettings();

% The prepared m05 tibia data and the marker pose, made once by the setup maker.
setup  = load(fullfile(projectRoot, 'output', 'devs', 'intensityBoneLikelihood', 'devSetup_T.mat'));
config = setup.config;
config.cost.model      = 'intensityBoneLikelihood';
config.cost.parameters = settings;

% Pose zero becomes the marker pose, so the slices are centred on it; the
% coarse start pose is written as a pose vector around it.
data = recentreDataOnPose(setup.data, setup.T_CT_ref_marker);
startPoseVector = TMatrixToStateVector(setup.data.T_CT_ref_initial, data.T_CT_ref_initial, data.pivotPointRef);
startOffsets    = [startPoseVector(1:3); rad2deg(startPoseVector(4:6))];

% The weights act on the sample points, not on the maps, so one set of
% maps serves every exponent.
data = addBoneLikelihoodMapsToData(data, settings);

%% READ THE MAP ALONG THE PREDICTED LINES AT THE MARKER POSE

% One cost call returns, for every plane, the sample points with their
% incidence and the map value read there. The exponent does not change
% these, only how they are averaged.
[~, markerDetails] = cost_intensityBoneLikelihood(zeros(6, 1), data, config);

% All planes pooled, for the right panel: every sample point's tilt and
% the value it read.
allTiltDeg   = acosd(vertcat(markerDetails.perPlaneSampleIncidence{:}));
allMapValues = vertcat(markerDetails.perPlaneSampleMapValue{:});

%% FIGURE 1: WHERE THE WEIGHT GOES

figure('Name', 'Incidence weighting: weights', 'Color', 'w');
weightLayout = tiledlayout(1, 2, 'TileSpacing', 'compact');

% Left: along one predicted line, the value read and the weights. The
% weight drops where the line tilts, which is also where the map is dim.
nexttile;
sampleU = markerDetails.perPlaneSampleUV{planeToShow}(:, 1);
yyaxis left;
plot(sampleU, markerDetails.perPlaneSampleMapValue{planeToShow}, '.', 'MarkerSize', 6);
ylim([0 1.05]);
ylabel('B_hat read at the sample point', 'Interpreter', 'none');
yyaxis right;
hold on;
nonzeroExponents = weightExponents(weightExponents > 0);
for exponentIndex = 1:numel(nonzeroExponents)
    plot(sampleU, markerDetails.perPlaneSampleIncidence{planeToShow} .^ nonzeroExponents(exponentIndex), '.', ...
        'MarkerSize', 6, 'Color', weightColours(exponentIndex, :));
end
hold off;
ylim([0 1.05]);
ylabel('weight c^n');
grid on;
xlabel('u: across the image (mm)');
legend([{'B_hat'}, arrayfun(@(n) sprintf('weight, n = %d', n), nonzeroExponents, 'UniformOutput', false)], ...
    'Location', 'southwest', 'Interpreter', 'none');
title(sprintf('Plane %d (%s) at the marker pose', planeToShow, setup.snapshotSources(planeToShow).groupName), ...
    'Interpreter', 'none');

% Right: all sample points of all images. The median per 2-degree bin
% shows how the value read falls with tilt; the weight curves show how
% strongly each exponent discounts those points.
nexttile;
scatter(allTiltDeg, allMapValues, 3, [0.7 0.7 0.7], 'filled');
hold on;
binEdgesDeg   = 0:2:30;
binCentresDeg = binEdgesDeg(1:end - 1) + 1;
binIndex      = discretize(allTiltDeg, binEdgesDeg);
binMedians    = accumarray(binIndex, allMapValues, [numel(binCentresDeg), 1], @median, NaN);
plot(binCentresDeg, binMedians, 'k-o', 'LineWidth', 1.5);
tiltAxisDeg = linspace(0, 30, 100);
for exponentIndex = 1:numel(nonzeroExponents)
    plot(tiltAxisDeg, cosd(tiltAxisDeg) .^ nonzeroExponents(exponentIndex), '--', ...
        'LineWidth', 1.5, 'Color', weightColours(exponentIndex, :));
end
hold off;
grid on;
ylim([0 1.05]);
xlabel('tilt of the surface at the sample point (deg)');
ylabel('B_hat read / weight', 'Interpreter', 'none');
legend([{'sample points', 'median per 2 deg'}, ...
    arrayfun(@(n) sprintf('weight c^{%d}', n), nonzeroExponents, 'UniformOutput', false)], ...
    'Location', 'southwest');
title('All images: value read against tilt');
title(weightLayout, 'Stage 4: tilted parts of the bone read less, and get less weight');

%% SCORE THE SLICES AND THE PATH FOR EVERY EXPONENT

% The path runs in a straight line in pose-vector space from the marker
% pose (fraction 0) to the coarse start pose (fraction 1).
pathFractions   = linspace(0, 1, pointsOnPath);
pathPoseVectors = startPoseVector * pathFractions;

slicesPerExponent   = cell(1, numel(weightExponents));
pathCostPerExponent = zeros(numel(weightExponents), pointsOnPath);
curveLabels         = arrayfun(@(n) sprintf('n = %d', n), weightExponents, 'UniformOutput', false);
for exponentIndex = 1:numel(weightExponents)
    fprintf('Scoring %s ...\n', curveLabels{exponentIndex});
    exponentConfig = config;
    exponentConfig.cost.parameters.incidenceWeightExponent = weightExponents(exponentIndex);
    costFunction = @(poseVector) cost_intensityBoneLikelihood(poseVector, data, exponentConfig);

    slicesPerExponent{exponentIndex}         = computeCostSlices(costFunction, translationRangeMm, rotationRangeDeg, pointsPerSlice);
    pathCostPerExponent(exponentIndex, :) = evaluateCostAtPoses(costFunction, pathPoseVectors);
end

%% FIGURE 2: SLICES AROUND THE MARKER POSE

plotCostSlices(slicesPerExponent, curveLabels, ...
    sprintf('Stage 4: incidence weighting, sigma_r = %.1f mm (dashed: coarse start pose)', settings.reachSigmaMm), startOffsets);

%% PRINT THE NUMBERS

% For each exponent: the two poses, where the path is lowest (as in demo 3),
% and how many points still count. The effective share of a plane is
% (sum w)^2 / (M sum w^2): 1 when all M points weigh the same, lower when a
% few points carry the weight.
fprintf('\n%-8s %10s %10s %10s %16s %10s %24s\n', 'n', 'marker', 'start', 'start -', 'lowest on path', 'start -', 'effective share of points');
fprintf('%-8s %10s %10s %10s %16s %10s %24s\n', '', 'cost', 'cost', 'marker', 'at fraction', 'lowest', 'median / worst plane');
for exponentIndex = 1:numel(weightExponents)
    pathCost = pathCostPerExponent(exponentIndex, :);
    [lowestCost, lowestIndex] = min(pathCost);

    % The effective share per plane, from the sample points at the marker
    % pose; planes without points are left out.
    effectiveShare = [];
    for planeIndex = find(markerDetails.perPlaneSampleCount > 0)
        sampleWeights  = markerDetails.perPlaneSampleIncidence{planeIndex} .^ weightExponents(exponentIndex);
        effectiveShare(end + 1) = sum(sampleWeights)^2 / (numel(sampleWeights) * sum(sampleWeights.^2)); %#ok<SAGROW>
    end

    fprintf('%-8s %10.4f %10.4f %10.4f %16.2f %10.4f %15.2f / %.2f\n', curveLabels{exponentIndex}, ...
        pathCost(1), pathCost(end), pathCost(end) - pathCost(1), pathFractions(lowestIndex), ...
        pathCost(end) - lowestCost, median(effectiveShare), min(effectiveShare));
end
