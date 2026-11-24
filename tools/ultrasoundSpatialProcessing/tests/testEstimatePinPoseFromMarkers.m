function tests = testEstimatePinPoseFromMarkers
%TESTESTIMATEPINPOSEFROMMARKERS Test the marker-based pin pose.
% The ultrasound pipeline places each bone mesh with a pin pose computed by
% fitting the CT marker centres onto the QTM-measured markers. These tests
% use synthetic markers moved by a known transform, so the expected answer
% is exact and no data files are needed. They target the mistakes that would
% move a bone by millimetres while still looking plausible: source and target
% swapped, a mirror image, or markers paired in the wrong order.
%
% Output:
%   tests - MATLAB function-based test suite discovered by runtests.

tests = functiontests(localfunctions);
end


function setupOnce(testCase) %#ok<INUSD>
%SETUPONCE Put the geometry functions and the pipeline helpers on the path.
% testCase is unused. This function has no output.

testFilePath = mfilename('fullpath');
toolRoot = fileparts(fileparts(testFilePath));
projectRoot = fileparts(fileparts(toolRoot));
addpath(fullfile(projectRoot, 'functions', 'geometry'));
addpath(fullfile(toolRoot, 'helpers'));
end


%% fitRigidTransform

function testFitRecoversKnownTransform(testCase)
%TESTFITRECOVERSKNOWNTRANSFORM Exact points give back the exact transform.
% testCase supplies verification methods. This function has no output.

[markersCT, T_CT_global] = makeSyntheticPin();
markersGlobal = applyRigidTransform(markersCT, T_CT_global);

[fittedTransform, fitRms, pointResiduals] = fitRigidTransform(markersCT, markersGlobal);

testCase.verifyEqual(fittedTransform, T_CT_global, 'AbsTol', 1e-9);
testCase.verifyEqual(fitRms, 0, 'AbsTol', 1e-9);
testCase.verifyEqual(pointResiduals, zeros(4, 1), 'AbsTol', 1e-9);
end


function testFitRmsGrowsWithNoise(testCase)
%TESTFITRMSGROWSWITHNOISE Noisy markers raise the rms but keep the pose close.
% Marker noise of 0.2 mm resembles QTM marker residuals. With 4 markers the
% fit absorbs part of the noise, so the rms is somewhat below 0.2 mm.
% testCase supplies verification methods. This function has no output.

[markersCT, T_CT_global] = makeSyntheticPin();
randomStream = RandStream('mt19937ar', 'Seed', 1);
noise = 0.2 * randn(randomStream, 4, 3);
markersGlobal = applyRigidTransform(markersCT, T_CT_global) + noise;

[fittedTransform, fitRms] = fitRigidTransform(markersCT, markersGlobal);

testCase.verifyGreaterThan(fitRms, 0.05);
testCase.verifyLessThan(fitRms, 0.4);
rotationError = rotationAngleDegrees(T_CT_global \ fittedTransform);
testCase.verifyLessThan(rotationError, 1);
% Compare positions at the marker cluster, not at the CT origin: the origin
% lies about 300 mm away, where a small rotation error becomes a large shift.
clusterCentre = mean(markersCT, 1);
positionError = norm(applyRigidTransform(clusterCentre, fittedTransform) ...
    - applyRigidTransform(clusterCentre, T_CT_global));
testCase.verifyLessThan(positionError, 0.3);
end


function testFitNeverReturnsMirrorImage(testCase)
%TESTFITNEVERRETURNSMIRRORIMAGE A mirrored target still gives a proper rotation.
% Mirrored markers fit best with a reflection. The fit must refuse that and
% return a rotation with determinant +1, at the cost of a large rms.
% testCase supplies verification methods. This function has no output.

markersCT = makeSyntheticPin();
mirroredMarkers = markersCT .* [-1, 1, 1];

[fittedTransform, fitRms] = fitRigidTransform(markersCT, mirroredMarkers);

