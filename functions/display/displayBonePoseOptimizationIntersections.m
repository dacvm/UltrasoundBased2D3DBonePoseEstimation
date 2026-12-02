function poseEvaluation = displayBonePoseOptimizationIntersections(data, poseVector, config, figureName, snapshotSources)
%DISPLAYBONEPOSEOPTIMIZATIONINTERSECTIONS Display mesh-plane intersections on 2D images.
% This function declaration gives the optimization script one display-only helper for image-space inspection.
%
% What this function does:
%   This function evaluates the current mesh pose against every sampled
%   ultrasound image plane, then draws the intersection results inside the
%   2D image views. This makes it easier to inspect whether the projected
%   mesh/image intersection follows the visible bone surface.
%
%   The images are grouped by probe placement (for example tibia_lateral,
%   tibia_medial, tibia_shaft). Each placement gets its own tab with a 2x3
%   grid that shows the first 6 images of that placement. One figure with
%   all images at once becomes unreadable when there are many images, while
%   one tab per placement keeps the images of one probe position together.
%
% Important details:
%   - This function is meant for setup/result inspection only.
%   - This function does not compute an optimization cost.
%   - This function does not run or change the optimizer.
%
% Inputs:
%   data            - Prepared optimization data from
%                     prepareBonePoseOptimizationInputs (mesh, image planes,
%                     start pose and pivot).
%   poseVector      - 6-by-1 pose correction [vx; vy; vz; wx; wy; wz] to draw.
%   config          - Run configuration; [] uses data.config.
%   figureName      - Figure title; [] uses a default name.
%   snapshotSources - validationData.snapshotSources: one record per image
%                     plane, in the same order as data.imagePlanesRef. Only
%                     its groupName (the probe placement) is used, to sort
%                     the images into tabs.
%
% Output:
%   poseEvaluation  - Per-plane intersection result from
%                     computeProbeFacingPixelsForPose, for further inspection.

%% HANDLE OPTIONAL INPUTS

% Use the configuration stored inside data when the caller does not pass config.
if isempty(config)
    config = data.config;
end

% Use a clear default figure name when the caller does not pass one.
if isempty(figureName)
    figureName = 'Bone Pose Optimization Intersections';
end

% Convert MATLAB string input to a character vector because figure names and titles work consistently with char values.
figureName = char(figureName);

%% EVALUATE THE CURRENT POSE FOR DISPLAY

% Convert the current state into the transform applied to CT mesh points.
T_CT_ref_candidate = stateVectorToTMatrix( ...
    poseVector, data.T_CT_ref_initial, data.pivotPointRef);

% Compute the mesh-plane intersections for this pose so the 2D overlays match the current 3D scene.
poseEvaluation = computeProbeFacingPixelsForPose( ...
    data.boneMeshCT, ...
    data.imagePlanesRef, ...
    T_CT_ref_candidate, ...
    config);

%% GROUP THE IMAGES BY PROBE PLACEMENT

% snapshotSources has one record per image plane, in the same order as
% data.imagePlanesRef, so plane k was recorded at placement placementNames(k).
placementNames = string({snapshotSources.groupName});

% Keep the placements in recording order ('stable'), so the tabs appear in
% the same order as the images in the input file.
uniquePlacementNames = unique(placementNames, 'stable');

% A 2x3 grid per tab; placements with more images show only the first 6.
numberOfTileRows    = 2;
numberOfTileColumns = 3;
maxImagesPerTab     = numberOfTileRows * numberOfTileColumns;

%% CREATE THE FIGURE WITH ONE TAB PER PLACEMENT

% Open one named figure so the initial and final intersection views are easy to identify.
fig = figure('Name', figureName);

% The tab group fills the whole figure; each placement adds one tab to it.
tabGroup = uitabgroup(fig);

