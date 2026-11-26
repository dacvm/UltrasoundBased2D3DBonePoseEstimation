function tests = testFitRigidTransform
%TESTFITRIGIDTRANSFORM Test the shared Kabsch rigid fit directly.
% fitRigidTransform lives in functions/geometry, where any part of the
% project can use it. The ultrasound tool relies on it for the bone-pin
% pose, so it is tested here on its own with synthetic points: the expected
% answer is exact and no data files are needed.
%
% Output:
%   tests - MATLAB function-based test suite discovered by runtests.

tests = functiontests(localfunctions);
end


function setupOnce(testCase) %#ok<INUSD>
%SETUPONCE Put the shared geometry functions on the MATLAB path.
% testCase is unused. This function has no output.

testFilePath = mfilename('fullpath');
projectRoot = fileparts(fileparts(fileparts(fileparts(testFilePath))));
addpath(fullfile(projectRoot, 'functions', 'geometry'));
end


function testRecoversKnownTransform(testCase)
%TESTRECOVERSKNOWNTRANSFORM Check that an exact rotation and shift come back.
% The source points are moved by a known transform without noise, so the
% fit must return that same transform and leave no distance between points.
% testCase supplies verification methods. This function has no output.

sourcePoints = makeMarkerCluster();
T_expected = makeRigidTransform([25, -40, 70], [10, 200, -35]);
targetPoints = applyRigidTransform(sourcePoints, T_expected);

[T_source_target, fitRms, pointResiduals] = fitRigidTransform(sourcePoints, targetPoints);

testCase.verifyEqual(T_source_target, T_expected, 'AbsTol', 1e-9);
testCase.verifyEqual(fitRms, 0, 'AbsTol', 1e-9);
testCase.verifyEqual(pointResiduals, zeros(size(sourcePoints, 1), 1), 'AbsTol', 1e-9);
end


function testNeverReturnsMirror(testCase)
%TESTNEVERRETURNSMIRROR Check that a mirrored target still gives a rotation.
% A mirror image of the cluster fits best with a reflection. The function
% must refuse that and return a proper rotation (determinant +1), which
% then leaves a clearly non-zero fit error.
% testCase supplies verification methods. This function has no output.

sourcePoints = makeMarkerCluster();
mirroredPoints = sourcePoints .* [1, 1, -1];

[T_source_target, fitRms] = fitRigidTransform(sourcePoints, mirroredPoints);

rotation = T_source_target(1:3, 1:3);
testCase.verifyEqual(det(rotation), 1, 'AbsTol', 1e-9);
testCase.verifyEqual(rotation.' * rotation, eye(3), 'AbsTol', 1e-9);
testCase.verifyGreaterThan(fitRms, 0.1);
end


function testFitErrorGrowsWithNoise(testCase)
%TESTFITERRORGROWSWITHNOISE Check that the fit error tracks the noise level.
% Zero noise must give zero error; more marker noise must give more error.
% This is what lets fitRms act as a quality check on measured markers.
% testCase supplies verification methods. This function has no output.

sourcePoints = makeMarkerCluster();
T_true = makeRigidTransform([5, 15, -20], [-30, 12, 400]);
cleanTargets = applyRigidTransform(sourcePoints, T_true);

% A fixed seed keeps every test run identical.
randomStream = RandStream('mt19937ar', 'Seed', 1);
noiseDirection = randn(randomStream, size(cleanTargets));

noiseLevels = [0, 0.1, 0.5];
fitRmsValues = zeros(size(noiseLevels));
for noiseIndex = 1:numel(noiseLevels)
    noisyTargets = cleanTargets + noiseLevels(noiseIndex) * noiseDirection;
    [~, fitRmsValues(noiseIndex)] = fitRigidTransform(sourcePoints, noisyTargets);
end

testCase.verifyEqual(fitRmsValues(1), 0, 'AbsTol', 1e-9);
testCase.verifyGreaterThan(fitRmsValues(2), fitRmsValues(1));
testCase.verifyGreaterThan(fitRmsValues(3), fitRmsValues(2));
end


function points = makeMarkerCluster()
%MAKEMARKERCLUSTER Return four non-planar points shaped like a pin cluster.
% points - 4-by-3 marker positions in mm, similar in size to C_F_PRO.

points = [  0,     0,    0; ...
           19.4,  23.1,  0; ...
            0,    70.4,  0; ...
          -28.1,  40.4,  5];
end


function T = makeRigidTransform(anglesDeg, translation)
%MAKERIGIDTRANSFORM Build a 4x4 rigid transform from XYZ angles and a shift.
% anglesDeg   - 1-by-3 rotation angles about x, y and z, in degrees.
% translation - 1-by-3 translation.
% T           - 4x4 rigid transform with column vectors.

rotationX = [1, 0, 0; 0, cosd(anglesDeg(1)), -sind(anglesDeg(1)); 0, sind(anglesDeg(1)), cosd(anglesDeg(1))];
rotationY = [cosd(anglesDeg(2)), 0, sind(anglesDeg(2)); 0, 1, 0; -sind(anglesDeg(2)), 0, cosd(anglesDeg(2))];
rotationZ = [cosd(anglesDeg(3)), -sind(anglesDeg(3)), 0; sind(anglesDeg(3)), cosd(anglesDeg(3)), 0; 0, 0, 1];
T = [rotationZ * rotationY * rotationX, translation(:); 0, 0, 0, 1];
end
