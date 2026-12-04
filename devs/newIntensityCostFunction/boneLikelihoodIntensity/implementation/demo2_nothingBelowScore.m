% DEMO2_NOTHINGBELOWSCORE Stage 2: the nothing-below score S, and the bone likelihood B = R .* S.
%
% What this demo shows:
%   Brightness alone (R, Stage 1) cannot tell a bone echo from another
%   bright line. The second clue is what lies below: bone blocks the beam,
%   so the image under a bone surface is dark, while under a layer line
%   the beam goes on and finds more echoes, often the bone itself. S scores
%   that clue for every pixel:
%     - look at a window of L = 6 mm in the same column, starting a gap
%       g = 3 mm below the pixel (the gap skips the bone band and its
%       trailing echoes);
%     - compare the window mean with the tissue level t, the mean of a
%       window that holds exactly one full echo: S = 1 for background
%       below, S = 0 for one full echo or more below.
%   The bone likelihood is B = R .* S: high only where the image is bright
%   AND dark below.
%
% What you get:
%   - Figure 1: one depth profile through the bone with the window of the
%     bone pixel shaded, and R, S and B along the column.
%   - Figure 2: one image as R, S and B, with the predicted bone line at
%     the marker pose: lines with echoes below them fade in B.
%   - Figure 3: B on the same image with a gap of 1 mm against 3 mm: with
%     the small gap, the trailing echoes under the bone fall into its
%     window and the bone itself fades.
%   - Figure 4: B of all images.
%   - In the Command Window: per image, how many bright pixels (R > 0.5)
%     there are and which share of them keeps B > 0.5.
%
% Before running: run makeIntensityBoneLikelihoodDevSetup.m once.

clear; clc; close all;

%% SETTINGS

% The image and column for figures 1-3: the column under the middle sample
% point of this plane's predicted line.
planeToShow = 11;

% The small gap to compare with the decided 3 mm (figure 3).
smallGapMm = 1;

%% LOAD THE DEV SETUP

% Paths are resolved from this file, so the demo runs from any folder.
implementationFolder = fileparts(mfilename('fullpath'));
projectRoot          = fileparts(fileparts(fileparts(fileparts(implementationFolder))));
addpath(genpath(fullfile(projectRoot, 'functions')));
addpath(fullfile(implementationFolder, 'functions'));

% The decided settings (h, p percentile, g = 3, L = 6, L_min = 3) come
% from the dev functions, so they are read once those are on the path.
settings = defaultBoneLikelihoodSettings();

% The prepared m05 tibia data and the marker pose, made once by the setup maker.
setup  = load(fullfile(projectRoot, 'output', 'devs', 'intensityBoneLikelihood', 'devSetup_T.mat'));
data   = setup.data;
config = setup.config;

%% COMPUTE R, S AND B FOR EVERY IMAGE

% The decided gap and the small gap give two sets of maps. Only S depends
% on the gap; R is the same in both.
maps = computeBoneLikelihoodMaps(data.imagePlanesRef, settings);

smallGapSettings            = settings;
smallGapSettings.belowGapMm = smallGapMm;
mapsSmallGap = computeBoneLikelihoodMaps(data.imagePlanesRef(planeToShow), smallGapSettings);

% How much of what R finds bright survives in B, per image. The pixels
% that fade are bright pixels with an echo below them: layer lines, and
% the upper part of stacked echoes.
fprintf('%-5s %-15s %18s %22s\n', 'plane', 'placement', 'pixels with R>0.5', 'share keeping B>0.5');
for planeIndex = 1:numel(maps)
    brightPixels = maps(planeIndex).reflectionScore > 0.5;
    keptPixels   = brightPixels & maps(planeIndex).boneLikelihood > 0.5;
    fprintf('%-5d %-15s %18d %21.0f%%\n', planeIndex, setup.snapshotSources(planeIndex).groupName, ...
        nnz(brightPixels), 100 * nnz(keptPixels) / nnz(brightPixels));
end

%% FIND THE PREDICTED BONE LINE AND THE COLUMN TO SHOW

% The line at the marker pose shows where the bone should be, so the
% column through its middle crosses the bone echo.
poseEvaluation = computeProbeFacingPixelsForPose(data.boneMeshCT, data.imagePlanesRef, setup.T_CT_ref_marker, config);
sampleUV       = sampleProbeFacingSegments(poseEvaluation(planeToShow), config.cost.parameters.sampleSpacingMm);

% Pixel centres in mm let the maps, the line and the profile share one
% scale. The stored images are [column, row].
plane         = data.imagePlanesRef(planeToShow);
planeMaps     = maps(planeToShow);
pixelWidthMm  = plane.W / plane.nCols;
pixelHeightMm = plane.H / plane.nRows;
uAxisMm       = ((1:plane.nCols) - 0.5) * pixelWidthMm;
vAxisMm       = ((1:plane.nRows) - 0.5) * pixelHeightMm;
profileColumn = round(sampleUV(round(end / 2), 1) / pixelWidthMm + 0.5);

%% FIGURE 1: ONE COLUMN AND THE WINDOW OF THE BONE PIXEL

% The bone pixel is the brightest point of R in this column. Its window
% starts g below it and is L long; the shaded band shows which rows S
% averages for it.
[~, bonePixelRow] = max(planeMaps.reflectionScore(profileColumn, :));
boneDepthMm       = vAxisMm(bonePixelRow);
windowStartMm     = boneDepthMm + settings.belowGapMm;
windowEndMm       = boneDepthMm + settings.belowGapMm + settings.belowWindowMm;

