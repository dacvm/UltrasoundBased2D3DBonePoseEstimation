% CHECKECHOOFFSET  How far does the bone echo sit from the predicted bone line?
%
% This development check runs the ultrasound pipeline
% (build_ultrasoundBone_intersectionData_poseModes.m) on one or more
% measurement folders and measures, for every imaging group, the depth gap
% between the bright bone echo in the image and the bone surface predicted
% from the CT mesh. Negative means the echo is shallower than the line.
%
% Why it is needed:
% The marker-based pin pose was first tested in a manual analysis, which
% produced reference offsets for measurements 05-07. Running the real
% pipeline and comparing against those numbers checks the whole chain end to
% end, not just its parts. For a folder without reference numbers the script
% only prints the offsets, so new data needs nothing more than a new path.
%
% How the offset is measured (the same measure as the manual analysis):
%   1. Smooth the image with a Gaussian (sigma 2 pixels).
%   2. For every image column with a probe-facing predicted bone pixel, find
%      the brightest smoothed pixel within +-120 rows of the predicted row.
%   3. The column offset is (brightest row - predicted row) * row spacing.
%   4. A snapshot's offset is the median over its columns; a group's offset
%      is the median over its snapshots.
%
% Settings used for every folder: bonePoseMode "average" and the
% least-squares CT model (kneephantom_bones_and_bonepins_lsq.mat).
%
% What to expect for measurements 05-07 (checked 2026-11-26): the pipeline
% differs from the analysis by 0.0 to +0.35 mm. The cause is the pose, not
% the code: the analysis used one bone pose per snapshot, while "average"
% mode uses one pose for the whole measurement. Recomputing with a pose per
% snapshot reproduces the analysis within 0.06 mm. The difference is mostly
% positive, which suggests the bones shift slightly with each probe position.
%
% Side effect to know about: the pipeline only reads its local config file.
% This script therefore backs that file up, writes the settings above into
% it for each run, and always restores the original copy afterwards (also
% when an error occurs). The review browser that the pipeline opens is
% closed again immediately. Nothing else is written to disk.

clear; clc;

%% SETTINGS: WHICH MEASUREMENTS TO CHECK
% Add or replace folders here to check new data.
sessionRoot        = 'D:/Documents/BELANDA/SonoSkin/data/dennis_data/2026-11-19-phantomRadboudumc';
measurementFolders = { ...
    fullfile(sessionRoot, 'measurement_05'), ...
    fullfile(sessionRoot, 'measurement_06'), ...
    fullfile(sessionRoot, 'measurement_07')};

% Reference offsets (mm, echo minus line) from the manual analysis with
% least-squares CT centres. They are written here because the analysis
% result files lived in a temporary folder. Keyed by measurement folder name.
referenceOffsetsMm = struct();
referenceOffsetsMm.measurement_05 = struct('femur_lateral', -1.07, 'femur_medial', -2.21, ...
    'tibia_lateral', -0.33, 'tibia_medial', -1.21, 'tibia_shaft', -0.87);
referenceOffsetsMm.measurement_06 = struct('femur_lateral', -2.08, 'femur_medial', +0.14, ...
    'tibia_lateral', -0.29, 'tibia_medial', -1.21, 'tibia_shaft', -0.75);
referenceOffsetsMm.measurement_07 = struct('femur_lateral', -2.72, 'femur_medial', +0.35, ...
    'tibia_lateral', -0.06, 'tibia_medial', -1.24, 'tibia_shaft', -0.84);

% Agreement we aim for between the pipeline and the manual analysis.
agreementToleranceMm = 0.1;

projectRoot = fileparts(fileparts(fileparts(mfilename('fullpath'))));

%% RUN THE PIPELINE AND MEASURE THE OFFSET PER GROUP
% The pipeline clears the workspace and prints a lot, so each run happens in
% its own function and the results are collected here for one report at the
% end.
groupResults = struct('measurement', {}, 'group', {}, 'snapshotOffsetsMm', {});
for folderIndex = 1:numel(measurementFolders)
    [~, measurementName] = fileparts(measurementFolders{folderIndex});
    [snapshotPlanes, intersections] = runPipelineOnFolder(measurementFolders{folderIndex}, projectRoot);

    % Measure every snapshot of every group. A snapshot whose image plane
    % misses the probe-facing bone surface has no line and gives NaN.
    for groupIndex = 1:numel(snapshotPlanes)
        planes = snapshotPlanes(groupIndex).data;
        offsets = nan(numel(planes), 1);
        for planeIndex = 1:numel(planes)
            offsets(planeIndex) = measureEchoOffset(planes(planeIndex), ...
                intersections(groupIndex).data(planeIndex));
        end
        groupResults(end + 1) = struct( ... %#ok<SAGROW>
            'measurement', measurementName, ...
            'group', snapshotPlanes(groupIndex).name, ...
            'snapshotOffsetsMm', offsets);
    end
end

