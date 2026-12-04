% DEMO1_REFLECTIONSCORE Stage 1: the reflection score R, from one column to all images.
%
% What this demo shows:
%   R is the first part of the bone-likelihood map. It answers "is this
%   pixel bright like a bone echo?" in three steps per image:
%     1. measure the background level b (median) and the echo peak level p
%        (99.9th percentile) of the image;
%     2. average the image along depth only, with a Gaussian sized to the
%        measured bone echo thickness h = 0.4 mm (sigma_d of about 0.16 mm,
%        about 3 rows on m05);
%     3. rescale from b (score 0) to p (score 1) and clip to [0, 1].
%   Because h is small on this probe, R stays close to the rescaled
%   brightness: bright lines near the bone (layer lines above it, trailing
%   echoes below it) get a high R too. Telling them apart is the job of the
%   nothing-below score S (Stage 2). On m05 the background is black, so
%   b = 0 in every image.
%
% What you get:
%   - Figure 1: one depth profile through the bone: the raw brightness, its
%     depth average, the levels b and p, and the resulting R.
%   - Figure 2: one image next to its R, with the predicted bone line at
%     the marker pose.
%   - Figure 3: R of all images, to check that the rescale behaves the same
%     in every image.
%   - In the Command Window: b and p of every image.
%
% Before running: run makeIntensityBoneLikelihoodDevSetup.m once.

clear; clc; close all;

%% SETTINGS

% The image and column for figures 1 and 2: the column under the middle
% sample point of this plane's predicted line.
planeToShow = 11;

%% LOAD THE DEV SETUP

% Paths are resolved from this file, so the demo runs from any folder.
implementationFolder = fileparts(mfilename('fullpath'));
projectRoot          = fileparts(fileparts(fileparts(fileparts(implementationFolder))));
addpath(genpath(fullfile(projectRoot, 'functions')));
addpath(fullfile(implementationFolder, 'functions'));

% The decided settings of the map (h, percentile of p) come from the dev
% functions, so they are read once those are on the path.
settings = defaultBoneLikelihoodSettings();

% The prepared m05 tibia data and the marker pose, made once by the setup maker.
setup  = load(fullfile(projectRoot, 'output', 'devs', 'intensityBoneLikelihood', 'devSetup_T.mat'));
data   = setup.data;
config = setup.config;

%% COMPUTE R FOR EVERY IMAGE

% This is the step preparation will run once per image. It uses only the
% images; the pose and the segmentation play no part.
maps = computeBoneLikelihoodMaps(data.imagePlanesRef, settings);

% b and p set the scale of R, so they are worth a look per image: a
% placement with a much lower p (a weaker echo) would give all its pixels
% a higher R.
fprintf('%-5s %-15s %12s %12s\n', 'plane', 'placement', 'b (median)', 'p (99.9%)');
for planeIndex = 1:numel(maps)
    fprintf('%-5d %-15s %12.1f %12.1f\n', planeIndex, setup.snapshotSources(planeIndex).groupName, ...
        maps(planeIndex).backgroundLevel, maps(planeIndex).echoPeakLevel);
end

%% FIND THE PREDICTED BONE LINE ON THE CHOSEN IMAGE

% The line at the marker pose shows where the bone should be, so the
% column through its middle crosses the bone echo.
poseEvaluation = computeProbeFacingPixelsForPose(data.boneMeshCT, data.imagePlanesRef, setup.T_CT_ref_marker, config);
sampleUV       = sampleProbeFacingSegments(poseEvaluation(planeToShow), config.cost.parameters.sampleSpacingMm);

% Pixel centres in mm let the images, the line and the profile share one
% scale. The stored images are [column, row].
plane         = data.imagePlanesRef(planeToShow);
planeMaps     = maps(planeToShow);
pixelWidthMm  = plane.W / plane.nCols;
pixelHeightMm = plane.H / plane.nRows;
uAxisMm       = ((1:plane.nCols) - 0.5) * pixelWidthMm;
vAxisMm       = ((1:plane.nRows) - 0.5) * pixelHeightMm;
profileColumn = round(sampleUV(round(end / 2), 1) / pixelWidthMm + 0.5);

