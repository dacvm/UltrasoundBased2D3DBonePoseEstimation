function tests = testFitSphereLeastSquares
%TESTFITSPHERELEASTSQUARES Test the least-squares marker sphere fit.
% The CT knee tool uses fitSphereLeastSquares to find each optical-marker
% centre from its CT mesh. These tests use synthetic spheres with a known
% centre and radius, so the expected answer is exact and needs no data files.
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


function testRecoversNoisyFullSphere(testCase)
%TESTRECOVERSNOISYFULLSPHERE Check centre and radius on a noisy full sphere.
% A marker-sized sphere with small surface noise resembles a CT marker mesh.
% testCase supplies verification methods. This function has no output.

trueCenter = [12.3, -45.6, 78.9];
trueRadius = 7.1;
points = makeSpherePoints(trueCenter, trueRadius, 2000, 1, 0.05);

[fittedCenter, fittedRadius, fitRms] = fitSphereLeastSquares(points);

% With 2000 points and 0.05 mm noise, the estimates should land within a
% few hundredths of a millimetre of the truth.
testCase.verifyEqual(fittedCenter, trueCenter, 'AbsTol', 0.01);
testCase.verifyEqual(fittedRadius, trueRadius, 'AbsTol', 0.01);
testCase.verifyEqual(fitRms, 0.05, 'AbsTol', 0.01);
end


function testRecoversPartialSphere(testCase)
%TESTRECOVERSPARTIALSPHERE Check a sphere where only one half is sampled.
% Segmented marker meshes can miss the part hidden by the marker post, so
% the fit must still find the centre from an incomplete surface.
% testCase supplies verification methods. This function has no output.

trueCenter = [-3, 4, 150];
trueRadius = 7.1;
points = makeSpherePoints(trueCenter, trueRadius, 2000, 0, 0.05);

[fittedCenter, fittedRadius] = fitSphereLeastSquares(points);

testCase.verifyEqual(fittedCenter, trueCenter, 'AbsTol', 0.02);
testCase.verifyEqual(fittedRadius, trueRadius, 'AbsTol', 0.02);
end


function testSameInputGivesSameResult(testCase)
%TESTSAMEINPUTGIVESSAMERESULT Check that repeated fits are identical.
% Reproducibility is the reason this fit replaced RANSAC.
% testCase supplies verification methods. This function has no output.

points = makeSpherePoints([1, 2, 3], 7.1, 500, 1, 0.1);

[firstCenter, firstRadius] = fitSphereLeastSquares(points);
[secondCenter, secondRadius] = fitSphereLeastSquares(points);

testCase.verifyEqual(secondCenter, firstCenter);
testCase.verifyEqual(secondRadius, firstRadius);
end


function points = makeSpherePoints(center, radius, numberOfPoints, lowestHeight, noiseLevel)
%MAKESPHEREPOINTS Sample noisy points on (part of) a sphere surface.
% center         - 1-by-3 sphere centre.
% radius         - Sphere radius.
% numberOfPoints - Number of points to return.
% lowestHeight   - Keep only directions whose z component is at least
%                  -lowestHeight: 1 keeps the full sphere, 0 the upper half.
% noiseLevel     - Standard deviation of radial noise added to each point.
% points         - numberOfPoints-by-3 array of sampled surface points.

% A fixed seed keeps every test run identical.
randomStream = RandStream('mt19937ar', 'Seed', 1);

% Normalised Gaussian vectors give directions spread evenly over the sphere.
directions = randn(randomStream, 4 * numberOfPoints, 3);
directions = directions ./ vecnorm(directions, 2, 2);
directions = directions(directions(:, 3) >= -lowestHeight, :);
directions = directions(1:numberOfPoints, :);

radialNoise = noiseLevel * randn(randomStream, numberOfPoints, 1);
points = center + (radius + radialNoise) .* directions;
end