%% REPORT THE OFFSETS AND COMPARE THEM WITH THE MANUAL ANALYSIS
fprintf('\nEcho minus predicted line (mm; negative = echo shallower), median over snapshots\n');
fprintf('%-16s %-14s %9s %10s %10s %10s\n', 'measurement', 'group', 'snapshots', 'pipeline', 'analysis', 'difference');
for result = groupResults
    offsets = result.snapshotOffsetsMm;

    % Groups without images (for example an empty femur_middle) say so.
    if isempty(offsets)
        fprintf('%-16s %-14s %9d %10s\n', result.measurement, result.group, 0, 'no data');
        continue
    end
    pipelineOffset = median(offsets, 'omitnan');
    usedSnapshots = sprintf('%d/%d', sum(~isnan(offsets)), numel(offsets));

    % Compare only when the analysis has a number for this group.
    hasReference = isfield(referenceOffsetsMm, result.measurement) && ...
                   isfield(referenceOffsetsMm.(result.measurement), result.group);
    if ~hasReference
        fprintf('%-16s %-14s %9s %+10.2f %10s\n', result.measurement, result.group, ...
            usedSnapshots, pipelineOffset, '-');
        continue
    end
    referenceOffset = referenceOffsetsMm.(result.measurement).(result.group);
    difference = pipelineOffset - referenceOffset;
    note = '';
    if abs(difference) > agreementToleranceMm
        note = '  <-- larger than tolerance';
    end
    fprintf('%-16s %-14s %9s %+10.2f %+10.2f %+10.2f%s\n', result.measurement, result.group, ...
        usedSnapshots, pipelineOffset, referenceOffset, difference, note);
end


function [snapshotPlanes, intersections] = runPipelineOnFolder(measurementFolder, projectRoot)
%RUNPIPELINEONFOLDER Run the ultrasound pipeline on one measurement folder.
% The pipeline reads only its local config, so this function backs that file
% up, writes the check settings into it, runs the pipeline, and restores the
% original file when it returns (also after an error).
%
% Inputs:
%   measurementFolder - Absolute path of one measurement folder.
%   projectRoot       - Absolute path of the repository root.
% Outputs:
%   snapshotPlanes    - Plane records produced by the pipeline.
%   intersections     - Intersection records aligned with snapshotPlanes.

toolDirectory   = fullfile(projectRoot, 'tools', 'ultrasoundSpatialProcessing');
localConfigPath = fullfile(toolDirectory, 'configs', ...
    'ultrasoundBone_intersectionData_poseModesConfig.local.json');

% Keep an exact byte copy so the user's file comes back unchanged.
backupPath = [tempname, '.json'];
copyfile(localConfigPath, backupPath);
restoreLocalConfig = onCleanup(@() movefile(backupPath, localConfigPath, 'f')); %#ok<NASGU>

% Change only the three settings this check depends on; keep everything else.
configuration = jsondecode(fileread(localConfigPath));
configuration.input.acquisitionDirectory       = measurementFolder;
configuration.input.ctPostProcessedMatFileName = 'kneephantom_bones_and_bonepins_lsq.mat';
configuration.bonePoseMode                     = 'average';
writelines(jsonencode(configuration, 'PrettyPrint', true), localConfigPath);

% The pipeline starts with "clear", which would also remove the backup guard
% above. Running it one function deeper keeps the guard alive.
[snapshotPlanes, intersections] = runBuildScript( ...
    fullfile(toolDirectory, 'build_ultrasoundBone_intersectionData_poseModes.m'));
end


function [snapshotPlanes, intersections] = runBuildScript(buildScriptPath)
%RUNBUILDSCRIPT Run the build script and return its plane and intersection records.
% The script runs in this function's workspace, so its "clear" only empties
% this workspace. Its review browser is closed straight away.
%
% Input:
%   buildScriptPath - Absolute path of build_ultrasoundBone_intersectionData_poseModes.m.
% Outputs:
%   snapshotPlanes  - Plane records left in the workspace by the script.
%   intersections   - Intersection records left in the workspace by the script.

run(buildScriptPath);
delete(figIntersectionBrowser);
end


function offsetMm = measureEchoOffset(plane, intersection)
%MEASUREECHOOFFSET Median depth gap between the bright echo and the predicted line.
% Uses the measure of the manual analysis, described in the script header.
%
% Inputs:
%   plane        - One plane record (image, W, H, nRows) from the pipeline.
%   intersection - The matching intersection record (probeFacingPixels).
% Output:
%   offsetMm     - Echo row minus predicted row, in mm, median over columns.
%                  NaN when there is no probe-facing predicted pixel.

offsetMm = NaN;
predictedPixels = intersection.probeFacingPixels;
if ~intersection.isValid || isempty(predictedPixels)
    return
end

% The stored image is width x height; transpose it to rows x columns.
smoothedImage = imgaussfilt(double(plane.image.'), 2);
rowSpacingMm  = plane.H / (plane.nRows - 1);
searchRows    = 120;

% One offset per image column that holds predicted bone pixels.
columns = unique(predictedPixels(:, 2));
columnOffsets = nan(numel(columns), 1);
for columnIndex = 1:numel(columns)
    column = columns(columnIndex);
    predictedRow = round(mean(predictedPixels(predictedPixels(:, 2) == column, 1)));
    window = max(1, predictedRow - searchRows):min(plane.nRows, predictedRow + searchRows);
    [~, brightestIndex] = max(smoothedImage(window, column));
    columnOffsets(columnIndex) = (window(brightestIndex) - predictedRow) * rowSpacingMm;
end
offsetMm = median(columnOffsets);
end
