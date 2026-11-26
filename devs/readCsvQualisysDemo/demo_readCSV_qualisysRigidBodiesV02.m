%% DEMO: HOW TO USE readCSV_qualisysRigidBodiesV02
% This script reads two Qualisys CSV files and prints what comes out, so you
% can check the input and the output of the reader by eye:
%   1. a NEW CSV (2026-11-19), which also stores QTM residuals and the raw
%      labelled 3D markers;
%   2. an OLD CSV (2026-11-18), which only stores the 6DOF poses.
% The same function reads both. For the old file the new fields are simply
% NaN or empty, so older workflows keep working.
%
% Run from the project root:
%   run('devs/readCsvQualisysDemo/demo_readCSV_qualisysRigidBodiesV02.m')

clear; clc;

% The project root is two folders above this script. Finding it from the
% script itself means the demo works from any current folder.
projectRoot = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(genpath(fullfile(projectRoot, 'functions')));

% One snapshot CSV from each recording session. Each snapshot CSV holds one row.
newCsvPath = 'D:/Documents/BELANDA/SonoSkin/data/dennis_data/2026-11-19-phantomRadboudumc/measurement_05/femur_medial/qtm_20261119_142322Z.csv';
oldCsvPath = 'D:/Documents/BELANDA/SonoSkin/data/dennis_data/2026-11-18_phantomRadboudumc/measurement_01/femur_lateral/qtm_20261118_145139Z.csv';

%% STEP 1: READ THE NEW CSV
% The output is a table with one row per CSV row. The first column is the
% timestamp, the second is the QTM frame number (new CSVs only), and every
% other column is one rigid body.
rigidBodiesNew = readCSV_qualisysRigidBodiesV02(newCsvPath);

fprintf('=== NEW CSV ===\n%s\n\n', newCsvPath);
fprintf('Table size: %d row(s) x %d column(s)\n', height(rigidBodiesNew), width(rigidBodiesNew));
fprintf('Columns: %s\n\n', strjoin(rigidBodiesNew.Properties.VariableNames, ', '));
fprintf('Timestamps (utc_epoch_ms): %d\n', rigidBodiesNew.Timestamps(1));
fprintf('QtmFrame:                  %d\n\n', rigidBodiesNew.QtmFrame(1));

%% STEP 2: LOOK AT ONE RIGID-BODY RECORD
% Every rigid-body cell holds a struct. We look at the femur pin C_F_PRO in
% row 1. Note the {1}: a table cell must be opened before its struct is visible.
femurPinRecord = rigidBodiesNew.C_F_PRO{1};

fprintf('--- Record of C_F_PRO, row 1 ---\n');
disp(femurPinRecord);

% The pose fields, as before: quaternion [w x y z], translation in mm, and
% the 4x4 transform built from them. T maps pin coordinates to QTM global.
fprintf('q (w x y z):      [%s]\n', num2str(femurPinRecord.q, '%9.4f'));
fprintf('t (mm):           [%s]\n', num2str(femurPinRecord.t, '%9.2f'));
fprintf('T (pin -> QTM global):\n'); disp(femurPinRecord.T);
fprintf('isValid: %d, status: "%s"\n\n', femurPinRecord.isValid, femurPinRecord.status);

%% STEP 3: THE NEW FIELDS (RESIDUALS AND RAW MARKERS)
% residual: how well QTM's stored template fitted the measured markers (mm).
fprintf('6DOF fit residual: %.3f mm\n\n', femurPinRecord.residual);

% markers: one row per marker, sorted by label number, so marker k lines up
% with point k of the rigid-body template. Positions are in QTM global (mm).
% markerResiduals: how well the cameras agreed on each marker's 3D position.
fprintf('%-12s %10s %10s %10s %12s\n', 'label', 'x (mm)', 'y (mm)', 'z (mm)', 'residual');
for markerIndex = 1:numel(femurPinRecord.markerLabels)
    fprintf('%-12s %10.2f %10.2f %10.2f %12.3f\n', ...
        femurPinRecord.markerLabels{markerIndex}, ...
        femurPinRecord.markers(markerIndex, :), ...
        femurPinRecord.markerResiduals(markerIndex));
end
fprintf('\n');

%% STEP 4: A QUICK CONSISTENCY CHECK
% The pose T and the raw markers come from the same QTM frame, so mapping the
% markers into the pin frame should give back the template coordinates
% stored in QTM (within the residual, i.e. a few tenths of a mm). This shows
% how the markers and T relate to each other.
markersGlobalHomogeneous = [femurPinRecord.markers.'; ones(1, size(femurPinRecord.markers, 1))];
markersInPinFrame = femurPinRecord.T \ markersGlobalHomogeneous;
fprintf('Markers expressed in the pin frame (compare with the QTM template):\n');
fprintf('%-12s %10s %10s %10s\n', 'label', 'x (mm)', 'y (mm)', 'z (mm)');
for markerIndex = 1:numel(femurPinRecord.markerLabels)
    fprintf('%-12s %10.2f %10.2f %10.2f\n', femurPinRecord.markerLabels{markerIndex}, ...
        markersInPinFrame(1:3, markerIndex));
end
fprintf('\n');

%% STEP 5: READ AN OLD CSV WITH THE SAME FUNCTION
% Old CSVs have no qtm_frame, no residuals and no marker columns. The table
% then has no QtmFrame column, residual is NaN and the marker fields are empty.
rigidBodiesOld = readCSV_qualisysRigidBodiesV02(oldCsvPath);
femurPinRecordOld = rigidBodiesOld.C_F_PRO{1};

fprintf('=== OLD CSV ===\n%s\n\n', oldCsvPath);
fprintf('Columns: %s\n', strjoin(rigidBodiesOld.Properties.VariableNames, ', '));
fprintf('C_F_PRO isValid: %d, residual: %g, number of markers: %d\n', ...
    femurPinRecordOld.isValid, femurPinRecordOld.residual, size(femurPinRecordOld.markers, 1));

% Untracked bodies in an old file (for example the A_* cups) stay in the
% table, marked invalid, so every CSV row keeps its place.
fprintf('A_F_GTR isValid: %d, status: "%s"\n', ...
    rigidBodiesOld.A_F_GTR{1}.isValid, rigidBodiesOld.A_F_GTR{1}.status);
