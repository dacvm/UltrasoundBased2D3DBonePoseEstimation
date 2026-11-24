% CHECKMARKERPINPOSE_M05TO07  Check the marker-based pin pose on real data.
%
% The pipeline will place each bone mesh with a pin pose computed from the
% raw QTM markers (estimatePinPoseFromMarkers) instead of QTM's own 6DOF pose.
% Before switching, this script checks the new code against two answers we
% already know from the manual analysis of measurements 05-07:
%
%   1. With the original CT model (RANSAC marker centres), QTM's stored pin
%      definitions are those same centres. Our fit must then reproduce QTM's
%      pose almost exactly (rotation difference about 0.01 deg or less).
%   2. With the least-squares CT model (_lsq), the fit rms should drop to
%      about femur 0.33 / 0.18 / 0.15 mm and tibia 0.26-0.27 mm (m05/m06/m07).
%
% Only the QTM CSV files are read: the ultrasound images are not needed here.
% Nothing is written to disk.

projectRoot = fileparts(fileparts(fileparts(mfilename('fullpath'))));
addpath(genpath(fullfile(projectRoot, 'functions')));
addpath(fullfile(projectRoot, 'tools', 'ultrasoundSpatialProcessing', 'helpers'));

sessionRoot  = 'D:/Documents/BELANDA/SonoSkin/data/dennis_data/2026-11-19-phantomRadboudumc';
measurements = ["measurement_05", "measurement_06", "measurement_07"];
ctOutputDir  = fullfile(projectRoot, 'tools', 'ctkneePostProcess', 'outputs');
ctModels     = struct( ...
    'label', {"original (RANSAC)", "least-squares"}, ...
    'file',  {fullfile(ctOutputDir, 'kneephantom_bones_and_bonepins.mat'), ...
              fullfile(ctOutputDir, 'kneephantom_bones_and_bonepins_lsq.mat')});

%% Read every CSV row of every measurement once
% Each snapshot folder group holds qtm_*Z.csv files with one row each.
csvRows = struct('measurement', {}, 'rigidBodies', {});
for measurement = measurements
    csvFiles = dir(fullfile(sessionRoot, measurement, '*', 'qtm_*Z.csv'));
    for fileIndex = 1:numel(csvFiles)
        rigidBodies = readCSV_qualisysRigidBodiesV02( ...
            fullfile(csvFiles(fileIndex).folder, csvFiles(fileIndex).name));
        for rowIndex = 1:height(rigidBodies)
            csvRows(end + 1).measurement = measurement; %#ok<SAGROW>
            csvRows(end).rigidBodies = rigidBodies(rowIndex, :);
        end
    end
end

%% Compare our marker fit with QTM's 6DOF pose, per CT model, pin and measurement
for ctModel = ctModels
    ct = load(ctModel.file, 'bonepins');
    fprintf('\n=== CT model: %s ===\n', ctModel.label);
    fprintf('%-8s %-15s %5s %7s | %-24s | %-26s\n', 'pin', 'measurement', 'rows', 'invalid', ...
        'fit rms mean / max (mm)', 'rotation vs QTM med / max (deg)');

    for pin = ct.bonepins
        qtmBodyName = sprintf('C_%s_%s', pin.bone, pin.place);

        for measurement = measurements
            rows = csvRows([csvRows.measurement] == measurement);
            fitRms = nan(numel(rows), 1);
            rotationToQtm = nan(numel(rows), 1);

            for rowIndex = 1:numel(rows)
                bodyRecord = rows(rowIndex).rigidBodies.(qtmBodyName){1};
                pinPose = estimatePinPoseFromMarkers(pin, bodyRecord);
                if ~pinPose.isValid
                    continue
                end
                fitRms(rowIndex) = pinPose.fitRms;

                % Both poses go through the same T_pin_CT, so comparing the
                % pin poses directly shows how far our fit is from QTM's.
                poseDifference = bodyRecord.T \ pinPose.T_pin_global;
                rotationToQtm(rowIndex) = rad2deg(acos(min(1, max(-1, ...
                    (trace(poseDifference(1:3, 1:3)) - 1) / 2))));
            end

            fprintf('%-8s %-15s %5d %7d | %8.2f / %5.2f          | %9.3f / %6.3f\n', ...
                qtmBodyName, measurement, numel(rows), sum(isnan(fitRms)), ...
                mean(fitRms, 'omitnan'), max(fitRms), ...
                median(rotationToQtm, 'omitnan'), max(rotationToQtm));
        end
    end
end
