function tests = testPoseAccuracyMetrics
%TESTPOSEACCURACYMETRICS Test the per-pose and per-generation pose metrics.
% This suite checks calculatePoseAccuracyMetrics and
% calculateOptimizationProgressMetrics on a flat mesh where every answer is
% known: the ground truth is the start pose, so moving the pose by a known
% amount gives known errors.
%
% Output:
%   tests - MATLAB function-based test suite discovered by runtests.

tests = functiontests(localfunctions);
end


function setupOnce(testCase)
%SETUPONCE Add project functions and build the flat-mesh test data.
% testCase stores the synthetic data in TestData. This function has no output.

testFilePath = mfilename('fullpath');
projectRoot = fileparts(fileparts(fileparts(fileparts(testFilePath))));
addpath(genpath(fullfile(projectRoot, 'functions')));

[testCase.TestData.data, testCase.TestData.validationData] = createFlatMeshData();
end


function testMetricsAtGroundTruth(testCase)
%TESTMETRICSATGROUNDTRUTH Check that the ground-truth pose has no error.
% testCase supplies the synthetic data. This function has no output.

poseMetrics = calculatePoseAccuracyMetrics(zeros(6, 1), testCase.TestData.data, testCase.TestData.validationData);

verifyEqual(testCase, poseMetrics.surfaceRmseMm, 0, 'AbsTol', 1e-12);
verifyEqual(testCase, poseMetrics.translationErrorMm, 0, 'AbsTol', 1e-12);
verifyEqual(testCase, poseMetrics.rotationErrorDeg, 0, 'AbsTol', 1e-6);
% The points lie 1, 2 and 3 mm above the flat mesh.
verifyEqual(testCase, poseMetrics.registrationResidualRmseMm, sqrt(14 / 3), 'AbsTol', 1e-12);
end


function testMetricsAfterTranslation(testCase)
%TESTMETRICSAFTERTRANSLATION Check the metrics for a pure 2 mm lift.
% testCase supplies the synthetic data. This function has no output.

% Lifting the mesh by 2 mm moves every vertex and the bone origin by 2 mm,
% and puts the mesh 1, 0 and 1 mm away from the measured points.
poseMetrics = calculatePoseAccuracyMetrics([0; 0; 2; 0; 0; 0], testCase.TestData.data, testCase.TestData.validationData);

verifyEqual(testCase, poseMetrics.surfaceRmseMm, 2, 'AbsTol', 1e-12);
verifyEqual(testCase, poseMetrics.translationErrorMm, 2, 'AbsTol', 1e-12);
verifyEqual(testCase, poseMetrics.rotationErrorDeg, 0, 'AbsTol', 1e-6);
verifyEqual(testCase, poseMetrics.registrationResidualRmseMm, sqrt(2 / 3), 'AbsTol', 1e-12);
end


function testMetricsAfterRotation(testCase)
%TESTMETRICSAFTERROTATION Check the rotation error for a 10 degree turn.
% testCase supplies the synthetic data. This function has no output.

poseVector  = [0; 0; 0; 0; 0; deg2rad(10)];
poseMetrics = calculatePoseAccuracyMetrics(poseVector, testCase.TestData.data, testCase.TestData.validationData);

verifyEqual(testCase, poseMetrics.rotationErrorDeg, 10, 'AbsTol', 1e-9);
end


function testProgressMetricsReadTheLog(testCase)
%TESTPROGRESSMETRICSREADTHELOG Check one table row per logged generation.
% testCase supplies the synthetic data. This function has no output.

% Write a small CMA-ES log in the same format as outcmaesxrecentbest.dat:
% a "%" header, then generation, evaluations, fitness, 0, 0 and the pose.
% Generation 1 logs the ground-truth pose, generation 2 the 2 mm lift.
runFolder = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture).Folder;
logFileId = fopen(fullfile(runFolder, 'outcmaesxrecentbest.dat'), 'w');
fprintf(logFileId, '%%  columns="iteration, evaluation, fitness, void, void, xrecentbest"\n');
fprintf(logFileId, '1 16 1.0e+02 0 0 0 0 0 0 0 0 \n');
fprintf(logFileId, '2 32 5.0e+01 0 0 0 0 2 0 0 0 \n');
fclose(logFileId);

progressMetrics = calculateOptimizationProgressMetrics(runFolder, testCase.TestData.data, testCase.TestData.validationData);

verifyEqual(testCase, progressMetrics.generation, [1; 2]);
verifyEqual(testCase, progressMetrics.functionEvaluations, [16; 32]);
verifyEqual(testCase, progressMetrics.surfaceRmseMm, [0; 2], 'AbsTol', 1e-12);
verifyEqual(testCase, progressMetrics.translationErrorMm, [0; 2], 'AbsTol', 1e-12);
verifyEqual(testCase, progressMetrics.registrationResidualRmseMm, [sqrt(14 / 3); sqrt(2 / 3)], 'AbsTol', 1e-12);
end


function [data, validationData] = createFlatMeshData()
%CREATEFLATMESHDATA Build the smallest prepared data the pose metrics need.
% This function has no input. data holds a flat 6-by-6 vertex mesh in the
% plane z = 0, three measured points above its middle, identity start
% transforms, and the point-to-mesh search structures that
% prepareBonePoseOptimizationInputs builds. validationData holds a ground
% truth equal to the start pose.

% A 6-by-6 grid gives 36 vertices, more than the 20 nearest vertices the
% residual searches for each point.
[gridX, gridY] = meshgrid(0:5, 0:5);
meshPoints = [gridX(:), gridY(:), zeros(numel(gridX), 1)];
data.boneMeshCT = triangulation(delaunay(gridX(:), gridY(:)), meshPoints);

% With identity transforms the CT, bone and ref frames are the same.
data.T_CT_ref_initial = eye(4);
data.T_bone_CT        = eye(4);
data.pivotPointRef    = [2.5; 2.5; 0];

% Two "images": the first measures two points, the second one point.
data.boneSurfaceMeasurements(1).surfaceCoordinatesXYZRef = [2.2 2.3 1; 2.7 2.1 2];
data.boneSurfaceMeasurements(2).surfaceCoordinatesXYZRef = [2.4 2.6 3];

% Build the vertex KD-tree and the vertex-to-face table the same way as
% prepareBonePoseOptimizationInputs: each row is padded to the same width
% by repeating the vertex's first face.
numberOfVertices  = size(meshPoints, 1);
attachedFaceCells = vertexAttachments(data.boneMeshCT, (1:numberOfVertices).');
facesPerVertex    = max(cellfun(@numel, attachedFaceCells));
faceIndicesByVertex = zeros(numberOfVertices, facesPerVertex);
for vertexIndex = 1:numberOfVertices
    attachedFaces   = attachedFaceCells{vertexIndex};
    numberOfRepeats = facesPerVertex - numel(attachedFaces);
    faceIndicesByVertex(vertexIndex, :) = [attachedFaces, repmat(attachedFaces(1), 1, numberOfRepeats)];
end
data.extra.icpLike.vertexTreeCT        = KDTreeSearcher(meshPoints);
data.extra.icpLike.faceIndicesByVertex = faceIndicesByVertex;

% The ground truth is the start pose, so any pose change is the error.
validationData.groundTruthBonePose.T_CT_ref    = eye(4);
validationData.groundTruthBonePose.T_bone_ref  = eye(4);
validationData.groundTruthBonePose.boneMeshRef = data.boneMeshCT;
end
