function tests = testDevHelpers
%TESTDEVHELPERS Test the shared dev helpers of the intensityBoneLikelihood work.
% The demos and the new cost rely on two small helpers: the placement of
% sample points along the predicted bone line, and the recentring of the
% pose vector. These tests check both on small synthetic inputs, so they
% need no data files. (The Gaussian blur copy is tested with the maps, in
% testBoneLikelihoodMaps.m.)
%
% Output:
%   tests - MATLAB function-based test suite discovered by runtests.

tests = functiontests(localfunctions);
end


function setupOnce(testCase) %#ok<INUSD>
%SETUPONCE Put the framework and the dev functions on the path.
% The tests live in implementation/tests/, next to implementation/functions/,
% and four folders below the project root.

testsFolder          = fileparts(mfilename('fullpath'));
implementationFolder = fileparts(testsFolder);
projectRoot          = fileparts(fileparts(fileparts(fileparts(implementationFolder))));
addpath(genpath(fullfile(projectRoot, 'functions')));
addpath(fullfile(implementationFolder, 'functions'));
end


function testSamplePointsCarryTheirSegmentIncidence(testCase)
%TESTSAMPLEPOINTSCARRYTHEIRSEGMENTINCIDENCE Each point must get the incidence of its own segment.
% A hand-made plane evaluation has three cut segments, of which the middle
% one does not face the probe. The kept segments are 1 mm and 0.35 mm long.
% At 0.1 mm spacing that gives 11 points with incidence 0.9 and 5 points
% with incidence 0.99, in that order. The facing score of the dropped
% segment (0.2) must not appear anywhere.

planeEvaluation.probeFacingSegmentsUV  = {[0 5; 1 5], [2 6; 2.35 6]};
planeEvaluation.segmentFacingScore     = [0.9; 0.2; 0.99];
planeEvaluation.probeFacingSegmentMask = [true; false; true];

[sampleUV, sampleIncidence] = sampleProbeFacingSegments(planeEvaluation, 0.1);

verifyEqual(testCase, size(sampleUV), [16 2]);
verifyEqual(testCase, sampleIncidence, [repmat(0.9, 11, 1); repmat(0.99, 5, 1)]);

% The points run from each segment's start to its end, evenly spaced.
verifyEqual(testCase, sampleUV(1, :), [0 5]);
verifyEqual(testCase, sampleUV(11, :), [1 5], 'AbsTol', 1e-12);
verifyEqual(testCase, sampleUV(12:16, 1), linspace(2, 2.35, 5).', 'AbsTol', 1e-12);
end


function testPlaneWithoutBoneGivesNoSamplePoints(testCase)
%TESTPLANEWITHOUTBONEGIVESNOSAMPLEPOINTS No kept segment means no points.
% The cost treats an empty point list as "no visible bone", so it must be
% empty with the right number of columns, not an error.

planeEvaluation.probeFacingSegmentsUV  = {};
planeEvaluation.segmentFacingScore     = [0.3; 0.1];
planeEvaluation.probeFacingSegmentMask = [false; false];

[sampleUV, sampleIncidence] = sampleProbeFacingSegments(planeEvaluation, 0.1);

verifyEqual(testCase, size(sampleUV), [0 2]);
verifyEqual(testCase, size(sampleIncidence), [0 1]);
end


function testRecentredPoseZeroIsTheNewCentre(testCase)
%TESTRECENTREDPOSEZEROISTHENEWCENTRE Pose zero must mean the new centre after recentring.
% After recentring, the zero pose vector must give back the chosen pose,
% the pivot must be the mesh centre at that pose, and the anatomical-frame
% start pose must follow from it.

% A small tetrahedron is enough: only its vertices are used.
meshPoints = [0 0 0; 10 0 0; 0 10 0; 0 0 10];
data.boneMeshCT         = triangulation([1 2 3; 1 2 4; 1 3 4; 2 3 4], meshPoints);
data.T_bone_CT          = [eye(3), [1; 2; 3]; 0 0 0 1];
data.T_CT_ref_initial   = eye(4);
data.T_bone_ref_initial = data.T_bone_CT;
data.pivotPointRef      = mean(meshPoints, 1).';

% The new centre turns 30 degrees about z and shifts by [5 -2 7] mm.
rotationAboutZ  = [cosd(30) -sind(30) 0; sind(30) cosd(30) 0; 0 0 1];
T_CT_ref_centre = [rotationAboutZ, [5; -2; 7]; 0 0 0 1];

recentredData = recentreDataOnPose(data, T_CT_ref_centre);

T_poseZero = stateVectorToTMatrix(zeros(6, 1), recentredData.T_CT_ref_initial, recentredData.pivotPointRef);
verifyEqual(testCase, T_poseZero, T_CT_ref_centre, 'AbsTol', 1e-12);
verifyEqual(testCase, recentredData.pivotPointRef, ...
    mean(applyRigidTransform(meshPoints, T_CT_ref_centre), 1).', 'AbsTol', 1e-12);
verifyEqual(testCase, recentredData.T_bone_ref_initial, T_CT_ref_centre * data.T_bone_CT, 'AbsTol', 1e-12);
end