figure('Name', 'Nothing-below score: one column', 'Color', 'w');
columnLayout = tiledlayout(2, 1, 'TileSpacing', 'compact');

% Top: the brightness, the window of the bone pixel and the tissue level.
% The window mean is what S compares with t.
nexttile;
plot(vAxisMm, double(plane.image(profileColumn, :)), '-', 'Color', [0.5 0.5 0.5]);
hold on;
xregion(windowStartMm, windowEndMm, 'FaceColor', [0.3 0.6 1], 'FaceAlpha', 0.2);
xline(boneDepthMm, 'r-', 'bone pixel');
yline(planeMaps.tissueLevel, 'b--', sprintf('t = %.1f', planeMaps.tissueLevel));
hold off;
grid on;
ylim([0 260]);
ylabel('brightness (0-255)');
title(sprintf('Plane %d, column %d: window of the bone pixel (g = %.0f mm, L = %.0f mm) shaded', ...
    planeToShow, profileColumn, settings.belowGapMm, settings.belowWindowMm));

% Bottom: the three scores along the same column. Above the bone, S is low
% because the bone echo is in the window; at the bone S is 1, so B keeps
% the bone and drops what lies above it.
nexttile;
plot(vAxisMm, planeMaps.reflectionScore(profileColumn, :), 'LineWidth', 1.2);
hold on;
plot(vAxisMm, planeMaps.nothingBelowScore(profileColumn, :), 'LineWidth', 1.2);
plot(vAxisMm, planeMaps.boneLikelihood(profileColumn, :), 'k-', 'LineWidth', 1.5);
xline(boneDepthMm, 'r-', 'HandleVisibility', 'off');
hold off;
grid on;
ylim([0 1.05]);
xlabel('depth v (mm)');
ylabel('score');
legend({'R (bright)', 'S (nothing below)', 'B = R .* S'}, 'Location', 'east');
linkaxes(findall(gcf, 'Type', 'axes'), 'x');
title(columnLayout, 'Stage 2: S = clip(1 - (window mean - b) / (t - b)), t = b + (p - b) h / L');

%% FIGURE 2: R, S AND B ON ONE IMAGE

% The three maps side by side, with the predicted line on each. S is dark
% wherever an echo lies 3-9 mm below; B keeps only bright pixels with dark
% below them.
figure('Name', 'Nothing-below score: one image', 'Color', 'w');
imageLayout = tiledlayout(1, 3, 'TileSpacing', 'compact');
panelMaps   = {planeMaps.reflectionScore, planeMaps.nothingBelowScore, planeMaps.boneLikelihood};
panelTitles = {'R: bright', 'S: nothing below', 'B = R .* S'};
for panelIndex = 1:3
    nexttile;
    imagesc(uAxisMm, vAxisMm, panelMaps{panelIndex}.', [0 1]);
    colormap(gca, gray);
    axis image;
    hold on;
    plot(sampleUV(:, 1), sampleUV(:, 2), 'c.', 'MarkerSize', 2);
    hold off;
    xlabel('u (mm)');
    ylabel('depth v (mm)');
    title(panelTitles{panelIndex});
end
title(imageLayout, sprintf('Plane %d (%s), predicted bone line at the marker pose in cyan', ...
    planeToShow, setup.snapshotSources(planeToShow).groupName), 'Interpreter', 'none');

%% FIGURE 3: SMALL GAP AGAINST THE DECIDED GAP

% With a 1 mm gap the window of the bone pixel already contains the
% trailing echoes under the bone (about a quarter of the m05 bone echoes
% have them), so parts of the bone fade. A 3 mm gap skips them.
figure('Name', 'Nothing-below score: gap', 'Color', 'w');
gapLayout = tiledlayout(1, 2, 'TileSpacing', 'compact');
gapMaps   = {mapsSmallGap.boneLikelihood, planeMaps.boneLikelihood};
gapTitles = {sprintf('B with g = %.0f mm', smallGapMm), sprintf('B with g = %.0f mm', settings.belowGapMm)};
for panelIndex = 1:2
    nexttile;
    imagesc(uAxisMm, vAxisMm, gapMaps{panelIndex}.', [0 1]);
    colormap(gca, gray);
    axis image;
    ylim(boneDepthMm + [-8 8]);
    xlabel('u (mm)');
    ylabel('depth v (mm)');
    title(gapTitles{panelIndex});
end
title(gapLayout, 'A gap smaller than bone band + trailing echoes removes the bone itself');

%% FIGURE 4: B OF ALL IMAGES

% A small B for every image, in plane order (5 per probe placement), to
% compare with the R overview of demo 1: what fades here had an echo below.
figure('Name', 'Bone likelihood: all images', 'Color', 'w');
allLayout = tiledlayout(3, 5, 'TileSpacing', 'tight', 'Padding', 'compact');
for planeIndex = 1:numel(maps)
    nexttile;
    currentPlane = data.imagePlanesRef(planeIndex);
    imagesc([0 currentPlane.W], [0 currentPlane.H], maps(planeIndex).boneLikelihood.', [0 1]);
    colormap(gca, gray);
    axis image off;
    title(sprintf('%d %s', planeIndex, setup.snapshotSources(planeIndex).groupName), ...
        'Interpreter', 'none', 'FontSize', 8);
end
title(allLayout, 'Bone likelihood B = R .* S of every image (black 0, white 1)');
