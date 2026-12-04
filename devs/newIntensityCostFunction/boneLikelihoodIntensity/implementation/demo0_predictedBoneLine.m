% DEMO0_PREDICTEDBONELINE Where the cost will read the image: the predicted bone line.
%
% What this demo shows:
%   Every intensity cost reads the image along a "predicted bone line": the
%   place where the bone surface should appear in an image if the bone sat
%   at the candidate pose. This demo builds that line at the marker-based
%   pose, step by step, for one image:
%     1. cut the CT bone mesh with the image plane (all cut segments);
%     2. keep only the segments whose mesh face looks toward the probe
%        (within 30 degrees), because only those surfaces send an echo back;
%     3. place sample points every 0.1 mm along the kept segments, each
%        carrying the incidence c of its face (1 = the beam hits square on).
%   The new cost reads the bone-likelihood map at these points (Stage 3),
%   and weights them by c (Stage 4).
%
% What you get:
%   - A table in the Command Window: per image, how many segments the cut
%     has, how many face the probe, how many sample points they give, and
%     the median tilt of the surface.
%   - One figure: the chosen image with the cut, the kept line coloured by
%     its tilt, and the tilt along the line next to the 15 and 30 degree
%     marks (the echo starts to fade at about 15 degrees on m05; 30 degrees
%     is the facing cut).
%
% Before running: run makeIntensityBoneLikelihoodDevSetup.m once.

clear; clc; close all;

%% SETTINGS

% Which image to draw (index into data.imagePlanesRef; see the table).
planeToShow = 11;

% Distance between sample points along the line, as in the cost settings.
sampleSpacingMm = 0.1;

%% LOAD THE DEV SETUP

% Paths are resolved from this file, so the demo runs from any folder. The
% framework functions provide the geometry; the dev functions the sampling.
implementationFolder = fileparts(mfilename('fullpath'));
projectRoot          = fileparts(fileparts(fileparts(fileparts(implementationFolder))));
addpath(genpath(fullfile(projectRoot, 'functions')));
addpath(fullfile(implementationFolder, 'functions'));

setup  = load(fullfile(projectRoot, 'output', 'devs', 'intensityBoneLikelihood', 'devSetup_T.mat'));
data   = setup.data;
config = setup.config;

%% CUT THE BONE WITH EVERY IMAGE PLANE AT THE MARKER POSE

% This is the same geometry step every cost runs for every candidate pose:
% move the mesh to the pose, cut it with each plane, and keep the
% probe-facing segments. The marker pose is used so the line should lie on
% the bone echo (within about 1 mm, the known depth offset of m05).
poseEvaluation = computeProbeFacingPixelsForPose( ...
    data.boneMeshCT, data.imagePlanesRef, setup.T_CT_ref_marker, config);

%% SUMMARIZE THE PREDICTED LINE OF EVERY IMAGE

% The table shows how much of each cut survives the facing filter and how
% steep the kept surface is. Planes with few points or a large median tilt
% will give weak evidence, because a tilted surface echoes away from the probe.
fprintf('%-5s %-15s %8s %8s %8s %12s\n', 'plane', 'placement', 'cut', 'kept', 'points', 'median tilt');
for planeIndex = 1:numel(data.imagePlanesRef)
    [sampleUV, sampleIncidence] = sampleProbeFacingSegments(poseEvaluation(planeIndex), sampleSpacingMm);
    fprintf('%-5d %-15s %8d %8d %8d %10.1f deg\n', planeIndex, ...
        setup.snapshotSources(planeIndex).groupName, ...
        numel(poseEvaluation(planeIndex).segmentsUV), ...
        numel(poseEvaluation(planeIndex).probeFacingSegmentsUV), ...
        size(sampleUV, 1), median(acosd(sampleIncidence)));
end

%% PLACE THE SAMPLE POINTS ON THE CHOSEN IMAGE

% These are exactly the points the new cost will read for this image.
% acosd turns the incidence c back into the tilt angle between the surface
% normal and the beam, which is easier to read than a cosine.
plane          = data.imagePlanesRef(planeToShow);
planeEvaluation = poseEvaluation(planeToShow);
[sampleUV, sampleIncidence] = sampleProbeFacingSegments(planeEvaluation, sampleSpacingMm);
sampleTiltDeg  = acosd(sampleIncidence);

% Pixel centres in mm let the image be drawn in the same u-v millimetres
% as the segments. The stored image is [column, row], so it is transposed
% for display (rows down, columns across).
pixelWidthMm  = plane.W / plane.nCols;
pixelHeightMm = plane.H / plane.nRows;
uAxisMm = ((1:plane.nCols) - 0.5) * pixelWidthMm;
vAxisMm = ((1:plane.nRows) - 0.5) * pixelHeightMm;

%% DRAW THE IMAGE WITH THE CUT AND THE KEPT LINE

figure('Name', 'Predicted bone line', 'Color', 'w');
demoLayout = tiledlayout(1, 2, 'TileSpacing', 'compact');

% Left: the full cut in white shows the whole bone outline in this plane;
% the coloured dots on top are the kept, probe-facing part, coloured by
% tilt. Only the top surface faces the probe, so only it is kept. One axes
% has only one colormap (gray, for the image), so the tilt colours are
% looked up by hand: 0 degrees maps to the first parula colour, 30 to the last.
tiltColormap = parula(256);
tiltColours  = tiltColormap(round(1 + 255 * min(sampleTiltDeg, 30) / 30), :);

nexttile;
imagesc(uAxisMm, vAxisMm, plane.image.');
colormap(gca, gray);
axis image;
hold on;
for segmentIndex = 1:numel(planeEvaluation.segmentsUV)
    segment = planeEvaluation.segmentsUV{segmentIndex};
    plot(segment(:, 1), segment(:, 2), '-', 'Color', [1 1 1 0.5], 'LineWidth', 0.5);
end
scatter(sampleUV(:, 1), sampleUV(:, 2), 6, tiltColours, 'filled');
hold off;
xlabel('u: across the image (mm)');
ylabel('v: depth (mm)');
title(sprintf('Plane %d (%s): cut (white), kept points (colour = tilt)', ...
    planeToShow, setup.snapshotSources(planeToShow).groupName), 'Interpreter', 'none');

% Right: the tilt along the line. Points above 15 degrees will still be
% read by the cost, but their echo is weaker; the incidence weight of
% Stage 4 is built for exactly that.
nexttile;
scatter(sampleUV(:, 1), sampleTiltDeg, 8, sampleTiltDeg, 'filled');
colormap(gca, tiltColormap);
clim([0 30]);
yline(15, '--', '15 deg: echo starts to fade');
yline(30, '-', '30 deg: facing cut');
grid on;
ylim([0 32]);
xlabel('u: across the image (mm)');
ylabel('tilt of the surface (deg)');
title(sprintf('%d sample points, every %.1f mm', size(sampleUV, 1), sampleSpacingMm));

title(demoLayout, 'Stage 0: the predicted bone line at the marker pose');