for placementIndex = 1:numel(uniquePlacementNames)
    placementName = uniquePlacementNames(placementIndex);

    % Plane numbers stay global (index into data.imagePlanesRef), so a
    % plane shown here can be matched with the rest of the output.
    planeIndicesOfPlacement = find(placementNames == placementName);
    numberOfImagesShown     = min(numel(planeIndicesOfPlacement), maxImagesPerTab);
    planeIndicesToShow      = planeIndicesOfPlacement(1:numberOfImagesShown);

    % The tab title also says how many images exist, so it is clear when
    % some were left out.
    tabTitle     = sprintf('%s (%d of %d)', placementName, numberOfImagesShown, numel(planeIndicesOfPlacement));
    placementTab = uitab(tabGroup, 'Title', tabTitle);

    % Create the 2x3 layout with compact spacing so image details have more room.
    tileLayout = tiledlayout(placementTab, numberOfTileRows, numberOfTileColumns, ...
                             'TileSpacing', 'compact', ...
                             'Padding', 'compact');

    for planeIndex = planeIndicesToShow
        tileAxes = nexttile(tileLayout);
        drawPlaneWithIntersection(tileAxes, data.imagePlanesRef(planeIndex), poseEvaluation(planeIndex), planeIndex);
    end

    % Add one shared title per tab so a saved tab image still says what it shows.
    title(tileLayout, sprintf('%s | %s', figureName, placementName), 'Interpreter', 'none');
end

% Force MATLAB to draw the figure before the script continues.
drawnow;
end


function drawPlaneWithIntersection(tileAxes, plane, evaluation, planeIndex)
%DRAWPLANEWITHINTERSECTION Draw one ultrasound image with its intersection overlays.
% This helper draws the image and the three overlays for one image plane.
% Keeping it separate lets the main function focus on the tab layout.
%
% Inputs:
%   tileAxes   - Axes of the tile to draw into.
%   plane      - One record of data.imagePlanesRef (image, size, timestamp).
%   evaluation - The matching record of computeProbeFacingPixelsForPose.
%   planeIndex - Global plane number, shown in the tile title.

% Draw the ultrasound image in grey levels.
display_image = plane.image.';    % Transpose the stored image because sequence packets are stored as [width, height].
imagesc(tileAxes, display_image);
axis(tileAxes, 'image');
colormap(tileAxes, gray);
hold(tileAxes, 'on');
xlabel(tileAxes, 'Column');
ylabel(tileAxes, 'Row');
title(tileAxes, sprintf('Plane %d | t = %.3f', planeIndex, double(plane.timestamp)));

% Compute physical pixel width for converting UV segment coordinates into image columns.
du = plane.W / max(plane.nCols, 1);
% Compute physical pixel height for converting UV segment coordinates into image rows.
dv = plane.H / max(plane.nRows, 1);

% Overlay every rasterized hit pixel so the full mesh/plane contact is visible.
if ~isempty(evaluation.pixelList)
    % Read the stored pixel rows because pixelList is returned as [row, col].
    pixel_rows = evaluation.pixelList(:, 1);
    % Read the stored pixel columns because MATLAB plot expects x-values first.
    pixel_cols = evaluation.pixelList(:, 2);

    % Plot full intersection pixels in yellow to match the validated display example.
    plot(tileAxes, pixel_cols, pixel_rows, 'y.', 'MarkerSize', 10);
end

% Overlay every clipped UV segment so the continuous intersection curve is visible.
for idx_segment = 1:numel(evaluation.segmentsUV)
    % Read the current clipped UV segment from the evaluation cell array.
    current_segmentUV = evaluation.segmentsUV{idx_segment};

    % Convert local u distance into MATLAB image columns.
    cols = current_segmentUV(:, 1) ./ du + 1;
    % Convert local v distance into MATLAB image rows.
    rows = current_segmentUV(:, 2) ./ dv + 1;

    % Plot the continuous segment in red so it can be compared with discrete pixels.
    plot(tileAxes, cols, rows, 'r-', 'LineWidth', 1.5);
end

% Overlay selected probe-facing pixels so the surface used by the cost is clear.
if ~isempty(evaluation.probeFacingPixels)
    % Read selected rows because probeFacingPixels is returned as [row, col].
    selected_rows = evaluation.probeFacingPixels(:, 1);
    % Read selected columns because MATLAB plot expects x-values first.
    selected_cols = evaluation.probeFacingPixels(:, 2);

    % Plot selected probe-facing pixels in green to match the validated display example.
    plot(tileAxes, selected_cols, selected_rows, 'go', 'MarkerSize', 5, 'LineWidth', 1);
end
end
