function pinPose = estimatePinPoseFromMarkers(pin, bodyRecord)
%ESTIMATEPINPOSEFROMMARKERS Compute a bone-pin pose from its measured markers.
%   PINPOSE = ESTIMATEPINPOSEFROMMARKERS(PIN, BODYRECORD) fits the CT marker
%   centres of one pin onto the marker positions measured by QTM in one CSV
%   row, and returns the pin pose in the QTM global frame.
%
%   Why it is needed:
%   QTM computes its own 6DOF pin pose by fitting a marker template that was
%   entered by hand. If that template differs from the CT marker geometry,
%   the bone mesh is placed with a rotated pin frame (see the 2026-11-18
%   femur misalignment). Fitting the CT centres directly onto the raw markers
%   removes that template from the chain: the pose then depends only on the
%   CT model and the camera measurements. The fit residuals also tell how
%   well the CT geometry and the measured markers agree.
%
%   The result is returned as T_pin_global, the same quantity QTM reports,
%   so the build script can use it in place of the QTM pose without any
%   other change: T_pin_global / T_pin_CT gives back the fitted T_CT_global.
%
%   Inputs:
%       pin        - One entry of the CT model's bonepins struct array, with
%                    fields:
%                      marker_names     - 1x4 cell of marker STL names, for
%                                         example 'C_F_PRO_1.stl';
%                      marker_centroids - 3x4 marker centres in CT (mm),
%                                         column k belongs to marker_names{k};
%                      T_pin_CT         - 4x4 pin frame to CT transform.
%       bodyRecord - One rigid-body struct from readCSV_qualisysRigidBodiesV02
%                    for this pin, with fields markerLabels (1xN cell),
%                    markers (Nx3 in QTM global, mm, NaN rows when missing)
%                    and markerResiduals (Nx1, mm).
%
%   Output:
%       pinPose - Struct with fields:
%                   T_pin_global        - 4x4 pin pose in QTM global, NaN when
%                                         isValid is false;
%                   T_CT_global         - 4x4 CT to QTM global transform from
%                                         the marker fit, NaN when invalid;
%                   isValid, status     - whether the pose can be used, and why;
%                   fitRms              - rms distance (mm) between the fitted
%                                         CT centres and the measured markers;
%                   markerLabels        - 1x4 cell of the matched QTM labels;
%                   markerFitResiduals  - 4x1 per-marker fit distance (mm),
%                                         NaN for markers that were not used;
%                   numberOfMarkersUsed - how many markers entered the fit.

% All four markers must be seen. Three markers would still give a pose, but
% three points can almost always be fitted closely, so the fit rms would no
% longer reveal a marker or geometry problem.
minimumMarkerCount = 4;

%% Match each CT marker to its QTM marker by name
% The CT names are STL file names (C_F_PRO_1.stl) and the QTM labels are the
% same names without the extension (C_F_PRO_1). Matching by name, not by
% list position, guarantees that CT marker k is paired with measured marker k.
[~, ctMarkerLabels] = cellfun(@fileparts, pin.marker_names, 'UniformOutput', false);
[isInCsv, csvMarkerIndex] = ismember(ctMarkerLabels, bodyRecord.markerLabels);
if ~all(isInCsv)
    error('estimatePinPoseFromMarkers:MissingMarkerColumns', ...
        ['CT marker "%s" has no marker columns in the CSV. The pin pose is ' ...
         'computed from raw markers, so the CSV must contain <label>_x/_y/_z/_res.'], ...
        ctMarkerLabels{find(~isInCsv, 1)});
end

markersCT     = pin.marker_centroids.';                    % 4x3, CT frame
markersGlobal = bodyRecord.markers(csvMarkerIndex, :);     % 4x3, QTM global

%% Leave out markers that QTM did not see
% A missing marker is a NaN row. It is dropped together with its CT partner.
isMarkerSeen = all(isfinite(markersGlobal), 2);
numberOfMarkersUsed = sum(isMarkerSeen);

pinPose = struct( ...
    'T_pin_global', nan(4, 4), ...
    'T_CT_global', nan(4, 4), ...
    'isValid', false, ...
    'status', "", ...
    'fitRms', NaN, ...
    'markerLabels', {ctMarkerLabels}, ...
    'markerFitResiduals', nan(numel(ctMarkerLabels), 1), ...
    'numberOfMarkersUsed', numberOfMarkersUsed);

if numberOfMarkersUsed < minimumMarkerCount
    pinPose.status = sprintf("Invalid: only %d of %d markers visible.", ...
        numberOfMarkersUsed, numel(ctMarkerLabels));
    return
end

%% Fit the CT marker centres onto the measured markers
% The source is CT and the target is QTM global, so the fit gives T_CT_global:
% it maps any CT point (marker or bone-mesh vertex) into the camera frame.
[T_CT_global, fitRms, usedResiduals] = fitRigidTransform(markersCT(isMarkerSeen, :), markersGlobal(isMarkerSeen, :));

%% Express the result as the pin pose the pipeline expects
% T_pin_global = T_CT_global * T_pin_CT, so that the existing chain
% T_CT_ref = (T_ref_global \ T_pin_global) / T_pin_CT returns this fit.
pinPose.T_CT_global  = T_CT_global;
pinPose.T_pin_global = T_CT_global * pin.T_pin_CT;
pinPose.isValid      = true;
pinPose.status       = "Valid";
pinPose.fitRms       = fitRms;
pinPose.markerFitResiduals(isMarkerSeen) = usedResiduals;
end