rotation = fittedTransform(1:3, 1:3);
testCase.verifyEqual(det(rotation), 1, 'AbsTol', 1e-9);
testCase.verifyEqual(rotation.' * rotation, eye(3), 'AbsTol', 1e-9);
testCase.verifyGreaterThan(fitRms, 1);
end


%% estimatePinPoseFromMarkers

function testPinPoseMatchesPipelineChain(testCase)
%TESTPINPOSEMATCHESPIPELINECHAIN T_pin_global / T_pin_CT gives back T_CT_global.
% This is exactly how the build script turns a pin pose into the mesh pose.
% testCase supplies verification methods. This function has no output.

[markersCT, T_CT_global, T_pin_CT] = makeSyntheticPin();
pin = makePinStruct(markersCT, T_pin_CT);
bodyRecord = makeBodyRecord(applyRigidTransform(markersCT, T_CT_global), 1:4);

pinPose = estimatePinPoseFromMarkers(pin, bodyRecord);

testCase.verifyTrue(pinPose.isValid);
testCase.verifyEqual(pinPose.status, "Valid");
testCase.verifyEqual(pinPose.numberOfMarkersUsed, 4);
testCase.verifyEqual(pinPose.T_CT_global, T_CT_global, 'AbsTol', 1e-9);
testCase.verifyEqual(pinPose.T_pin_global / pin.T_pin_CT, T_CT_global, 'AbsTol', 1e-9);
testCase.verifyEqual(pinPose.fitRms, 0, 'AbsTol', 1e-9);
end


function testShuffledLabelsArePairedByName(testCase)
%TESTSHUFFLEDLABELSAREPAIREDBYNAME Markers in another order are still matched.
% The CSV columns are listed as 3, 1, 4, 2. Pairing by name must give the
% same pose as the ordered case, with an rms of zero.
% testCase supplies verification methods. This function has no output.

[markersCT, T_CT_global, T_pin_CT] = makeSyntheticPin();
pin = makePinStruct(markersCT, T_pin_CT);
shuffledOrder = [3, 1, 4, 2];
markersGlobal = applyRigidTransform(markersCT, T_CT_global);
bodyRecord = makeBodyRecord(markersGlobal(shuffledOrder, :), shuffledOrder);

pinPose = estimatePinPoseFromMarkers(pin, bodyRecord);

testCase.verifyTrue(pinPose.isValid);
testCase.verifyEqual(pinPose.T_CT_global, T_CT_global, 'AbsTol', 1e-9);
testCase.verifyEqual(pinPose.fitRms, 0, 'AbsTol', 1e-9);
end


function testMissingMarkerGivesInvalidPose(testCase)
%TESTMISSINGMARKERGIVESINVALIDPOSE An unseen marker makes the pose invalid.
% All four markers are required, so a NaN marker must not give a pose.
% testCase supplies verification methods. This function has no output.

[markersCT, T_CT_global, T_pin_CT] = makeSyntheticPin();
pin = makePinStruct(markersCT, T_pin_CT);
markersGlobal = applyRigidTransform(markersCT, T_CT_global);
markersGlobal(2, :) = NaN;
bodyRecord = makeBodyRecord(markersGlobal, 1:4);

pinPose = estimatePinPoseFromMarkers(pin, bodyRecord);

testCase.verifyFalse(pinPose.isValid);
testCase.verifyEqual(pinPose.numberOfMarkersUsed, 3);
testCase.verifyEqual(pinPose.status, "Invalid: only 3 of 4 markers visible.");
testCase.verifyTrue(all(isnan(pinPose.T_pin_global(:))));
end


function testMissingMarkerColumnsGiveError(testCase)
%TESTMISSINGMARKERCOLUMNSGIVEERROR A CSV without marker columns is an error.
% Older CSVs have no raw markers; the reader then returns empty labels.
% testCase supplies verification methods. This function has no output.

[markersCT, ~, T_pin_CT] = makeSyntheticPin();
pin = makePinStruct(markersCT, T_pin_CT);
bodyRecord = struct('markerLabels', {{}}, 'markers', zeros(0, 3), 'markerResiduals', zeros(0, 1));

testCase.verifyError(@() estimatePinPoseFromMarkers(pin, bodyRecord), ...
    'estimatePinPoseFromMarkers:MissingMarkerColumns');
end


%% Local helpers

function [markersCT, T_CT_global, T_pin_CT] = makeSyntheticPin()
%MAKESYNTHETICPIN Four marker centres and two known transforms.
% markersCT   - 4x3 marker centres in CT (mm), shaped like a real pin cluster
%               (not coplanar, spacing of a few centimetres).
% T_CT_global - 4x4 CT to global transform used to "measure" the markers.
% T_pin_CT    - 4x4 pin frame to CT transform, as stored in the CT model.

markersCT = [ 10,  20, 300; ...
              55,  22, 305; ...
              12,  70, 298; ...
              40,  50, 330];

T_CT_global = eye(4);
T_CT_global(1:3, 1:3) = axang2rotm([0.3, -0.5, 0.8, deg2rad(35)]);
T_CT_global(1:3, 4) = [120; -340; 1050];

T_pin_CT = eye(4);
T_pin_CT(1:3, 1:3) = axang2rotm([1, 0.2, 0, deg2rad(20)]);
T_pin_CT(1:3, 4) = markersCT(1, :).';
end


function pin = makePinStruct(markersCT, T_pin_CT)
%MAKEPINSTRUCT Build the CT-model pin fields the helper reads.
% markersCT - 4x3 marker centres in CT. T_pin_CT - 4x4 pin to CT transform.
% pin       - Struct with marker_names, marker_centroids and T_pin_CT.

pin = struct( ...
    'marker_names', {{'C_F_PRO_1.stl', 'C_F_PRO_2.stl', 'C_F_PRO_3.stl', 'C_F_PRO_4.stl'}}, ...
    'marker_centroids', markersCT.', ...
    'T_pin_CT', T_pin_CT);
end


function bodyRecord = makeBodyRecord(markersGlobal, markerNumbers)
%MAKEBODYRECORD Build the reader fields the helper reads.
% markersGlobal - Nx3 measured markers. markerNumbers - 1xN label numbers,
%                 so row k is labelled C_F_PRO_<markerNumbers(k)>.
% bodyRecord    - Struct with markerLabels, markers and markerResiduals.

markerLabels = arrayfun(@(n) sprintf('C_F_PRO_%d', n), markerNumbers, 'UniformOutput', false);
bodyRecord = struct( ...
    'markerLabels', {markerLabels}, ...
    'markers', markersGlobal, ...
    'markerResiduals', 0.2 * ones(numel(markerNumbers), 1));
end


function angleDegrees = rotationAngleDegrees(T)
%ROTATIONANGLEDEGREES Rotation angle of a 4x4 transform, in degrees.

angleDegrees = rad2deg(acos(min(1, max(-1, (trace(T(1:3, 1:3)) - 1) / 2))));
end