% The depth average is recomputed here only to draw it; it is the same
% step computeBoneLikelihoodMaps runs inside.
depthSigmaMm       = settings.boneEchoThicknessMm / sqrt(2 * pi);
depthAveragedImage = blurImageWithGaussian(plane.image, 0, depthSigmaMm / pixelHeightMm);

%% FIGURE 1: ONE COLUMN

% The left panel shows the whole depth, so the layer lines above the bone
% are visible too; the right panel zooms into the echo, where the effect of
% the depth average and the clipping can be seen row by row.
[~, echoPeakRow] = max(depthAveragedImage(profileColumn, :));
zoomRangeMm      = vAxisMm(echoPeakRow) + [-3 3];

figure('Name', 'Reflection score: one column', 'Color', 'w');
columnLayout = tiledlayout(1, 2, 'TileSpacing', 'compact');
for zoomed = [false true]
    nexttile;

    % Brightness on the left axis: raw, depth-averaged, and the two levels
    % that map to R = 0 and R = 1.
    yyaxis left;
    plot(vAxisMm, double(plane.image(profileColumn, :)), '-', 'Color', [0.7 0.7 0.7]);
    hold on;
    plot(vAxisMm, depthAveragedImage(profileColumn, :), 'b-', 'LineWidth', 1.2);
    yline(planeMaps.backgroundLevel, 'b:', 'b');
    yline(planeMaps.echoPeakLevel, 'b--', 'p');
    hold off;
    ylim([0 260]);
    ylabel('brightness (0-255)');

    % R on the right axis, on its own 0-1 scale.
    yyaxis right;
    plot(vAxisMm, planeMaps.reflectionScore(profileColumn, :), '-', 'LineWidth', 1.5);
    ylim([0 1.04]);
    ylabel('reflection score R');

    % Axis range and labels: the full depth or the zoom around the echo.
    grid on;
    xlabel('depth v (mm)');
    if zoomed
        xlim(zoomRangeMm);
        title('Zoom on the bone echo');
    else
        title(sprintf('Plane %d, column %d: full depth', planeToShow, profileColumn));
    end
end
legend({'raw image', 'depth average', '', '', 'R'}, 'Location', 'northeast');
title(columnLayout, sprintf('Stage 1: R = clip((depth average - b) / (p - b)), h = %.1f mm', settings.boneEchoThicknessMm));

%% FIGURE 2: ONE IMAGE

% The raw image and R side by side, with the predicted line on both. R
% keeps the bone echo and also the bright layer lines above it: brightness
% alone cannot tell them apart.
figure('Name', 'Reflection score: one image', 'Color', 'w');
imageLayout = tiledlayout(1, 2, 'TileSpacing', 'compact');
panelImages = {double(plane.image) / 255, planeMaps.reflectionScore};
panelTitles = {'Raw image / 255', 'Reflection score R'};
for panelIndex = 1:2
    nexttile;
    imagesc(uAxisMm, vAxisMm, panelImages{panelIndex}.', [0 1]);
    colormap(gca, gray);
    axis image;
    hold on;
    plot(sampleUV(:, 1), sampleUV(:, 2), 'c.', 'MarkerSize', 2);
    hold off;
    colorbar;
    xlabel('u (mm)');
    ylabel('depth v (mm)');
    title(panelTitles{panelIndex});
end
title(imageLayout, sprintf('Plane %d (%s), predicted bone line at the marker pose in cyan', ...
    planeToShow, setup.snapshotSources(planeToShow).groupName), 'Interpreter', 'none');

%% FIGURE 3: ALL IMAGES

% A small R for every image, in plane order (5 per probe placement), to
% check that the bone echo reaches about 1 in each one and that the
% background stays at 0.
figure('Name', 'Reflection score: all images', 'Color', 'w');
allLayout = tiledlayout(3, 5, 'TileSpacing', 'tight', 'Padding', 'compact');
for planeIndex = 1:numel(maps)
    nexttile;
    currentPlane = data.imagePlanesRef(planeIndex);
    imagesc([0 currentPlane.W], [0 currentPlane.H], maps(planeIndex).reflectionScore.', [0 1]);
    colormap(gca, gray);
    axis image off;
    title(sprintf('%d %s', planeIndex, setup.snapshotSources(planeIndex).groupName), ...
        'Interpreter', 'none', 'FontSize', 8);
end
title(allLayout, 'Reflection score R of every image (black 0, white 1)');
